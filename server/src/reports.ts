import Excel from 'exceljs';
import PDFDocument from 'pdfkit';
import type { ServerResponse } from 'node:http';
import { requestAssignments, requireRole, workspace } from './operations.ts';
import { RequestError, uaeDate } from './workflow.ts';
import type { User } from './workflow.ts';

const labels: Record<string, string> = {
  open: 'Open', assigned: 'Assigned', in_progress: 'In Progress', on_hold: 'On Hold',
  verification: 'Awaiting Verification', rework: 'Rework Required', engineer_review: 'Pending Engineer Review', closed: 'Closed',
};

const scopes: Record<string, string> = {
  Unassigned: 'Unassigned', 'Due today': 'Due Today', Verification: 'Awaiting Verification', All: 'All Statuses', Open: labels.open, 'In progress': labels.in_progress,
  Closed: labels.closed, Active: 'All Unclosed', Overdue: 'Overdue', 'My assigned': 'Assigned to Me',
};

const roles = { foreman: 'Worker', supervisor: 'Supervisor', engineer: 'Engineer', manager: 'Manager', client: 'Client' };
const assignmentTime = new Intl.DateTimeFormat('en-GB', {
  timeZone: 'Asia/Dubai', dateStyle: 'short', timeStyle: 'short',
});

