import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'api.dart';
import 'forms.dart';
import 'field_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'field_draft.dart';
import 'main.dart';
import 'workspace.dart';
import 'web_dashboard.dart';

const actionLabels = {
  'assign': 'Assign Request',
  'start': 'Start Work',
  'update': 'Update Progress',
  'hold': 'Put on Hold',
  'submit': 'Submit for Verification',
  'verify': 'Verify Work',
  'rework': 'Return for Rework',
  'close': 'Close Request',
  'reopen': 'Reopen Request',
};

const activityLabels = {
  'register': 'Request Created',
  'assign': 'Request Assigned',
  'start': 'Work Started',
  'update': 'Progress Updated',
  'hold': 'Work Put on Hold',
  'submit': 'Submitted for Verification',
  'verify': 'Work Verified',
  'rework': 'Returned for Rework',
  'close': 'Request Closed',
  'reopen': 'Request Reopened',
  'upload_failure': 'Photo Upload Failed',
  'approve_photo': 'Photo Approved for Client',
};

class ComplaintPage extends StatefulWidget {
  const ComplaintPage({
    super.key,
    required this.api,
    required this.user,
    required this.complaint,
    required this.job,
    this.related = const [],
    this.onOpen,
    this.embedded = false,
    this.photosFirst = false,
    this.jobView = false,
    this.onChanged,
  });
  final Api api;
  final Data user;
  final Data complaint;
  final Data job;
  final List<Data> related;
  final ValueChanged<Data>? onOpen;
  final bool embedded;
  final bool photosFirst;
  final bool jobView;
  final VoidCallback? onChanged;
  @override
  State<ComplaintPage> createState() => _ComplaintPageState();
}

