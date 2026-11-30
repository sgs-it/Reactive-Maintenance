import assert from 'node:assert/strict';
import { randomBytes, randomUUID } from 'node:crypto';
import { setTimeout } from 'node:timers/promises';
import { db, migrate } from './src/db.ts';
import { fetchPhoto, linkProject, uploadPhoto, verifyCompanyCamKey } from './src/companycam.ts';

const database = new URL(process.env.DATABASE_URL);
assert.match(database.pathname, /^\/rmcs_test_companycam_[a-f0-9]+$/);
assert.equal(database.hostname, 'rmcs-db');
const image = Buffer.from(process.env.RMCS_QA_PNG_BASE64 ?? '', 'base64');
assert.ok(image.length > 100);
const account = { id: randomUUID(), role: 'engineer', name: 'RMCS QA', email: 'companycam-qa@example.invalid' };
const project = randomUUID();
const request = randomUUID();
const uploadId = randomBytes(24).toString('hex');
const selectedProject = process.env.RMCS_QA_PROJECT_ID;
const newProject = selectedProject === '--new-test-project';
const projectName = `RMCS Contabo QA ${new Date().toISOString().slice(0, 10)}`;

async function resolveProjectId(name) {
  if (/^\d+$/.test(name)) return name;
  const url = new URL('https://app.companycam.com/public_api/v1/projects/search');
  url.searchParams.set('query', name);
  url.searchParams.set('limit', '100');
  const ids = new Set();
  const cursors = new Set();
  for (;;) {
    const response = await fetch(url, {
      headers: { Authorization: `Bearer ${process.env.COMPANYCAM_KEY}`, Accept: 'application/json' },
      redirect: 'error',
      signal: AbortSignal.timeout(15_000),
    });
    if (!response.ok) {
      await response.body?.cancel();
      console.error(`CompanyCam project search returned HTTP ${response.status}.`);
      throw new Error('CompanyCam search failed');
    }
    const { data, meta } = await response.json();
    for (const item of data) {
      if (item.name.trim().toLowerCase() === name.toLowerCase() && !item.archived && /^\d+$/.test(item.id)) {
        ids.add(item.id);
      }
    }
    if (!meta.has_next) break;
    assert.ok(meta.next_cursor && !cursors.has(meta.next_cursor));
    cursors.add(meta.next_cursor);
    url.searchParams.set('after', meta.next_cursor);
  }
  console.log(`Exact active CompanyCam project matches for ${name}: ${ids.size}`);
  assert.equal(ids.size, 1);
  return ids.values().next().value;
}

try {
  await verifyCompanyCamKey();
  const projectId = newProject ? null : await resolveProjectId(selectedProject);
  await migrate();
  await db.query('INSERT INTO users(id,name,email,role) VALUES($1,$2,$3,$4)',
    [account.id, account.name, account.email, account.role]);
  await db.query(`INSERT INTO jobs(id,code,site,location,emirate,client_name,created_by,companycam_project_id)
    VALUES($1,'RMCS-QA',$2,'QA','Dubai','QA',$3,$4)`,
  [project, projectName, account.id, projectId]);
  await db.query('INSERT INTO job_access(job_id,user_id) VALUES($1,$2)', [project, account.id]);
  await db.query(`INSERT INTO complaints(id,code,job_id,title,description,category,priority,reported_by,due_on,created_by)
    VALUES($1,'RMCS-QA-PHOTO',$2,'QA photo','Private migration test','Other','Low','QA',current_date,$3)`,
  [request, project, account.id]);
  if (newProject) {
    await linkProject(account, project);
    console.log(`CompanyCam QA project created: ${projectName}`);
  }
  const upload = () => uploadPhoto(account, request, 'Before', 'image/png', uploadId, async () => image);
  const photo = await upload();
  const repeated = await upload();
  assert.equal(repeated.id, photo.id);
  console.log('CompanyCam upload succeeded and repeating it retained one photo.');

  for (let attempt = 0; attempt < 5; attempt++) {
    try {
      const retrieved = await fetchPhoto(account, photo.id);
      assert.match(retrieved.mime, /^image\//);
      const data = await new Response(retrieved.body).arrayBuffer();
      assert.ok(data.byteLength > 100);
      console.log('The authorized account retrieved the uploaded photo.');
      break;
    } catch (error) {
      if (error.status !== 409 || attempt === 4) throw error;
      await setTimeout(3000);
    }
  }
  await assert.rejects(fetchPhoto({ ...account, id: randomUUID() }, photo.id), { status: 404 });
  console.log('The photo was denied to an account without project access.');
} catch (error) {
  console.error('CompanyCam QA failed.', error?.providerStatus ? `Provider HTTP ${error.providerStatus}.` : '',
    error?.status ? `RMCS HTTP ${error.status}.` : '', error?.code ? `Code ${error.code}.` : '');
  process.exitCode = 1;
} finally {
  await db.end();
}