export async function report(user: User, format: string, filters: URLSearchParams, res: ServerResponse) {
  requireRole(user, ['engineer', 'manager', 'supervisor']);
  const scope = filters.get('scope') ?? 'All';
  if (!Object.hasOwn(scopes, scope)) {
    throw new RequestError(400, 'Choose a valid report scope.');
  }
  const query = (filters.get('search') ?? '').trim().toLowerCase();
  const jobId = filters.get('job');
  const assignee = filters.get('assignee');
  const date = uaeDate();
  const data = await workspace(user);
  const jobs = new Map(data.jobs.map((job) => [job.id, job]));
  const rows = data.complaints.filter((row) => {
    const job = jobs.get(row.job_id);
    if (jobId && row.job_id !== jobId) return false;
    if (assignee && row.assigned_to !== (assignee === 'unassigned' ? null : assignee)) return false;
    if (scope === 'Unassigned' && (row.assigned_to || row.status === 'closed')) return false;
    if (scope === 'Due today' && !row.due_today) return false;
    if (scope === 'Verification' && row.status !== 'verification') return false;
    if (scope === 'Active' && row.status === 'closed') return false;
    if (scope === 'Open' && row.status !== 'open') return false;
    if (scope === 'Closed' && row.status !== 'closed') return false;
    if (scope === 'Overdue' && !row.overdue) return false;
    if (scope === 'In progress' && row.status !== 'in_progress') return false;
    if (scope === 'My assigned' && (row.assigned_to !== user.id || row.status === 'closed')) return false;
    return [row.code, row.title, row.category, job?.site, job?.location, job?.code, job?.client_name]
      .some((value) => String(value ?? '').toLowerCase().includes(query));
  });
  const filename = `RMCS-service-requests-${scopes[scope].toLowerCase().replaceAll(' ', '-')}-${date}.${format}`;
  const headers = { 'Content-Disposition': `attachment; filename="${filename}"`, 'Cache-Control': 'no-store' };
  const logs = (await requestAssignments(rows.map(row => row.id))).reverse();

  if (format === 'xlsx') {
    const book = new Excel.Workbook();
    const sheet = book.addWorksheet('Service Requests', { views: [{ state: 'frozen', ySplit: 1 }] });
    sheet.columns = [
      { header: 'Request Number', width: 17 }, { header: 'Site', width: 24 }, { header: 'Client', width: 24 },
      { header: 'Service Request', width: 45 }, { header: 'Category', width: 17 }, { header: 'Priority', width: 12 },
      { header: 'Status', width: 27 }, { header: 'Assigned To', width: 24 }, { header: 'Received (UAE)', width: 17 },
      { header: 'Due Date (UAE)', width: 18 }, { header: 'Closed (UAE)', width: 16 },
      { header: 'Calendar Days', width: 16 }, { header: 'Overdue', width: 11 },
      { header: 'Supervisor', width: 24 }, { header: 'Worker', width: 24 },
    ];
    sheet.getRow(1).fill = { type: 'pattern', pattern: 'solid', fgColor: { argb: 'FF176245' } };
    sheet.getRow(1).font = { bold: true, color: { argb: 'FFFFFFFF' } };
    for (const row of rows) {
      const job = jobs.get(row.job_id);
      sheet.addRow([row.code, job?.site, job?.client_name, row.title, row.category, row.priority, labels[row.status],
        row.assignee ?? '', uaeDate(new Date(row.received_at)), row.due_on,
        row.closed_at ? uaeDate(new Date(row.closed_at)) : '', row.days_open, row.overdue ? 'Yes' : 'No',
        row.supervisor ?? '', row.worker ?? '']);
    }
    sheet.autoFilter = 'A1:O1';
    const history = book.addWorksheet('Assignment History', { views: [{ state: 'frozen', ySplit: 1 }] });
    history.columns = [
      { header: 'Request Number', width: 18 }, { header: 'Date and Time (UAE)', width: 23 },
      { header: 'Assigned By', width: 24 }, { header: 'Assigner Role', width: 18 },
      { header: 'Assigned To', width: 24 }, { header: 'Assigned Role', width: 18 },
      { header: 'Previous Assignee', width: 24 }, { header: 'Remarks', width: 42 },
    ];
    history.getRow(1).fill = sheet.getRow(1).fill;
    history.getRow(1).font = sheet.getRow(1).font;
    history.autoFilter = 'A1:H1';
    const codes = new Map(rows.map(row => [row.id, row.code]));
    for (const event of logs) {
      const change = event.assignment;
      history.addRow([codes.get(event.complaint_id), assignmentTime.format(event.created_at),
        change?.from_name ?? event.actor, change ? roles[change.from_role] : '',
        change?.to_name ?? 'Recipient not recorded', change ? roles[change.to_role] : '',
        change?.previous_name ?? '', event.remarks]);
    }
    const file = await book.xlsx.writeBuffer();
    res.writeHead(200, { ...headers, 'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' });
    return res.end(Buffer.from(file));
  }

  const document = new PDFDocument({ size: 'A4', margin: 46, info: { Title: 'RMCS Service Request Report' } });
  res.writeHead(200, { ...headers, 'Content-Type': 'application/pdf' });
  document.pipe(res);
  document.fillColor('#176245').font('Helvetica-Bold').fontSize(21).text('RMCS Service Request Report');
  document.moveDown(.35).fillColor('#52665d').font('Helvetica').fontSize(11)
    .text(`${date} UAE  |  ${scopes[scope]}  |  ${rows.length} ${rows.length === 1 ? 'service request' : 'service requests'}`);
  document.moveDown();
  const logsByRequest = new Map<string, typeof logs>();
  for (const event of logs) {
    const list = logsByRequest.get(event.complaint_id) ?? [];
    list.push(event);
    logsByRequest.set(event.complaint_id, list);
  }
  for (const row of rows) {
    if (document.y > 721) document.addPage();
    const job = jobs.get(row.job_id);
    document.fillColor('#173029').font('Helvetica-Bold').fontSize(11).text(`${row.code}  |  ${row.title}`);
    document.fillColor('#52665d').font('Helvetica').fontSize(10)
      .text(`${job?.site ?? ''}  |  ${row.priority}  |  ${labels[row.status]}  |  Due ${row.due_on}`);
    if (row.supervisor || row.worker) {
      document.text(`Supervisor: ${row.supervisor || 'Unassigned'}  |  Worker: ${row.worker || 'Unassigned'}`);
    }
    for (const event of logsByRequest.get(row.id) ?? []) {
      const change = event.assignment;
      const summary = change
        ? `${change.from_name} (${roles[change.from_role]}) assigned ${change.to_name} (${roles[change.to_role]})`
        : `${event.actor} assigned this request (recipient not recorded)`;
      document.text(`${assignmentTime.format(event.created_at)} UAE  |  ${summary}` +
        (change?.previous_name ? `  |  Previous: ${change.previous_name}` : '') +
        (event.remarks ? `  |  ${event.remarks}` : ''), { indent: 10 });
    }
    document.moveDown(.6);
  }
  document.end();
}