class _ComplaintPageState extends State<ComplaintPage> {
  late Data row = widget.complaint;
  Data? detail;
  String? error;
  bool loading = true;
  String group = 'All staff';
  late bool linked = widget.job['photos_linked'] == true;
  final previews = <String, Future<Uint8List>>{};
  String get id => row['id'] as String;
  String get role => widget.user['role'] as String;
  bool get client => role == 'client';
  bool get reviewer => ['supervisor', 'engineer', 'manager'].contains(role);
  bool get canWrite => widget.job['can_write'] != false;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(ComplaintPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.complaint, widget.complaint)) {
      row = widget.complaint;
    }
    if (oldWidget.job['photos_linked'] != widget.job['photos_linked']) {
      linked = widget.job['photos_linked'] == true;
    }
  }

  Future<void> load({bool full = false}) async {
    try {
      final data = await widget.api.get('complaints/$id');
      Data? latest;
      if (full) {
        final workspace = await widget.api.get('workspace');
        latest = records(
          workspace,
          'complaints',
        ).firstWhere((item) => item['id'] == id);
      }
      if (mounted) {
        setState(() {
          detail = data;
          if (data['photos_linked'] is bool) {
            linked = data['photos_linked'] as bool;
          }
          if (latest != null) row = latest;
          loading = false;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = e.toString();
          loading = false;
        });
      }
    }
  }

  List<String> get actions {
    if (client || !canWrite || detail == null) return [];
    final mine = row['assigned_to'] == widget.user['id'];
    final supervising =
        (row['supervisor_id'] ?? row['assigned_to']) == widget.user['id'];
    final status = textOf(row, 'status');
    return [
      if (mine &&
          role != 'supervisor' &&
          ['assigned', 'on_hold', 'rework'].contains(status))
        'start',
      if (mine && status == 'in_progress') ...['update', 'submit', 'hold'],
      if ((role == 'engineer' || (role == 'supervisor' && supervising)) &&
          [
            'open',
            'assigned',
            'in_progress',
            'on_hold',
            'rework',
          ].contains(status))
        'assign',
      if (reviewer && status == 'verification') ...['verify', 'rework'],
      if (role == 'engineer' && status == 'engineer_review') ...[
        'close',
        'rework',
      ],
      if (role == 'engineer' && status == 'closed') 'reopen',
    ];
  }

  FieldDraft draft(String kind) => FieldDraft(
    "${FieldDraft.prefix(widget.api.serverOrigin, widget.user['id'] as String)}$id|$kind",
  );

  Future<void> openAction(String action) async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => ActionForm(
        api: widget.api,
        id: id,
        action: action,
        request: row,
        cover: coverPhoto(),
        attachPhoto: linked ? () => addPhoto(stage: 'Progress') : null,
        draft: draft(action),
        staff: records(detail ?? {}, 'staff'),
        engineerAssignment: role == 'engineer',
        history: records(detail ?? {}, 'history'),
        completionPhotos: records(
          detail ?? {},
          'photos',
        ).where((photo) => photo['stage'] == 'After').toList(),
        photoLoader: photoBytes,
        currentSupervisor: row['supervisor_id'] as String?,
        initialProgress: row['progress'] as int? ?? 0,
      ),
    );
    if (changed == false && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Draft saved on this device. Find it in Alerts.'),
        ),
      );
    }
    if (changed == true && mounted) {
      await load(full: true);
      if (mounted) widget.onChanged?.call();
    }
  }

  Future<void> addPhoto({String stage = "Before"}) async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => UploadForm(
        api: widget.api,
        id: id,
        request: row,
        draft: draft("photo"),
        initialStage: stage,
        cover: coverPhoto(),
      ),
    );
    if (changed == false && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Draft saved on this device. Find it in Alerts.'),
        ),
      );
    }
    if (changed == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Photo saved to CompanyCam.')),
      );
      await load();
    }
  }

  Future<void> approve(Data photo) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Approve Photo for Client'),
        content: const Text(
          'Clients with access to this project can view this photo when the request is closed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Approve Photo'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    try {
      await widget.api.post('photos/${photo['id']}/approve', {});
      await load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) return webDetails();
    if (kIsWeb) {
      return Scaffold(
        backgroundColor: const Color(0xffedf3f5),
        appBar: AppBar(title: const Text('Request Details')),
        body: ListView(
          padding: const EdgeInsets.all(13),
          children: [webDetails()],
        ),
      );
    }
    return nativeDetails();
  }

  Widget repairHistory() => ExpansionTile(
    title: const Text('Site repair history'),
    children: [
      if (widget.related.isEmpty)
        const ListTile(title: Text('No other requests at this location.')),
      for (final other in widget.related)
        ListTile(
          title: Text("${other['code']} · ${other['title']}"),
          subtitle: Text(uaeTimestamp(other['received_at'])),
          onTap: () => widget.onOpen?.call(other),
        ),
    ],
  );

  Widget webDetails() {
    final site = textOf(widget.job, 'site');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WebCard(
          integrated: widget.embedded,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: const Color(0xffd4f4e3),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 3,
                            ),
                            child: Text(
                              textOf(row, 'code'),
                              style: const TextStyle(
                                color: webGreen,
                                fontWeight: FontWeight.w900,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          textOf(row, 'title'),
                          style: const TextStyle(
                            color: webInk,
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -.45,
                            height: 1.15,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (actions.length > 1)
                    PopupMenuButton<String>(
                      tooltip: 'More Actions',
                      icon: const Icon(Icons.more_vert_rounded, color: webInk),
                      onSelected: openAction,
                      itemBuilder: (_) => [
                        for (final action in actions.skip(1))
                          PopupMenuItem(
                            value: action,
                            child: Text(actionLabels[action]!),
                          ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 9,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.place_rounded,
                        size: 16,
                        color: webGreen,
                      ),
                      const SizedBox(width: 3),
                      Flexible(
                        child: Text(
                          site,
                          style: const TextStyle(
                            color: webInk,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                  StatusTag(row: row),
                  if (row['priority'] != null)
                    PriorityTag(textOf(row, 'priority')),
                ],
              ),
              if (loading)
                const Padding(
                  padding: EdgeInsets.only(top: 10),
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              if (error != null)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        error!,
                        style: const TextStyle(color: webMuted),
                      ),
                    ),
                    TextButton(
                      onPressed: () => load(full: true),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              if (client) ...[
                const SizedBox(height: 14),
                ClientStageLine(textOf(row, 'status')),
                const SizedBox(height: 10),
                Text(
                  'Received ${uaeTimestamp(row['received_at'])}',
                  style: const TextStyle(color: webMuted, fontSize: 12),
                ),
                if (resolved(row))
                  Text(
                    'Closed ${uaeTimestamp(row['closed_at'])}',
                    style: const TextStyle(color: webMuted, fontSize: 12),
                  ),
              ] else ...[
                const Divider(color: webLine, height: 21),
                webColumns(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const DetailTitle(Icons.subject_rounded, 'Description'),
                      const SizedBox(height: 6),
                      Text(
                        textOf(row, 'description'),
                        style: const TextStyle(
                          color: webInk,
                          fontSize: 13,
                          height: 1.35,
                        ),
                      ),
                      if (textOf(row, 'required_action').isNotEmpty &&
                          row['required_action'] != row['description']) ...[
                        const SizedBox(height: 8),
                        const Text(
                          'Required Action',
                          style: TextStyle(
                            color: webInk,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          textOf(row, 'required_action'),
                          style: const TextStyle(color: webMuted, fontSize: 12),
                        ),
                      ],
                      if (resolved(row) && row['resolution'] != null) ...[
                        const SizedBox(height: 8),
                        const Text(
                          'Resolution',
                          style: TextStyle(
                            color: webInk,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          textOf(row, 'resolution'),
                          style: const TextStyle(color: webMuted, fontSize: 12),
                        ),
                      ],
                    ],
                  ),
                  deadline(),
                  firstFlex: 60,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 5,
                  children: [
                    if (textOf(row, 'category').isNotEmpty)
                      detailValue('Category', textOf(row, 'category')),
                    if (textOf(row, 'reported_by').isNotEmpty)
                      detailValue('Requested By', textOf(row, 'reported_by')),
                    detailValue('Received', uaeTimestamp(row['received_at'])),
                    detailValue(
                      resolved(row) ? 'Resolution days' : 'Days open',
                      textOf(row, 'days_open'),
                    ),
                  ],
                ),
                const Divider(color: webLine, height: 22),
                Row(
                  children: [
                    const Icon(
                      Icons.person_outline_rounded,
                      color: webGreen,
                      size: 21,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Assigned To',
                            style: TextStyle(
                              color: webMuted,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            textOf(row, 'assignee', 'Unassigned'),
                            style: const TextStyle(
                              color: webInk,
                              fontSize: 13,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (actions.isNotEmpty)
                      WebAction(
                        label: actionLabels[actions.first]!,
                        icon: Icons.arrow_forward_rounded,
                        onTap: () => openAction(actions.first),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 11),
        assignmentTracking(),
        const SizedBox(height: 11),
        if (client)
          gallery()
        else
          webColumns(gallery(), siteSummary(), firstFlex: 65),
        if (!client) ...[
          const SizedBox(height: 11),
          repairHistory(),
          webColumns(activity(), visibility(), firstFlex: 58),
        ],
      ],
    );
  }

  Widget detailValue(String label, String value) => Text.rich(
    TextSpan(
      style: const TextStyle(color: webMuted, fontSize: 11),
      children: [
        TextSpan(
          text: '$label  ',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        TextSpan(text: value),
      ],
    ),
  );

  Widget webColumns(Widget left, Widget right, {required int firstFlex}) =>
      LayoutBuilder(
        builder: (context, size) => size.maxWidth < 420
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [left, const SizedBox(height: 10), right],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: firstFlex, child: left),
                  const SizedBox(width: 10),
                  Expanded(flex: 100 - firstFlex, child: right),
                ],
              ),
      );

  Widget workProgress() {
    final percent = (row['progress'] as num?)?.toInt() ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Work progress · $percent%',
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        LinearProgressIndicator(
          value: percent.clamp(0, 100) / 100,
          color: webGreen,
          backgroundColor: const Color(0xffceded5),
          minHeight: 7,
          borderRadius: BorderRadius.circular(6),
          semanticsLabel: 'Work progress',
          semanticsValue: '$percent%',
        ),
      ],
    );
  }

  Widget deadline() {
    final due = DateTime.tryParse(textOf(row, 'due_on'));
    final now = DateTime.now().toUtc().add(const Duration(hours: 4));
    final days = due == null
        ? null
        : DateTime.utc(
            due.year,
            due.month,
            due.day,
          ).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
    final closed = resolved(row);
    final late = !closed && days != null && days < 0;
    final color = late ? const Color(0xffab2b36) : webGreen;
    final label = closed
        ? 'Closed'
        : days == null
        ? 'No target date'
        : days == 0
        ? 'Due today'
        : late
        ? '${days.abs()} ${days == -1 ? 'day' : 'days'} overdue'
        : '$days ${days == 1 ? 'day' : 'days'} remaining';
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: late ? const Color(0xffffedef) : const Color(0xffe7f8ef),
        border: Border.all(
          color: late ? const Color(0xfff4d4d9) : const Color(0xffd0eedf),
        ),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(painter: LandscapeBands(tint: color)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DetailTitle(
                  closed ? Icons.task_alt_rounded : Icons.timer_outlined,
                  'Due Date',
                  color: color,
                ),
                const SizedBox(height: 5),
                Text(
                  label,
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 16,
                    color: color,
                  ),
                ),
                if (closed || due != null)
                  Text(
                    closed
                        ? uaeTimestamp(row['closed_at'])
                        : '${row['due_on']} UAE',
                    style: const TextStyle(color: webMuted, fontSize: 11),
                  ),
                if (row['progress'] is num) ...[
                  const SizedBox(height: 7),
                  workProgress(),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget siteSummary() => WebCard(
    inset: widget.embedded,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const DetailTitle(Icons.location_on_outlined, 'Site Details'),
        const SizedBox(height: 7),
        Text(
          textOf(widget.job, 'site'),
          style: const TextStyle(
            color: webInk,
            fontSize: 13,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          [
            textOf(widget.job, 'location'),
            textOf(widget.job, 'emirate'),
          ].where((part) => part.isNotEmpty).join(' · '),
          style: const TextStyle(color: webMuted, fontSize: 12),
        ),
        const SizedBox(height: 8),
        Text(
          textOf(widget.job, 'client_name'),
          style: const TextStyle(color: webMuted, fontSize: 11),
        ),
      ],
    ),
  );

  Widget activity() {
    final events = records(detail ?? {}, 'history');
    return WebCard(
      inset: widget.embedded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const DetailTitle(
            Icons.format_list_bulleted_rounded,
            'Activity History',
          ),
          const SizedBox(height: 7),
          if (events.isEmpty)
            Text(
              loading ? 'Loading activity…' : 'No recorded activity.',
              style: const TextStyle(color: webMuted, fontSize: 12),
            ),
          for (final (index, event) in events.indexed)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    index == 0
                        ? Icons.radio_button_checked_rounded
                        : Icons.check_circle_rounded,
                    size: 15,
                    color: webGreen,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${activityLabels[event['action']] ?? event['action']} · ${event['actor']}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 11,
                            color: webInk,
                          ),
                        ),
                        if (textOf(event, 'remarks').isNotEmpty)
                          Text(
                            textOf(event, 'remarks'),
                            style: const TextStyle(fontSize: 11, color: webInk),
                          ),
                        Text(
                          uaeTimestamp(event['created_at']),
                          style: const TextStyle(color: webMuted, fontSize: 10),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget visibility() {
    final approved = records(
      detail ?? {},
      'photos',
    ).where((photo) => photo['approved_at'] != null).length;
    return WebCard(
      inset: widget.embedded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const DetailTitle(Icons.visibility_outlined, 'Client Visibility'),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xffe8f7ef),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.photo_library_outlined,
                  size: 15,
                  color: webGreen,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '$approved approved ${approved == 1 ? 'photo' : 'photos'}',
                    style: const TextStyle(
                      color: webGreen,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            resolved(row)
                ? 'Clients with project access see the resolution status and approved photos.'
                : 'Approved photos become visible to clients with project access after closure.',
            style: const TextStyle(color: webMuted, fontSize: 11, height: 1.35),
          ),
        ],
      ),
    );
  }

  Future<Uint8List> photoBytes(Data photo) {
    final key = photo['id'] as String;
    return previews.putIfAbsent(key, () => widget.api.photo(key));
  }

  Widget? coverPhoto() {
    final photo = records(detail ?? {}, 'photos').firstOrNull;
    if (photo == null) return null;
    return FutureBuilder<Uint8List>(
      future: photoBytes(photo),
      builder: (_, state) {
        if (state.hasData) {
          return Image.memory(
            state.data!,
            fit: BoxFit.cover,
            cacheWidth: 160,
            errorBuilder: (_, _, _) =>
                const Icon(Icons.image_not_supported_outlined),
          );
        }
        return const ColoredBox(
          color: Color(0xffdfede4),
          child: Icon(Icons.photo_outlined, color: fieldGreen),
        );
      },
    );
  }

  Future<void> openJob() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => ComplaintPage(
          api: widget.api,
          user: widget.user,
          complaint: row,
          job: widget.job,
          jobView: true,
        ),
      ),
    );
    if (mounted) await load(full: true);
  }

  Widget jobInformation() {
    final history = records(detail ?? {}, 'assignments').toList()
      ..sort(
        (a, b) => textOf(b, 'created_at').compareTo(textOf(a, 'created_at')),
      );
    final last = history.firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const DetailTitle(Icons.work_outline, 'Job Information'),
        const SizedBox(height: 10),
        Panel(
          child: Column(
            children: [
              FieldFact(
                Icons.person_outline,
                'Assigned To',
                textOf(row, 'assignee', 'Unassigned'),
              ),
              if (last != null) ...[
                FieldFact(
                  Icons.badge_outlined,
                  'Assigned By',
                  textOf(last, 'actor'),
                ),
                FieldFact(
                  Icons.event_outlined,
                  'Assigned On',
                  uaeTimestamp(last['created_at']),
                ),
              ],
              FieldFact(
                Icons.warning_amber,
                'Priority',
                textOf(row, 'priority'),
              ),
              FieldFact(
                Icons.track_changes,
                'Target Completion',
                textOf(row, 'due_on'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const DetailTitle(Icons.assignment_outlined, 'Scope of Work'),
              const SizedBox(height: 10),
              Text(
                textOf(row, 'required_action').isEmpty
                    ? textOf(row, 'description')
                    : textOf(row, 'required_action'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget nativeDetails() => Scaffold(
    appBar: AppBar(
      title: Text(widget.jobView ? 'Job Details' : 'Service Details'),
      actions: [
        if (!client && !widget.jobView)
          PopupMenuButton<String>(
            tooltip: 'Service actions',
            onSelected: (_) => openJob(),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'job', child: Text('Job Details')),
            ],
          ),
      ],
    ),
    bottomNavigationBar: actions.isEmpty
        ? null
        : Material(
            color: Colors.white,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () => openAction(actions.first),
                        icon: const Icon(Icons.arrow_forward_rounded, size: 19),
                        label: Text(actionLabels[actions.first]!),
                      ),
                    ),
                    if (actions.length > 1)
                      PopupMenuButton<String>(
                        tooltip: 'More request actions',
                        onSelected: openAction,
                        itemBuilder: (_) => [
                          for (final action in actions.skip(1))
                            PopupMenuItem(
                              value: action,
                              child: Text(actionLabels[action]!),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 26),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Panel(
                  child: RequestIdentity(
                    row: row,
                    site: textOf(widget.job, 'site'),
                    image: coverPhoto(),
                  ),
                ),
                const SizedBox(height: 12),
                if (loading) const LinearProgressIndicator(),
                if (widget.photosFirst && detail != null) ...[
                  gallery(),
                  const SizedBox(height: 12),
                ],
                if (error != null)
                  Panel(
                    child: Row(
                      children: [
                        Expanded(child: Text(error!)),
                        TextButton(
                          onPressed: () => load(full: true),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                if (widget.jobView)
                  jobInformation()
                else ...[
                  const DetailTitle(
                    Icons.description_outlined,
                    'Service Information',
                  ),
                  const SizedBox(height: 8),
                  Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!client)
                          FieldFact(
                            Icons.people_outline,
                            'Reported By',
                            textOf(row, 'reported_by'),
                          ),
                        FieldFact(
                          Icons.event_outlined,
                          'Reported On',
                          uaeTimestamp(row['received_at']),
                        ),
                        if (!client)
                          FieldFact(
                            Icons.description_outlined,
                            'Description',
                            textOf(row, 'description'),
                          ),
                        ExpansionTile(
                          title: const Text('More service information'),
                          children: [
                            info('Category', textOf(row, 'category')),

                            if (!client) ...[
                              repairHistory(),

                              info(
                                'Assigned To',
                                textOf(row, 'assignee', 'Unassigned'),
                              ),
                              info('Due Date (UAE)', textOf(row, 'due_on')),

                              info(
                                'Required Action',
                                textOf(row, 'required_action'),
                              ),
                              workProgress(),
                              if (resolved(row))
                                info('Resolution', textOf(row, 'resolution')),
                            ],
                            if (resolved(row))
                              info('Closed', uaeTimestamp(row['closed_at'])),
                            info(
                              resolved(row) ? 'Resolution days' : 'Days open',
                              textOf(row, 'days_open'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const DetailTitle(Icons.place_outlined, 'Location'),
                        const SizedBox(height: 6),
                        Text(
                          [
                                widget.job['site'],
                                widget.job['location'],
                                widget.job['emirate'],
                              ]
                              .whereType<String>()
                              .where((x) => x.isNotEmpty)
                              .join(' · '),
                        ),
                        const SizedBox(height: 10),
                        if (textOf(widget.job, 'location').isNotEmpty ||
                            textOf(widget.job, 'site').isNotEmpty)
                          InkWell(
                            onTap: () async {
                              final query =
                                  [
                                        widget.job['site'],
                                        widget.job['location'],
                                        widget.job['emirate'],
                                      ]
                                      .whereType<String>()
                                      .where((x) => x.isNotEmpty)
                                      .join(', ');
                              try {
                                if (await launchUrl(
                                  Uri.https('www.google.com', '/maps/search/', {
                                    'api': '1',
                                    'query': query,
                                  }),
                                  mode: LaunchMode.externalApplication,
                                )) {
                                  return;
                                }
                              } catch (_) {}
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Could not open Maps.'),
                                  ),
                                );
                              }
                            },
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Stack(
                                alignment: Alignment.bottomRight,
                                children: [
                                  Image.asset(
                                    'assets/location-map.jpg',
                                    width: double.infinity,
                                    height: 85,
                                    fit: BoxFit.cover,
                                    excludeFromSemantics: true,
                                  ),
                                  const ColoredBox(
                                    color: Colors.white,
                                    child: Padding(
                                      padding: EdgeInsets.all(5),
                                      child: Text(
                                        'Find site on map ↗',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: fieldGreen,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (!client)
                    ListTile(
                      title: const Text('Job Details'),
                      leading: const Icon(Icons.work_outline),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: openJob,
                    ),
                ],
                assignmentTracking(),
                const SizedBox(height: 12),
                if (!widget.photosFirst) gallery(),
                if (!client && detail != null) ...[
                  const SizedBox(height: 12),
                  Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Activity',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        for (final event in records(detail!, 'history'))
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(
                              Icons.history,
                              color: green,
                              size: 20,
                            ),
                            title: Text(
                              '${activityLabels[event['action']] ?? event['action']} · ${event['actor']}',
                            ),
                            subtitle: Text(
                              [
                                uaeTimestamp(event['created_at']),
                                textOf(event, 'remarks'),
                              ].where((s) => s.isNotEmpty).join('\n'),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    ),
  );

  Widget info(String label, String value) {
    if (value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 2,
            child: Text(
              label,
              style: const TextStyle(color: muted, fontSize: 13),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            child: Text(value, style: const TextStyle(fontSize: 13)),
          ),
        ],
      ),
    );
  }

  Widget assignmentTracking() => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Assignment Tracking',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        Text(responsibilityLabel(row)),
        if (!client && row['supervisor'] != null)
          info('Supervisor', textOf(row, 'supervisor')),
        if (!client && row['worker'] != null)
          info('Worker', textOf(row, 'worker')),
        for (final event in records(detail ?? {}, 'assignments'))
          assignmentEvent(event),
      ],
    ),
  );

  Widget assignmentEvent(Data event) {
    final assignment = event['assignment'] as Data?;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        assignment == null
            ? "${event['actor']} assigned this request · recipient not recorded"
            : "${assignment['from_name']} (${roleLabels[assignment['from_role']]}) → ${assignment['to_name']} (${roleLabels[assignment['to_role']]})",
      ),
      subtitle: Text(
        [
          uaeTimestamp(event['created_at']),
          if (assignment?['previous_name'] != null)
            "Previous assignee: ${assignment!['previous_name']}",
          if (textOf(event, 'remarks').isNotEmpty) textOf(event, 'remarks'),
        ].join('\n'),
      ),
    );
  }

  Widget gallery() {
    final photos = records(detail ?? {}, 'photos')
        .where(
          (photo) =>
              group == 'All staff' ||
              roleLabels[photo['uploader_role']] == group,
        )
        .toList();
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                client ? 'Approved Photos' : 'CompanyCam Photos',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            if (!client && canWrite && linked && !resolved(row))
              TextButton.icon(
                onPressed: addPhoto,
                icon: const Icon(Icons.add_a_photo_outlined),
                label: const Text('Add Photo'),
              ),
          ],
        ),
        const SizedBox(height: 7),
        if (!client && linked) ...[
          selectField('Uploaded by', group, [
            'All staff',
            for (final entry in roleLabels.entries)
              if (entry.key != 'client') entry.value,
          ], (value) => setState(() => group = value!)),
          const SizedBox(height: 10),
        ],
        if (photos.isEmpty)
          Text(
            !client && !linked
                ? 'An Engineer can link CompanyCam from the Projects page.'
                : group != 'All staff'
                ? 'No photos from this uploader group.'
                : client
                ? 'Approved photos appear here after closure.'
                : 'No photos have been attached yet.',
            style: const TextStyle(color: muted),
          ),
        if (photos.isNotEmpty)
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final photo in photos)
                SizedBox(
                  width: 155,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FutureBuilder<Uint8List>(
                        future: previews.putIfAbsent(
                          photo['id'] as String,
                          () => widget.api.photo(photo['id'] as String),
                        ),
                        builder: (context, state) => ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            height: 100,
                            width: 155,
                            child: state.hasData
                                ? InkWell(
                                    onTap: () => showDialog<void>(
                                      context: context,
                                      builder: (_) => Dialog(
                                        child: InteractiveViewer(
                                          child: Image.memory(state.data!),
                                        ),
                                      ),
                                    ),
                                    child: Image.memory(
                                      state.data!,
                                      fit: BoxFit.cover,
                                    ),
                                  )
                                : ColoredBox(
                                    color: canvas,
                                    child: Center(
                                      child: state.hasError
                                          ? TextButton.icon(
                                              onPressed: () => setState(() {
                                                previews.remove(photo['id']);
                                              }),
                                              icon: const Icon(Icons.refresh),
                                              label: const Text('Retry photo'),
                                            )
                                          : const CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                    ),
                                  ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        textOf(photo, 'stage'),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      if (!client)
                        Text(
                          textOf(photo, 'uploader'),
                          style: const TextStyle(fontSize: 12, color: muted),
                        ),
                      if (!client && photo['approved_at'] != null)
                        const Text(
                          'Client approved',
                          style: TextStyle(fontSize: 12, color: green),
                        ),
                      if (role == 'engineer' &&
                          photo['approved_at'] == null &&
                          photo['stage'] != 'Progress')
                        TextButton(
                          onPressed: () => approve(photo),
                          child: const Text('Approve Photo'),
                        ),
                    ],
                  ),
                ),
            ],
          ),
      ],
    );
    return kIsWeb
        ? WebCard(inset: widget.embedded, child: content)
        : Panel(child: content);
  }
}

class DetailTitle extends StatelessWidget {
  const DetailTitle(this.icon, this.label, {super.key, this.color = webInk});
  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 16, color: color),
      const SizedBox(width: 6),
      Expanded(
        child: Text(
          label,
          style: TextStyle(
            color: color,
            fontSize: 13,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
    ],
  );
}

String uaeTimestamp(Object? input) {
  final value = DateTime.tryParse(
    input?.toString() ?? '',
  )?.toUtc().add(const Duration(hours: 4));
  if (value == null) return '';
  final stamp = value.toIso8601String();
  return '${stamp.substring(0, 10)} · ${stamp.substring(11, 16)} UAE';
}

class _FieldDialog extends StatelessWidget {
  const _FieldDialog({
    required this.title,
    required this.content,
    required this.actions,
    this.request,
    this.cover,
    required this.busy,
  });
  final String title;
  final Widget? cover;
  final Data? request;
  final Widget content;
  final List<Widget> actions;
  final bool busy;

  @override
  Widget build(BuildContext context) => FieldForm(
    title: Text(title),
    content: content,
    busy: busy,
    actions: actions,
    header: request == null
        ? null
        : Panel(
            child: RequestIdentity(row: request!, image: cover),
          ),
  );
}

class ActionForm extends StatefulWidget {
  const ActionForm({
    super.key,
    required this.api,
    required this.id,
    required this.action,
    required this.staff,
    required this.initialProgress,
    required this.draft,
    this.engineerAssignment = false,
    this.currentSupervisor,
    this.history = const [],
    this.completionPhotos = const [],
    this.photoLoader,
    this.request,
    this.cover,
    this.attachPhoto,
  });
  final Api api;
  final String id;
  final String action;
  final List<Data> staff;
  final FieldDraft draft;
  final int initialProgress;
  final bool engineerAssignment;
  final String? currentSupervisor;
  final List<Data> history, completionPhotos;
  final Future<Uint8List> Function(Data)? photoLoader;
  final Data? request;
  final Widget? cover;
  final Future<void> Function()? attachPhoto;
  @override
  State<ActionForm> createState() => _ActionFormState();
}

class _ActionFormState extends State<ActionForm> {
  final remarks = TextEditingController();
  bool revision = false;
  String get currentAction => revision ? 'rework' : widget.action;
  String? assigned;
  String? worker;
  String? error;
  late int progress = widget.initialProgress;
  bool saving = true;

  @override
  void initState() {
    super.initState();
    if (widget.engineerAssignment &&
        widget.staff.any(
          (person) =>
              person['id'] == widget.currentSupervisor &&
              person['role'] == 'supervisor',
        )) {
      assigned = widget.currentSupervisor;
    }
    if (currentAction == 'update') {
      restore();
    } else {
      saving = false;
    }
  }

  Future<void> restore() async {
    try {
      final saved = await widget.draft.read();
      if (!mounted) return;
      if (saved != null) {
        remarks.text = saved['remarks'] as String;
        progress = saved['progress'] as int;
      }
    } catch (_) {
      error = 'Could not read the saved draft.';
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> saveDraft() async {
    setState(() => saving = true);
    try {
      await widget.draft.save({'remarks': remarks.text, 'progress': progress});
      if (mounted) Navigator.pop(context, false);
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          error = 'Could not save this draft on the device.';
        });
      }
    }
  }

  bool get requiresRemarks =>
      ['update', 'hold', 'rework', 'close', 'reopen'].contains(currentAction);

  @override
  void dispose() {
    remarks.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (saving) return;
    if ((requiresRemarks && remarks.text.trim().isEmpty) ||
        (currentAction == 'assign' && assigned == null)) {
      setState(
        () => error = currentAction == 'assign'
            ? 'Choose a staff member.'
            : 'Enter your remarks.',
      );
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.api.post('complaints/${widget.id}/actions', {
        'action': currentAction,
        'remarks': remarks.text,
        if (currentAction == 'assign') 'assigned_to': assigned,
        if (currentAction == 'assign' && worker != null && worker!.isNotEmpty)
          'worker_id': worker,
        if (currentAction == 'update') 'progress': progress,
      });
      if (currentAction == 'update') {
        try {
          await widget.draft.remove();
        } catch (_) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Progress saved. Remove the local draft from Alerts.',
                ),
              ),
            );
          }
        }
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          error = e.toString();
          saving = false;
        });
      }
    }
  }

  bool get review => currentAction == 'verify' || currentAction == 'close';
  Widget reviewSummary() {
    final row = widget.request ?? {};
    final verifying = currentAction == 'verify';
    final relevant =
        widget.history
            .where(
              (event) => verifying
                  ? ['submit', 'update'].contains(event['action'])
                  : event['action'] == 'verify',
            )
            .toList()
          ..sort(
            (a, b) =>
                textOf(b, 'created_at').compareTo(textOf(a, 'created_at')),
          );
    final last = relevant.firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DetailTitle(
          Icons.fact_check_outlined,
          verifying ? 'Work summary' : 'Closure summary',
        ),
        FieldFact(
          Icons.check_circle_outline,
          'Work Status',
          widget.initialProgress == 100
              ? 'Completed'
              : statusLabels[row['status']] ?? '',
        ),
        if (!verifying && last != null)
          FieldFact(
            Icons.verified_outlined,
            'Verified By',
            textOf(last, 'actor'),
          ),
        if (last != null) ...[
          FieldFact(
            Icons.event_outlined,
            verifying ? 'Completed On' : 'Verified On',
            uaeTimestamp(last['created_at']),
          ),
          if (verifying)
            FieldFact(
              Icons.person_outline,
              'Executed By',
              textOf(last, 'actor'),
            ),
          FieldFact(Icons.article_outlined, 'Remarks', textOf(last, 'remarks')),
        ],
        const Divider(),
        const Text(
          'Completion photos',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 7),
        if (widget.completionPhotos.isEmpty)
          const Text(
            'No after photos attached.',
            style: TextStyle(color: muted),
          )
        else
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final photo in widget.completionPhotos)
                FutureBuilder<Uint8List>(
                  future: widget.photoLoader?.call(photo),
                  builder: (_, result) => ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: SizedBox(
                      width: 78,
                      height: 72,
                      child: result.hasData
                          ? InkWell(
                              onTap: () => showDialog<void>(
                                context: context,
                                builder: (_) => Dialog(
                                  child: InteractiveViewer(
                                    child: Image.memory(result.data!),
                                  ),
                                ),
                              ),
                              child: Image.memory(
                                result.data!,
                                fit: BoxFit.cover,
                                cacheWidth: 200,
                              ),
                            )
                          : const Icon(Icons.photo_outlined),
                    ),
                  ),
                ),
            ],
          ),
        const SizedBox(height: 14),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: _FieldDialog(
      request: widget.request,
      cover: widget.cover,
      busy: saving,
      title: !kIsWeb && review
          ? (currentAction == 'verify'
                ? 'Supervisor Verification'
                : 'Engineer Closure Approval')
          : currentAction == 'assign'
          ? (widget.engineerAssignment
                ? 'Assign Supervisor and Worker'
                : 'Assign or Change Worker')
          : currentAction == "update"
          ? "Update Work Status"
          : actionLabels[currentAction]!,
      content: SizedBox(
        width: 430,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!kIsWeb && review) reviewSummary(),
            if (currentAction == 'assign') ...[
              assigneePicker(
                label: widget.engineerAssignment ? 'Supervisor' : 'Worker',
                role: widget.engineerAssignment ? 'supervisor' : 'foreman',
                selected: assigned,
                onChanged: (value) => setState(() => assigned = value),
              ),
              const SizedBox(height: 12),
              if (widget.engineerAssignment) ...[
                assigneePicker(
                  label: 'Worker (optional)',
                  role: 'foreman',
                  selected: worker,
                  optional: true,
                  onChanged: (value) => setState(() => worker = value),
                ),
                const SizedBox(height: 12),
              ],
            ],
            if (currentAction == 'update') ...[
              DropdownButtonFormField<bool>(
                key: ValueKey(progress == 100),
                initialValue: progress == 100,
                decoration: const InputDecoration(labelText: 'Work Status'),
                items: const [
                  DropdownMenuItem(value: false, child: Text('In Progress')),
                  DropdownMenuItem(value: true, child: Text('Completed')),
                ],
                onChanged: saving
                    ? null
                    : (v) => setState(
                        () => progress = v == true
                            ? 100
                            : widget.initialProgress.clamp(0, 99),
                      ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Work progress',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  Text(
                    '$progress%',
                    style: const TextStyle(
                      color: fieldGreen,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              Slider(
                value: progress.toDouble(),
                min: 0,
                max: 100,
                divisions: 100,
                label: '$progress%',
                onChanged: saving
                    ? null
                    : (value) => setState(() => progress = value.round()),
              ),
              if (progress == 100)
                const Text(
                  'Saving 100% sends this request for verification and locks progress edits.',
                ),
            ],
            TextField(
              controller: remarks,
              maxLength: 2000,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: currentAction == 'close'
                    ? 'Resolution Notes'
                    : requiresRemarks
                    ? 'Remarks'
                    : 'Remarks (optional)',
              ),
            ),
            if (currentAction == 'update' && widget.attachPhoto != null)
              OutlinedButton.icon(
                onPressed: saving ? null : widget.attachPhoto,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: const Text('Attach Photos (Optional)'),
              ),
            if (currentAction == 'close')
              const Card(
                color: Color(0xffe4f5df),
                child: ListTile(
                  leading: Icon(Icons.check_circle_outline, color: fieldGreen),
                  title: Text('Approve closure of this request?'),
                  subtitle: Text(
                    'This will close the job and update its status to Closed.',
                  ),
                ),
              ),
            if (error != null)
              Text(error!, style: const TextStyle(color: Color(0xffa52b24))),
          ],
        ),
      ),
      actions: [
        if (currentAction == 'update')
          TextButton(
            onPressed: saving ? null : saveDraft,
            child: const Text('Save Draft'),
          ),
        TextButton(
          onPressed: saving
              ? null
              : currentAction == 'verify'
              ? () => setState(() {
                  revision = true;
                  error = null;
                })
              : () => Navigator.pop(context),
          child: Text(
            currentAction == 'verify'
                ? 'Request Revision'
                : currentAction == 'close'
                ? 'Review'
                : 'Cancel',
          ),
        ),
        FilledButton(
          onPressed: saving ? null : submit,
          child: Text(
            saving
                ? 'Saving…'
                : currentAction == 'update' && progress == 100
                ? 'Submit for Verification'
                : currentAction == 'close'
                ? 'Approve Closure'
                : currentAction == 'update'
                ? 'Save Update'
                : actionLabels[currentAction]!,
          ),
        ),
      ],
    ),
  );

  Widget assigneePicker({
    required String label,
    required String role,
    required String? selected,
    required ValueChanged<String?> onChanged,
    bool optional = false,
  }) {
    final people = widget.staff
        .where((person) => person['role'] == role)
        .toList();
    return DropdownButtonFormField<String>(
      initialValue: selected,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        helperText: people.isEmpty
            ? 'No eligible staff have project access.'
            : optional
            ? 'Leave blank to keep the current worker or let the supervisor assign one.'
            : null,
        helperMaxLines: 3,
      ),
      items: [
        if (optional)
          const DropdownMenuItem(
            value: '',
            child: Text('Leave worker unchanged'),
          ),
        for (final person in people)
          DropdownMenuItem(
            value: person['id'] as String,
            child: Text(
              textOf(person, 'name'),
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: saving || people.isEmpty ? null : onChanged,
    );
  }
}

class UploadForm extends StatefulWidget {
  const UploadForm({
    super.key,
    required this.api,
    required this.id,
    required this.draft,
    this.projectName,
    this.request,
    this.cover,
    this.initialStage = "Before",
  });
  final String? projectName;
  final Data? request;
  final Widget? cover;
  final String initialStage;
  final FieldDraft draft;
  final Api api;
  final String id;
  @override
  State<UploadForm> createState() => _UploadFormState();
}

class _UploadFormState extends State<UploadForm> {
  late String stage = widget.initialStage;
  final List<Map<String, dynamic>> selected = [];
  String? error;
  bool busy = true, uploading = false;
  String newReference() {
    final random = Random.secure();
    return List.generate(
      24,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  @override
  void initState() {
    super.initState();
    loadDraft();
  }

  Future<void> restore() async {
    try {
      final saved = await widget.draft.read();
      if (!mounted || saved == null) return;
      stage = saved['stage'] as String;
      final list = saved['photos'] as List? ?? [saved];
      for (final item in list) {
        final photo = Map<String, dynamic>.from(item as Map);
        photo['reference'] ??= newReference();
        selected.add(photo);
      }
    } catch (_) {
      error = 'Could not read the saved photo draft.';
    }
    if (mounted) setState(() {});
  }

  Future<void> loadDraft() async {
    try {
      await restore();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> pick(ImageSource source) async {
    setState(() => busy = true);
    try {
      final files = source == ImageSource.gallery && !kIsWeb
          ? await ImagePicker().pickMultiImage(maxWidth: 2200, imageQuality: 85)
          : [
              await ImagePicker().pickImage(
                source: source,
                maxWidth: 2200,
                imageQuality: 85,
              ),
            ].whereType<XFile>().toList();
      for (final file in files) {
        if (await file.length() > 10 * 1024 * 1024) {
          throw const ApiException('Choose photos under 10 MB each.', 413);
        }
        final mime =
            file.mimeType ??
            (file.name.toLowerCase().endsWith('.png')
                ? 'image/png'
                : file.name.toLowerCase().endsWith('.webp')
                ? 'image/webp'
                : 'image/jpeg');
        final bytes = await file.readAsBytes();
        selected.add({
          'name': file.name,
          'mime': mime,
          'bytes': bytes,
          'reference': newReference(),
        });
      }
      error = null;
    } catch (e) {
      error = e is ApiException
          ? e.message
          : 'Could not open the photo picker.';
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> persist() => widget.draft.save({
    'stage': stage,
    'photos': selected.map((p) => Map.of(p)).toList(),
  });
  Future<void> upload({bool draftOnly = false}) async {
    if (busy || selected.isEmpty) return;
    setState(() {
      busy = true;
      uploading = !draftOnly;
      error = null;
    });
    try {
      await persist();
      if (!draftOnly) {
        while (selected.isNotEmpty) {
          final photo = selected.first;
          await widget.api.upload(
            widget.id,
            stage,
            photo['bytes'] as Uint8List,
            photo['mime'] as String,
            photo['reference'] as String,
            projectOnly: widget.projectName != null,
          );
          selected.removeAt(0);
          if (selected.isNotEmpty) await persist();
        }
        await widget.draft.remove();
      }
      if (mounted) Navigator.pop(context, !draftOnly);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          uploading = false;
          error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: _FieldDialog(
      request: widget.request,
      cover: widget.cover,
      busy: busy,
      title: widget.projectName == null
          ? 'Add Photos'
          : 'Upload to ${widget.projectName}',
      content: SizedBox(
        width: 390,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!kIsWeb && MediaQuery.sizeOf(context).width < 600)
              SegmentedButton<String>(
                style: SegmentedButton.styleFrom(
                  selectedBackgroundColor: fieldGreen,
                  selectedForegroundColor: Colors.white,
                  backgroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                ),
                showSelectedIcon: false,
                segments: [
                  for (final label in ['Before', 'Progress', 'After'])
                    ButtonSegment(value: label, label: Text(label)),
                ],
                selected: {stage},
                onSelectionChanged: busy
                    ? null
                    : (value) => setState(() {
                        stage = value.single;
                        for (final photo in selected) {
                          photo['reference'] = newReference();
                        }
                      }),
              )
            else
              selectField(
                'Photo Stage',
                stage,
                const ['Before', 'Progress', 'After'],
                (value) {
                  if (!busy) {
                    setState(() {
                      stage = value!;
                      for (final photo in selected) {
                        photo['reference'] = newReference();
                      }
                    });
                  }
                },
              ),
            const SizedBox(height: 14),
            CustomPaint(
              foregroundPainter: const CaptureBorder(),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,

                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  children: [
                    const Icon(
                      Icons.photo_camera_outlined,
                      color: fieldGreen,
                      size: 44,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Add $stage Photos',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(switch (stage) {
                      'Before' =>
                        'Capture or select photos showing the issue before work starts.',
                      'After' => 'Capture the completed work.',
                      _ => 'Capture work in progress.',
                    }, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (!kIsWeb)
                          OutlinedButton.icon(
                            onPressed: busy
                                ? null
                                : () => pick(ImageSource.camera),
                            icon: const Icon(Icons.camera_alt_outlined),
                            label: const Text('Camera'),
                          ),
                        OutlinedButton.icon(
                          onPressed: busy
                              ? null
                              : () => pick(ImageSource.gallery),
                          icon: const Icon(Icons.image_outlined),
                          label: const Text('Gallery'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (selected.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'Selected Photos (${selected.length})',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final photo in selected)
                    Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.memory(
                            photo['bytes'] as Uint8List,
                            width: 105,
                            height: 88,
                            fit: BoxFit.cover,
                            cacheWidth: 210,
                            errorBuilder: (_, _, _) => const SizedBox(
                              width: 105,
                              height: 88,
                              child: Icon(Icons.image_not_supported_outlined),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 3,
                          right: 3,
                          child: IconButton.filledTonal(
                            tooltip: 'Remove photo',
                            constraints: const BoxConstraints.tightFor(
                              width: 30,
                              height: 30,
                            ),
                            padding: EdgeInsets.zero,
                            onPressed: busy
                                ? null
                                : () => setState(() => selected.remove(photo)),
                            icon: const Icon(Icons.close, size: 17),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ],
            if (error != null)
              Text(error!, style: const TextStyle(color: Color(0xffa52b24))),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: busy || selected.isEmpty
              ? null
              : () => upload(draftOnly: true),
          child: const Text('Save Draft'),
        ),
        FilledButton(
          onPressed: selected.isEmpty || busy ? null : upload,
          child: busy
              ? OperationProgress(uploading ? 'Uploading photo…' : 'Preparing…')
              : const Text('Upload Photo'),
        ),
      ],
    ),
  );
}
