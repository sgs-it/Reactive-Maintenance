import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'api.dart';
import 'field_ui.dart';
import 'mobile_request_photo.dart';
import 'request_notifications.dart';
import 'main.dart';
import 'complaint.dart';
import 'forms.dart';
import 'field_draft.dart';
import 'download.dart';
import 'web_dashboard.dart';
import 'ui_labels.dart';
import 'report_analytics.dart';
import 'user_accounts.dart';

const _workQueues = [
  ('Unassigned', 'Unassigned'),
  ('Due today', 'Due Today'),
  ('Verification', 'Awaiting Verification'),
  ('Overdue', 'Overdue'),
];

const _reportStatuses = [
  ('All', 'All Statuses'),
  ('Open', 'Open'),
  ('In progress', 'In Progress'),
  ('Closed', 'Closed'),
  ('Active', 'All Unclosed'),
  ..._workQueues,
];

class Workspace extends StatefulWidget {
  const Workspace({
    super.key,
    required this.api,
    required this.user,
    required this.onSignOut,
  });
  final Api api;
  final Data user;
  final VoidCallback onSignOut;
  @override
  State<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<Workspace> {
  Data? snapshot;
  String? error;
  String search = '';
  String filter = 'All';
  String reportStatus = 'All';
  String? jobFilter;
  String? staffFilter;
  int tab = 0;
  bool filtersExpanded = false;
  String alertFilter = 'All';
  bool busy = false;
  String? selectedComplaint;
  final webSearch = TextEditingController();
  final requestScroll = ScrollController(keepScrollOffset: false);
  Timer? accessRefresh;
  bool get client => widget.user['role'] == 'client';
  bool get canCreateProject =>
      ['engineer', 'manager'].contains(widget.user['role']);
  bool get canManageAccounts =>
      ['engineer', 'manager'].contains(widget.user['role']);
  bool get canReport =>
      ['engineer', 'manager', 'supervisor'].contains(widget.user['role']);
  List<Data> get jobs => records(snapshot ?? {}, 'jobs');
  List<Data> get writableJobs =>
      jobs.where((job) => job['can_write'] != false).toList();
  List<Data> get complaints => records(snapshot ?? {}, 'complaints');
  Map<String, String> get assignees => {
    for (final row in complaints)
      if (row['assigned_to'] case final String id)
        id: textOf(row, 'assignee', 'Staff'),
    for (final person in records(snapshot ?? {}, 'staff'))
      textOf(person, 'id'): textOf(person, 'name'),
  };

  @override
  void initState() {
    super.initState();
    refresh();
    poll = Timer.periodic(const Duration(minutes: 1), (_) => refresh());
  }

  Timer? poll;

  @override
  void dispose() {
    accessRefresh?.cancel();
    poll?.cancel();
    webSearch.dispose();
    requestScroll.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.api.get('workspace');
      if (mounted) {
        accessRefresh?.cancel();
        if (result['next_access_change'] case final String timestamp) {
          final change = DateTime.tryParse(timestamp);
          if (change != null) {
            final delay = change.difference(DateTime.now());
            accessRefresh = Timer(
              delay.isNegative
                  ? Duration.zero
                  : delay + const Duration(milliseconds: 200),
              () {
                if (!mounted) return;
                Navigator.of(context).popUntil((route) => route.isFirst);
                setState(() {
                  snapshot = null;
                  jobFilter = null;
                  selectedComplaint = null;
                });
                refresh();
              },
            );
          }
        }
        setState(() {
          if (snapshot == null &&
              !kIsWeb &&
              !client &&
              widget.user['role'] != 'manager' &&
              records(result, 'complaints').any(isAssignedToMe)) {
            filter = 'My assigned';
          }
          snapshot = result;
          if (jobFilter != null && !jobs.any((job) => job['id'] == jobFilter)) {
            jobFilter = null;
          }
          if (staffFilter != null &&
              staffFilter != 'unassigned' &&
              !assignees.containsKey(staffFilter)) {
            staffFilter = null;
          }
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Data jobFor(Data complaint) => jobs.firstWhere(
    (job) => job['id'] == complaint['job_id'],
    orElse: () => {},
  );

  List<Data> siteHistory(Data current) {
    final site = jobFor(current);
    String norm(dynamic v) => (v ?? '').toString().trim().toLowerCase();
    return complaints.where((row) {
      final job = jobFor(row);
      return row['id'] != current['id'] &&
          norm(job['site']) == norm(site['site']) &&
          norm(job['location']) == norm(site['location']) &&
          norm(job['client_name']) == norm(site['client_name']);
    }).toList();
  }

  Future<void> open(Data complaint, {bool photosFirst = false}) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ComplaintPage(
          api: widget.api,
          user: widget.user,
          complaint: complaint,
          photosFirst: photosFirst,
          related: siteHistory(complaint),
          onOpen: open,
          job: jobFor(complaint),
        ),
      ),
    );
    if (mounted) await refresh();
  }

  Future<void> create({bool job = false, String? projectId}) async {
    final created = await showDialog<Data>(
      context: context,
      builder: (_) => EntryForm(
        api: widget.api,
        jobs: jobs,
        createJob: job,
        allowPhotos: !client,
        initialProjectId: projectId ?? jobFilter,
        requester: widget.user['name'] as String,
      ),
    );
    if (created != null && mounted) {
      setState(() {
        tab = job ? 2 : 1;
        if (!job) selectedComplaint = created['id'] as String;
        filter = 'All';
        search = '';
        webSearch.clear();
        jobFilter = null;
        staffFilter = null;
      });
      await refresh();
      if (!mounted) return;
      final message = job
          ? (created['photos_linked'] == true
                ? 'Project created and linked to CompanyCam.'
                : 'Project created. Select Link CompanyCam to enable photos.')
          : (created['photo_uploaded'] == true
                ? 'Service request created and photo uploaded to CompanyCam.'
                : 'Service request ${created['code']} saved.');
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> uploadProjectPhoto(Data job) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => UploadForm(
        api: widget.api,
        id: job['id'] as String,
        projectName: job['site'] as String,
        draft: FieldDraft(
          "${FieldDraft.prefix(widget.api.serverOrigin, widget.user['id'] as String)}project|${job['id']}|photo",
        ),
      ),
    );
    if (!mounted || result == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result
              ? 'Photo uploaded to ${job['site']} in CompanyCam.'
              : 'Draft saved. Reopen this project upload form to continue.',
        ),
      ),
    );
  }

  Future<void> linkPhotos(Data job) async {
    if (busy) return;
    setState(() => busy = true);
    String message;
    try {
      await widget.api.post('jobs/${job['id']}/companycam', {});
      message = 'CompanyCam project linked.';
    } catch (failure) {
      message = failure.toString();
    }
    if (!mounted) return;
    setState(() => busy = false);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
    await refresh();
  }

  Future<void> export(String format, {String? scope}) async {
    try {
      final report = await widget.api.report(format, {
        'scope': scope ?? filter,
        'search': search.trim(),
        'job': ?jobFilter,
        'assignee': ?staffFilter,
      });
      if (mounted) downloadReport(report.bytes, format, report.filename);
    } catch (failure) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(failure.toString())));
      }
    }
  }

  void showQueue(String value, {String? jobId}) {
    setState(() {
      tab = 1;
      filter = value;
      search = '';
      webSearch.clear();
      jobFilter = jobId;
      staffFilter = null;
      filtersExpanded = false;
      selectedComplaint = null;
    });
  }

  bool matches(Data row, [String? scope]) {
    if (staffFilter != null && staffKey(row) != staffFilter) return false;
    return matchesScope(row, scope ?? filter);
  }

  bool matchesScope(Data row, String scope) {
    if (jobFilter != null && row['job_id'] != jobFilter) return false;
    if (!inRequestScope(row, scope)) return false;
    final term = search.trim().toLowerCase();
    if (term.isEmpty) return true;
    final job = jobFor(row);
    return [
      row['code'],
      row['title'],
      row['category'],
      job['site'],
      job['location'],
      job['code'],
      job['client_name'],
    ].any((value) => value?.toString().toLowerCase().contains(term) ?? false);
  }

  bool inRequestScope(Data row, String scope) => switch (scope) {
    'Assigned' => row['assigned_to'] != null && !resolved(row),
    'My assigned' => isAssignedToMe(row),
    'Closed this month' => closedThisMonth(row),
    'High priority' => highPriority(row),
    'Due today' => row['due_today'] == true,
    'Unassigned' => row['assigned_to'] == null && !resolved(row),
    'Verification' => row['status'] == 'verification',
    'Active' => !resolved(row),
    'Open' => row['status'] == 'open',
    'In progress' => row['status'] == 'in_progress',
    'Overdue' => row['overdue'] == true,
    'Closed' || 'Solved' => resolved(row),
    _ => true,
  };

  bool isAssignedToMe(Data row) {
    final id = widget.user['id'];
    return !resolved(row) &&
        (row['my_responsibility'] == true ||
            (id != null &&
                (row['assigned_to'] == id || row['supervisor_id'] == id)));
  }

  String staffKey(Data row) => (row['assigned_to'] as String?) ?? 'unassigned';

  bool highPriority(Data row) =>
      !resolved(row) && ['Critical', 'High'].contains(row['priority']);

  bool closedThisMonth(Data row) {
    final closed = DateTime.tryParse(
      textOf(row, 'closed_at'),
    )?.toUtc().add(const Duration(hours: 4));
    final now = DateTime.now().toUtc().add(const Duration(hours: 4));
    return resolved(row) &&
        closed?.year == now.year &&
        closed?.month == now.month;
  }

  Widget staffPicker({String? scope}) {
    final matching = complaints.where(
      (row) => matchesScope(row, scope ?? filter),
    );
    final counts = <String, int>{};
    for (final row in matching) {
      counts.update(staffKey(row), (count) => count + 1, ifAbsent: () => 1);
    }
    final people = assignees.entries.toList()
      ..sort((a, b) => a.value.toLowerCase().compareTo(b.value.toLowerCase()));
    final names = <String, int>{};
    for (final person in people) {
      names.update(person.value, (count) => count + 1, ifAbsent: () => 1);
    }
    final choices = [
      (
        'all',
        'All Assignees',
        counts.values.fold(0, (total, count) => total + count),
      ),
      for (final person in people)
        (
          person.key,
          names[person.value] == 1
              ? person.value
              : '${person.value} · ${person.key.split('-').last.substring(0, 6)}',
          counts[person.key] ?? 0,
        ),
      ('unassigned', 'Unassigned', counts['unassigned'] ?? 0),
    ];
    return DropdownButtonFormField<String>(
      key: ValueKey(('assignee', staffFilter)),
      initialValue: staffFilter ?? 'all',
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Assigned To',
        prefixIcon: Icon(Icons.person_outline_rounded, size: 19),
        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ),
      items: [
        for (final (id, label, count) in choices)
          DropdownMenuItem(
            value: id,
            child: Text('$label ($count)', overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (value) => setState(() {
        staffFilter = value == 'all' ? null : value;
        selectedComplaint = null;
      }),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, space) {
      if (kIsWeb) return webWorkspace(space.maxWidth >= 1060);
      final wide = space.maxWidth >= 960;
      final visibleTabs = [
        0,
        1,
        if (client || wide) 2 else 6,
        if (!client) 3,
        4,
      ];
      final menuTabs = [0, 1, 2, if (!client) 3, 4];
      const phoneLabels = [
        'Home',
        'Requests',
        'Projects',
        'Alerts',
        'Profile',
        'Reports',
        'Photos',
      ];
      final name = textOf(widget.user, 'name');
      final avatar = CircleAvatar(
        radius: 18,
        backgroundColor: const Color(0xff17832e),
        child: Text(
          name
              .split(' ')
              .where((part) => part.isNotEmpty)
              .take(2)
              .map((part) => part[0])
              .join(),
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
      );
      final label = client && tab == 0
          ? 'Client Portal'
          : tab == 6
          ? 'Photos'
          : workspaceDestinations[tab].$2;
      return Scaffold(
        appBar: wide
            ? null
            : AppBar(
                title: tab == 0
                    ? const Brand()
                    : tab == 1
                    ? Row(
                        children: [
                          const Brand(),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              client ? 'Service Requests' : 'Assigned Requests',
                              maxLines: 2,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      )
                    : Text(
                        switch (tab) {
                          1 =>
                            client ? 'Service Requests' : 'Assigned Requests',
                          3 => 'Notifications',
                          4 => 'Profile & Settings',
                          _ => label,
                        },
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                actions: [
                  if (tab == 1)
                    IconButton(
                      tooltip: newServiceRequestLabel,
                      onPressed: () => create(),
                      icon: const Icon(Icons.add),
                    ),
                  if (tab == 3)
                    IconButton(
                      tooltip: 'Profile & Settings',
                      onPressed: () => setState(() => tab = 4),
                      icon: const Icon(Icons.settings_outlined),
                    ),

                  if (tab == 0 && !client)
                    IconButton(
                      tooltip: 'Open alerts',
                      onPressed: () => setState(() => tab = 3),
                      icon: const Icon(Icons.notifications_none_rounded),
                    ),
                  if (tab == 0)
                    IconButton(
                      tooltip: 'Open profile',
                      onPressed: () => setState(() => tab = 4),
                      icon: avatar,
                    ),
                  const SizedBox(width: 8),
                ],
              ),
        drawer: wide
            ? null
            : Drawer(
                child: SafeArea(
                  child: ListView(
                    children: [
                      const Padding(
                        padding: EdgeInsets.all(20),
                        child: Brand(),
                      ),
                      for (final index in [...menuTabs, if (!client) 6])
                        ListTile(
                          leading: Icon(
                            index == 6
                                ? Icons.photo_camera_outlined
                                : workspaceDestinations[index].$1,
                          ),
                          title: Text(
                            index == 6
                                ? 'Photos'
                                : workspaceDestinations[index].$2,
                          ),
                          selected: index == tab,
                          onTap: () {
                            Navigator.pop(context);
                            setState(() => tab = index);
                          },
                        ),
                    ],
                  ),
                ),
              ),
        bottomNavigationBar: wide
            ? null
            : Material(
                color: Colors.white,
                elevation: 4,
                shadowColor: fieldBorder,
                child: SafeArea(
                  top: false,
                  child: Row(
                    children: [
                      for (final index in visibleTabs)
                        Expanded(
                          child: Semantics(
                            selected: index == tab,
                            button: true,
                            child: InkWell(
                              onTap: () => setState(() => tab = index),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 9,
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Badge(
                                      isLabelVisible:
                                          index == 3 &&
                                          complaints.any(
                                            (r) =>
                                                r['overdue'] == true ||
                                                r['status'] == 'verification' ||
                                                r['status'] ==
                                                    'engineer_review',
                                          ),
                                      child: Icon(
                                        switch (index) {
                                          0 =>
                                            index == tab
                                                ? Icons.home
                                                : Icons.home_outlined,
                                          1 =>
                                            index == tab
                                                ? Icons.assignment
                                                : Icons.assignment_outlined,
                                          6 => Icons.photo_camera_outlined,
                                          _ => workspaceDestinations[index].$1,
                                        },
                                        color: index == tab
                                            ? const Color(0xff15822b)
                                            : muted,
                                        size: 23,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      phoneLabels[index],
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: index == tab ? green : muted,
                                        fontWeight: index == tab
                                            ? FontWeight.bold
                                            : FontWeight.normal,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Container(
                                      width: 25,
                                      height: 2,
                                      decoration: BoxDecoration(
                                        color: index == tab
                                            ? const Color(0xff138424)
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(2),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
        body: SafeArea(
          child: Row(
            children: [
              if (wide)
                Container(
                  width: 226,
                  color: const Color(0xff102e23),
                  padding: const EdgeInsets.fromLTRB(18, 24, 18, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(left: 9),
                        child: Brand(inverse: true),
                      ),
                      const SizedBox(height: 9),
                      const Padding(
                        padding: EdgeInsets.only(left: 9),
                        child: Text(
                          'Reactive Maintenance Control',
                          style: TextStyle(
                            color: Color(0xffb8cec0),
                            fontSize: 11,
                          ),
                        ),
                      ),
                      const SizedBox(height: 38),
                      for (final index in menuTabs)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 5),
                          child: ListTile(
                            selected: index == tab,
                            selectedTileColor: const Color(0xff28513d),
                            iconColor: const Color(0xffb4cbbd),
                            textColor: const Color(0xffe0ebe3),
                            selectedColor: Colors.white,
                            dense: true,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(9),
                            ),
                            leading: Icon(
                              workspaceDestinations[index].$1,
                              size: 21,
                            ),
                            title: Text(workspaceDestinations[index].$2),
                            onTap: () => setState(() => tab = index),
                          ),
                        ),
                      const Spacer(),
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 8,
                        ),
                        leading: avatar,
                        title: Text(
                          name,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                          ),
                        ),
                        subtitle: Text(
                          roleLabels[widget.user['role']] ?? '',
                          style: const TextStyle(
                            color: Color(0xffb8cec0),
                            fontSize: 11,
                          ),
                        ),
                        onTap: () => setState(() => tab = 4),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: Column(
                  children: [
                    if (wide)
                      Container(
                        height: 65,
                        color: Colors.white,
                        padding: EdgeInsets.symmetric(
                          horizontal: wide ? 28 : 17,
                        ),
                        child: Row(
                          children: [
                            if (wide)
                              Text(
                                label,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                ),
                              )
                            else
                              const Brand(),
                            const Spacer(),
                            IconButton(
                              tooltip: 'Refresh',
                              onPressed: busy ? null : refresh,
                              icon: const Icon(Icons.refresh_rounded),
                            ),
                            const SizedBox(width: 6),
                            InkWell(
                              onTap: () => setState(() => tab = 4),
                              customBorder: const CircleBorder(),
                              child: avatar,
                            ),
                          ],
                        ),
                      ),
                    if (busy)
                      const LinearProgressIndicator(minHeight: 2)
                    else
                      const Divider(height: 1, color: line),
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: refresh,
                        child: ListView(
                          key: PageStorageKey(('workspace-tab', tab)),
                          controller: tab == 1 && !wide ? requestScroll : null,
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(
                            wide ? 29 : 16,
                            22,
                            wide ? 29 : 16,
                            34,
                          ),
                          children: [
                            if (error != null)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Panel(
                                  child: Row(
                                    children: [
                                      Expanded(child: Text(error!)),
                                      TextButton(
                                        onPressed: refresh,
                                        child: const Text('Retry'),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            if (snapshot != null || tab == 4)
                              switch (tab) {
                                0 => overview(wide, name),
                                1 => register(wide),
                                2 => jobList(),
                                3 => alerts(),
                                6 => phonePhotos(),
                                _ => profile(),
                              },
                            if (tab == 1 && !wide && snapshot != null)
                              for (final row in complaints.where(matches))
                                mobileRequestCard(row),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget webWorkspace(bool desktop) {
    final name = textOf(widget.user, 'name');
    final initials = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .take(2)
        .map((part) => part[0])
        .join();
    final role = roleLabels[widget.user['role']] ?? '';
    final board = tab == 0 || tab == 1;
    final avatar = CircleAvatar(
      radius: 17,
      backgroundColor: const Color(0xffd8efe6),
      foregroundColor: webGreen,
      child: Text(
        initials,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900),
      ),
    );

    return Scaffold(
      backgroundColor: const Color(0xffedf3f5),
      body: SafeArea(
        child: Row(
          children: [
            if (desktop)
              WebSidebar(
                selected: tab,
                client: client,
                reports: canReport,
                onSelect: (value) => setState(() => tab = value),
                onSignOut: widget.onSignOut,
              ),
            Expanded(
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xfff6f8fb),
                      Color(0xffedf3f5),
                      Color(0xffe4efef),
                    ],
                  ),
                ),
                child: Column(
                  children: [
                    Container(
                      height: 64,
                      padding: EdgeInsets.symmetric(
                        horizontal: desktop ? 21 : 15,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: .85),
                        border: const Border(
                          bottom: BorderSide(color: webLine),
                        ),
                      ),
                      child: Row(
                        children: [
                          if (!desktop) ...[
                            const Brand(),
                            if (client)
                              const Padding(
                                padding: EdgeInsets.only(left: 9),
                                child: Text(
                                  'Client Portal',
                                  style: TextStyle(
                                    color: webMuted,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                          ],
                          const Spacer(),
                          if (desktop)
                            SizedBox(
                              width: 280,
                              height: 38,
                              child: webSearchBox(),
                            ),
                          if (desktop && !client)
                            IconButton(
                              tooltip: 'Alerts',
                              onPressed: () => setState(() => tab = 3),
                              icon: const Icon(
                                Icons.notifications_none_rounded,
                                color: webInk,
                              ),
                            ),
                          if (desktop) ...[
                            IconButton(
                              tooltip: 'Refresh',
                              onPressed: busy ? null : refresh,
                              icon: const Icon(
                                Icons.refresh_rounded,
                                color: webInk,
                                size: 19,
                              ),
                            ),
                            const SizedBox(width: 8),
                            TextButton(
                              onPressed: () => setState(() => tab = 4),
                              child: Row(
                                children: [
                                  avatar,
                                  const SizedBox(width: 8),
                                  Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        name,
                                        style: const TextStyle(
                                          color: webInk,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                      Text(
                                        role,
                                        style: const TextStyle(
                                          color: webMuted,
                                          fontSize: 10,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(width: 5),
                                  const Icon(
                                    Icons.expand_more_rounded,
                                    color: webInk,
                                    size: 17,
                                  ),
                                ],
                              ),
                            ),
                          ] else
                            PopupMenuButton<int>(
                              tooltip: 'Open Menu',
                              icon: const Icon(
                                Icons.menu_rounded,
                                color: webInk,
                              ),
                              onSelected: (value) {
                                if (value == 6) {
                                  widget.onSignOut();
                                  return;
                                }
                                setState(() => tab = value);
                              },
                              itemBuilder: (_) => [
                                for (final index in [
                                  0,
                                  2,
                                  1,
                                  if (!client) 3,
                                  if (canReport) 5,
                                  4,
                                ])
                                  PopupMenuItem(
                                    value: index,
                                    child: Text(
                                      workspaceDestinations[index].$2,
                                    ),
                                  ),
                                const PopupMenuItem(
                                  value: 6,
                                  child: Text(signOutLabel),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                    if (busy) const LinearProgressIndicator(minHeight: 2),
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: refresh,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(
                            desktop ? 20 : 13,
                            desktop ? 15 : 12,
                            desktop ? 20 : 13,
                            28,
                          ),
                          children: [
                            if (error != null)
                              WebCard(
                                child: Row(
                                  children: [
                                    Expanded(child: Text(error!)),
                                    TextButton(
                                      onPressed: refresh,
                                      child: const Text('Retry'),
                                    ),
                                  ],
                                ),
                              ),
                            if (snapshot != null || tab == 4)
                              if (board)
                                webBoard(desktop)
                              else
                                switch (tab) {
                                  2 => jobList(),
                                  3 => alerts(),
                                  5 => webReports(),
                                  _ => profile(),
                                },
                          ],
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
    );
  }

  Widget webSearchBox() => TextField(
    controller: webSearch,
    style: const TextStyle(color: webInk, fontSize: 13),
    decoration: InputDecoration(
      hintText: 'Search projects, sites, or requests',
      hintStyle: const TextStyle(color: webMuted, fontSize: 12),
      prefixIcon: const Icon(Icons.search_rounded, size: 19, color: webInk),
      suffixIcon: search.isEmpty
          ? null
          : IconButton(
              tooltip: 'Clear Search',
              icon: const Icon(Icons.close, size: 16),
              onPressed: () {
                webSearch.clear();
                setState(() => search = '');
              },
            ),
      fillColor: const Color(0xfff1f5f9),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
    ),
    onChanged: (value) => setState(() {
      search = value;
      if (tab != 0 && tab != 1) tab = 1;
    }),
  );

  Widget webBoard(bool desktop) {
    final active = complaints.where((row) => !resolved(row)).length;
    final progress = complaints
        .where((row) => row['status'] == 'in_progress')
        .length;
    final overdue = complaints.where((row) => row['overdue'] == true).length;
    final done = complaints.length - active;
    final assignmentFilter = !client && (tab == 1 || staffFilter != null)
        ? staffPicker()
        : null;
    final rows = complaints.where(matches).toList();
    final selected = rows.isEmpty
        ? null
        : rows.firstWhere(
            (row) => row['id'] == selectedComplaint,
            orElse: () => rows.first,
          );
    final filters = [
      for (final (id, label) in [
        ('All', 'All Statuses'),
        ('Open', 'Open'),
        if (!client) ('Active', 'All Unclosed'),
        ('In progress', 'In Progress'),
        if (!client) ..._workQueues,
        (client ? 'Solved' : 'Closed', 'Closed'),
        if (!client) ('My assigned', 'Assigned to Me'),
      ])
        (id, label, complaints.where((row) => matches(row, id)).length),
    ];
    void selectFilter(String value) => setState(() {
      filter = value;
      selectedComplaint = null;
    });
    final metrics = [
      (
        'Unclosed Requests',
        active,
        Icons.chat_bubble_outline_rounded,
        const Color(0xff00864c),
        const Color(0xffe5f7f0),
        'Active',
      ),
      (
        'In Progress',
        progress,
        Icons.build_outlined,
        const Color(0xff086ed8),
        const Color(0xffeaf3ff),
        'In progress',
      ),
      if (!client)
        (
          'Overdue',
          overdue,
          Icons.alarm_rounded,
          const Color(0xffcf3946),
          const Color(0xffffedf0),
          'Overdue',
        ),
      (
        'Closed',
        done,
        Icons.check_rounded,
        const Color(0xff039054),
        const Color(0xffe6f8ef),
        client ? 'Solved' : 'Closed',
      ),
    ];
    final requestAction = WebAction(
      label: newServiceRequestLabel,
      icon: Icons.add,
      onTap: () => create(),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (client && !desktop)
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xff004135), Color(0xff008054)],
              ),
              borderRadius: BorderRadius.circular(15),
            ),
            child: Stack(
              children: [
                const Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: LandscapeBands(tint: Color(0xff5bdfa5)),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tab == 1 ? 'My Service Requests' : 'My Projects',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 25,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -.4,
                        ),
                      ),
                      const SizedBox(height: 5),
                      const Text(
                        'Track maintenance requests and resolutions at your sites.',
                        style: TextStyle(
                          color: Color(0xffe1f4e9),
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          )
        else
          DashboardHeading(
            tab == 1 ? 'Service Requests' : 'Dashboard',
            client
                ? 'Maintenance requests at your assigned sites.'
                : 'Reactive maintenance · Projects, service requests and resolution tracking',
            action: desktop ? requestAction : null,
          ),
        if (!desktop) ...[
          const SizedBox(height: 12),
          Align(alignment: Alignment.centerRight, child: requestAction),
        ],
        if (tab == 0 && (desktop || !client)) ...[
          const SizedBox(height: 15),
          MetricCards(
            columns: desktop ? metrics.length : 2,
            metrics: [
              for (final (label, value, icon, accent, tint, scope) in metrics)
                MetricTile(
                  label: label,
                  value: value,
                  icon: icon,
                  accent: accent,
                  tint: tint,
                  selected: filter == scope,
                  onTap: () => showQueue(scope),
                ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        if (tab == 1) sitePicker(),
        if (desktop)
          WebWorkbench(
            queue: WebQueue(
              rows: rows,
              active: complaints.where((row) => matches(row, 'Active')).length,
              filter: filter,
              filters: filters,
              selected: selected?['id'] as String?,
              client: client,
              jobFor: jobFor,
              onSelect: (row) =>
                  setState(() => selectedComplaint = row['id'] as String),
              onFilter: selectFilter,
              onExport: canReport ? export : null,
              onClearJob: () => setState(() => jobFilter = null),
              jobLabel: jobLabel,
              assignmentFilter: assignmentFilter,
              assignee: staffFilter,
            ),
            detail: selected == null
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text(
                      'Select a service request to view its details.',
                      style: TextStyle(color: webMuted),
                    ),
                  )
                : ComplaintPage(
                    key: ValueKey(selected['id']),
                    api: widget.api,
                    user: widget.user,
                    complaint: selected,
                    related: siteHistory(selected),
                    onOpen: open,
                    job: jobFor(selected),
                    embedded: true,
                    onChanged: refresh,
                  ),
          )
        else ...[
          SizedBox(height: 42, child: webSearchBox()),
          const SizedBox(height: 9),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: [
              for (final (id, label, count) in filters)
                FilterPill(
                  label: '$label ($count)',
                  selected: filter == id,
                  onTap: () => selectFilter(id),
                ),
              if (jobLabel != null)
                InputChip(
                  label: Text(jobLabel!),
                  onDeleted: () => setState(() => jobFilter = null),
                ),
            ],
          ),
          const SizedBox(height: 9),
          if (assignmentFilter != null) ...[
            assignmentFilter,
            const SizedBox(height: 9),
          ],
          if (rows.isEmpty)
            const WebCard(
              child: Text('No service requests match these filters.'),
            ),
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: mobileWebRow(row),
            ),
        ],
      ],
    );
  }

  String? get jobLabel {
    for (final job in jobs) {
      if (job['id'] == jobFilter) return textOf(job, 'site');
    }
    return null;
  }

  Widget mobileWebRow(Data row) => WebCard(
    padding: EdgeInsets.zero,
    child: Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => open(row),
        child: Padding(
          padding: const EdgeInsets.all(13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      textOf(row, 'code'),
                      style: const TextStyle(
                        color: webGreen,
                        fontWeight: FontWeight.w900,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  if (!client) ...[
                    PriorityTag(textOf(row, 'priority')),
                    const SizedBox(width: 5),
                  ],
                  StatusTag(row: row),
                ],
              ),
              const SizedBox(height: 7),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      textOf(row, 'title'),
                      style: const TextStyle(
                        color: webInk,
                        fontWeight: FontWeight.w900,
                        fontSize: 17,
                      ),
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, color: webMuted),
                ],
              ),
              const SizedBox(height: 3),
              Row(
                children: [
                  const Icon(Icons.place_outlined, size: 15, color: webGreen),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      textOf(jobFor(row), 'site'),
                      style: const TextStyle(color: webMuted, fontSize: 12),
                    ),
                  ),
                ],
              ),
              if (client) ...[
                const SizedBox(height: 10),
                ClientStageLine(textOf(row, 'status')),
              ],
            ],
          ),
        ),
      ),
    ),
  );

  Widget webReports() {
    final rows = complaints.where((row) => matches(row, reportStatus)).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const DashboardHeading(
          'Reports',
          'Review service requests by status and assignee, then export the filtered results.',
        ),
        const SizedBox(height: 15),
        WebCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Service Request Report',
                style: TextStyle(
                  color: webInk,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'Status',
                style: TextStyle(color: webInk, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 5),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final (scope, label) in _reportStatuses)
                    FilterPill(
                      label: label,
                      selected: reportStatus == scope,
                      onTap: () => setState(() => reportStatus = scope),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 350),
                child: staffPicker(scope: reportStatus),
              ),
              sitePicker(),
              if (jobLabel != null || search.isNotEmpty) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    if (jobLabel != null)
                      InputChip(
                        label: Text(jobLabel!),
                        onDeleted: () => setState(() => jobFilter = null),
                      ),
                    if (search.isNotEmpty)
                      InputChip(
                        label: Text('Search: $search'),
                        onDeleted: () => setState(() {
                          search = '';
                          webSearch.clear();
                        }),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              Text(
                '${rows.length} matching ${rows.length == 1 ? 'service request' : 'service requests'}',
                style: const TextStyle(color: webMuted),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 7,
                children: [
                  WebAction(
                    label: downloadExcelLabel,
                    icon: Icons.download_rounded,
                    onTap: () => export('xlsx', scope: reportStatus),
                  ),
                  OutlinedButton(
                    onPressed: () => export('pdf', scope: reportStatus),
                    child: const Text(downloadPdfLabel),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        operationalInsights(rows),
        ReportAnalytics(
          key: ValueKey((reportStatus, staffFilter, jobFilter, search)),
          rows: rows,
          selectedAssignee: staffFilter,
          onAssigneeSelected: (value) => setState(() {
            staffFilter = value;
            selectedComplaint = null;
          }),
        ),
      ],
    );
  }

  Widget overview(bool wide, String name) {
    final active = complaints.where((row) => !resolved(row)).length;
    final progress = complaints
        .where((row) => row['status'] == 'in_progress')
        .length;
    final overdue = complaints.where((row) => row['overdue'] == true).length;
    final stats = [
      (
        'Unclosed Requests',
        active,
        Icons.assignment_outlined,
        const Color(0xffe2f1e4),
        green,
        'Active',
      ),
      (
        'In Progress',
        progress,
        Icons.timelapse_rounded,
        const Color(0xffe1eff8),
        const Color(0xff225e83),
        'In progress',
      ),
      (
        'Closed',
        complaints.length - active,
        Icons.task_alt_rounded,
        const Color(0xffecf4de),
        green,
        client ? 'Solved' : 'Closed',
      ),
      if (!client)
        (
          'Overdue',
          overdue,
          Icons.warning_amber_rounded,
          const Color(0xfffff1da),
          const Color(0xff9a5815),
          'Overdue',
        ),
    ];
    if (!wide && !client) {
      final fieldStats = [
        (
          'Assigned Requests',
          Icons.assignment_outlined,
          const Color(0xffe2f1e4),
          green,
          widget.user['role'] == 'manager' ? 'Assigned' : 'My assigned',
        ),
        (
          'In Progress',
          Icons.timelapse_rounded,
          const Color(0xffe1eff8),
          const Color(0xff225e83),
          'In progress',
        ),
        (
          'Completed (This Month)',
          Icons.task_alt,
          const Color(0xffe5f4ec),
          green,
          'Closed this month',
        ),
        (
          'High Priority',
          Icons.priority_high_rounded,
          const Color(0xffffefd6),
          const Color(0xff944d11),
          'High priority',
        ),
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GardenStrip(
            art: 'welcome-palms',
            colors: const [Color(0xfff7fcff), Color(0xffdfedf6)],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const FieldGreeting(),
                Text(
                  '$name 👋',
                  style: const TextStyle(
                    fontSize: 25,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  "${roleLabels[widget.user['role']] ?? ''} · Operations",
                  style: const TextStyle(color: muted),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          const GardenStrip(
            art: 'dashboard-garden',
            colors: [Color(0xff69ac34), Color(0xff087640), Color(0xff00573d)],
            child: FractionallySizedBox(
              widthFactor: .76,
              alignment: Alignment.centerLeft,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Operations dashboard',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Keep our landscapes healthy & beautiful.',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 23,
                      height: 1.15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Manage your assigned requests, update progress, and close works on the go.',
                    style: TextStyle(color: Colors.white, fontSize: 14),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, space) => Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final (label, icon, fill, color, scope) in fieldStats)
                  SizedBox(
                    width: (space.maxWidth - 10) / 2,
                    child: Panel(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 22,
                      ),
                      onTap: () => showQueue(scope),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 17,
                            backgroundColor: fill,
                            child: Icon(icon, size: 19, color: color),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${complaints.where((row) => inRequestScope(row, scope)).length}',
                                  style: const TextStyle(
                                    fontSize: 28,
                                    height: 1.1,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  label,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    color: muted,
                                  ),
                                ),
                              ],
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
          FilledButton.icon(
            onPressed: () => create(),
            icon: const Icon(Icons.add),
            label: const Text(newServiceRequestLabel),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const FieldGreeting(),
        PageHeading(
          client ? 'Your maintenance requests' : 'Dashboard',
          client ? 'Track maintenance at your assigned locations.' : name,
          action: wide || client
              ? FilledButton.icon(
                  onPressed: () => create(),
                  icon: const Icon(Icons.add),
                  label: const Text(newServiceRequestLabel),
                )
              : null,
        ),
        const SizedBox(height: 20),
        if (!client) ...[
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(17),
              gradient: const LinearGradient(
                colors: [Color(0xff13392a), Color(0xff257453)],
              ),
            ),
            child: Stack(
              children: [
                const Positioned.fill(
                  child: CustomPaint(painter: GardenLines()),
                ),
                Padding(
                  padding: EdgeInsets.all(wide ? 27 : 19),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Maintenance at a glance',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 7),
                      Text(
                        '$active active ${active == 1 ? 'service request' : 'service requests'} across ${jobs.length} assigned ${jobs.length == 1 ? 'project' : 'projects'}.',
                        style: const TextStyle(
                          color: Color(0xffe1f2e6),
                          fontSize: 14,
                        ),
                      ),
                      if (!wide && jobs.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        if (writableJobs.isNotEmpty)
                          FilledButton.tonalIcon(
                            onPressed: () => create(),
                            icon: const Icon(Icons.add),
                            label: const Text(newServiceRequestLabel),
                          ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        LayoutBuilder(
          builder: (context, space) {
            final columns = space.maxWidth >= 660 ? stats.length : 2;
            return Wrap(
              spacing: 11,
              runSpacing: 11,
              children: [
                for (final (label, count, icon, fill, color, value) in stats)
                  SizedBox(
                    width: (space.maxWidth - 11 * (columns - 1)) / columns,
                    child: Panel(
                      onTap: () => showQueue(value),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: fill,
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: Icon(icon, color: color, size: 19),
                          ),
                          const SizedBox(height: 9),
                          Text(
                            '$count',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 27,
                              height: 1.05,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            label,
                            style: const TextStyle(color: muted, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Recent Service Requests',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 19),
              ),
            ),
            TextButton(
              onPressed: () => showQueue('All'),
              child: const Text('View All Requests'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        queue(complaints.take(5).toList(), wide),
      ],
    );
  }

  Widget register(bool wide) {
    final shown = complaints.where(matches).toList();
    final scopes = [
      if (filter == 'All') ('All', 'All'),
      if (!client && widget.user['role'] == 'manager') ('Assigned', 'Assigned'),
      if (!client) ('My assigned', 'My Assigned'),
      if (!client && filter == 'Closed this month')
        ('Closed this month', 'Closed this month'),
      if (!client && filter == 'High priority')
        ('High priority', 'High priority'),
      ('In progress', 'In Progress'),
      (client ? 'Solved' : 'Closed', 'Completed'),
      if (filter != 'All') ('All', 'All'),
      ('Open', 'Open'),
      ('Active', 'All Unclosed'),
      if (!client) ..._workQueues,
    ];
    final scopeCounts = {
      for (final (value, _) in scopes)
        value: complaints.where((row) => matches(row, value)).length,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (wide)
          PageHeading(
            'Service Requests',
            '${shown.length} ${shown.length == 1 ? 'request' : 'requests'}',
            action: FilledButton.icon(
              onPressed: () => create(),
              icon: const Icon(Icons.add),
              label: const Text(newServiceRequestLabel),
            ),
          ),
        const SizedBox(height: 17),
        if (!wide) ...[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final (value, label) in scopes)
                  Padding(
                    padding: const EdgeInsets.only(right: 7),
                    child: ChoiceChip(
                      selected: filter == value,
                      label: Text('$label (${scopeCounts[value] ?? 0})'),
                      showCheckmark: false,
                      selectedColor: green,
                      labelStyle: TextStyle(
                        color: filter == value ? Colors.white : ink,
                      ),
                      onSelected: (_) => setState(() => filter = value),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('request-search'),
                controller: webSearch,
                decoration: const InputDecoration(
                  hintText: 'Search by RM No., location or issue',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (value) => setState(() => search = value),
              ),
            ),
            if (!wide)
              IconButton(
                tooltip: 'Project and assignee filters',
                icon: Icon(
                  Icons.filter_alt_outlined,
                  color:
                      filtersExpanded ||
                          staffFilter != null ||
                          jobFilter != null
                      ? green
                      : muted,
                ),
                onPressed: () =>
                    setState(() => filtersExpanded = !filtersExpanded),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (wide || filtersExpanded) ...[
          sitePicker(),
          if (!client) ...[const SizedBox(height: 8), staffPicker()],
          const SizedBox(height: 10),
        ],
        if (!wide &&
            (search.isNotEmpty || staffFilter != null || jobFilter != null))
          Text(
            '${shown.length} matching requests',
            style: const TextStyle(color: muted),
          ),
        if (wide)
          Wrap(
            spacing: 7,
            runSpacing: 3,
            children: [
              for (final (value, label) in [
                ('All', 'All Statuses'),
                if (!client) ('My assigned', 'Assigned to Me'),
                ('Open', 'Open'),
                ('Active', 'All Unclosed'),
                ('In progress', 'In Progress'),
                if (!client) ..._workQueues,
                (client ? 'Solved' : 'Closed', 'Closed'),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: filter == value,
                  onSelected: (_) => setState(() => filter = value),
                ),
              if (jobFilter != null)
                InputChip(
                  label: Text(
                    jobs.firstWhere((job) => job['id'] == jobFilter)['site']
                        as String,
                  ),
                  onDeleted: () => setState(() => jobFilter = null),
                ),
              if (kIsWeb &&
                  [
                    'engineer',
                    'manager',
                    'supervisor',
                  ].contains(widget.user['role']))
                PopupMenuButton<String>(
                  tooltip: 'Download Service Request Report',
                  onSelected: export,
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'xlsx',
                      child: Text(downloadExcelLabel),
                    ),
                    PopupMenuItem(value: 'pdf', child: Text(downloadPdfLabel)),
                  ],
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 9, vertical: 10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.file_download_outlined, size: 17),
                        SizedBox(width: 5),
                        Text('Export'),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        const SizedBox(height: 12),
        if (wide || shown.isEmpty) queue(shown, wide),
      ],
    );
  }

  Widget mobileRequestCard(Data row) => Padding(
    key: ValueKey(row['id']),
    padding: const EdgeInsets.only(bottom: 10),
    child: Panel(
      padding: const EdgeInsets.all(10),
      onTap: () => open(row),
      child: RequestIdentity(
        row: row,
        site: [
          jobFor(row)['site'],
          jobFor(row)['location'],
        ].whereType<String>().where((s) => s.isNotEmpty).join(' · '),
        navigable: true,
        image: MobileRequestPhoto(
          api: widget.api,
          id: row['id'] as String,
          revision: snapshot,
          fallback: ColoredBox(
            color: const Color(0xffe4efe8),
            child: Icon(
              categoryIcon(textOf(row, 'category')),
              color: fieldGreen,
            ),
          ),
        ),
      ),
    ),
  );
  Widget queue(List<Data> rows, bool wide) {
    if (rows.isEmpty) {
      return const Panel(
        child: Text(
          'No service requests match this view.',
          style: TextStyle(color: muted),
        ),
      );
    }
    if (!wide) return Column(children: rows.map(mobileRequestCard).toList());
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          if (wide)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 14, 18, 12),
              child: Row(
                children: [
                  Expanded(
                    flex: 5,
                    child: Text(
                      'Service Request',
                      style: TextStyle(
                        color: muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Expanded(
                    flex: 3,
                    child: Text(
                      'Site',
                      style: TextStyle(
                        color: muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 145,
                    child: Text(
                      'Status',
                      style: TextStyle(
                        color: muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  SizedBox(width: 22),
                ],
              ),
            ),
          for (final (index, row) in rows.indexed) ...[
            if (wide || index > 0) const Divider(height: 1, color: line),
            InkWell(
              onTap: () => open(row),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 15,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 39,
                      height: 39,
                      decoration: BoxDecoration(
                        color: const Color(0xffe8f2e8),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Icon(
                        categoryIcon(textOf(row, 'category')),
                        size: 20,
                        color: green,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 5,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            textOf(row, 'code'),
                            style: const TextStyle(
                              fontSize: 11,
                              color: muted,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            textOf(row, 'title'),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (!wide)
                            Text(
                              textOf(jobFor(row), 'site'),
                              style: const TextStyle(
                                color: muted,
                                fontSize: 11,
                              ),
                              maxLines: 1,
                            ),
                        ],
                      ),
                    ),
                    if (wide)
                      Expanded(
                        flex: 3,
                        child: Text(
                          textOf(jobFor(row), 'site'),
                          style: const TextStyle(color: muted),
                        ),
                      ),
                    SizedBox(
                      width: wide ? 145 : 96,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: StatusTag(row: row),
                      ),
                    ),
                    const Icon(Icons.chevron_right, color: muted, size: 20),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget jobList() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      PageHeading(
        'Projects',
        widget.user['role'] == 'manager'
            ? 'All projects and their service requests.'
            : 'Locations you can access.',
        action: canCreateProject
            ? FilledButton.icon(
                onPressed: () => create(job: true),
                icon: const Icon(Icons.add),
                label: const Text(newJobLabel),
              )
            : null,
      ),
      const SizedBox(height: 17),
      if (jobs.isEmpty)
        const Panel(
          child: Text('No projects have been assigned to this account.'),
        ),
      for (final job in jobs)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  textOf(job, 'site'),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
                Text(
                  [job['code'], job['location'], job['emirate']]
                      .whereType<String>()
                      .where((value) => value.isNotEmpty)
                      .join(' · '),
                  style: const TextStyle(color: muted),
                ),
                if (job['can_write'] == false)
                  const Text('View only', style: TextStyle(color: muted)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () =>
                          showQueue('All', jobId: job['id'] as String),
                      icon: const Icon(Icons.list_alt),
                      label: const Text('View Requests'),
                    ),
                    TextButton.icon(
                      onPressed: () => create(projectId: job['id'] as String),
                      icon: const Icon(Icons.add),
                      label: const Text(newServiceRequestLabel),
                    ),
                    if (!client &&
                        job['can_write'] != false &&
                        job['photos_linked'] == true)
                      TextButton.icon(
                        onPressed: () => uploadProjectPhoto(job),
                        icon: const Icon(Icons.add_a_photo_outlined),
                        label: const Text('Upload Photo'),
                      ),
                    if (canCreateProject &&
                        job['can_write'] != false &&
                        job['photos_linked'] != true)
                      TextButton.icon(
                        onPressed: busy ? null : () => linkPhotos(job),
                        icon: const Icon(Icons.link),
                        label: const Text('Link CompanyCam'),
                      ),
                    if (canCreateProject && job['can_write'] != false)
                      TextButton.icon(
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (_) => AccessForm(api: widget.api, job: job),
                        ),
                        icon: const Icon(Icons.person_add_alt_1_outlined),
                        label: const Text('Grant Access'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
    ],
  );

  Widget operationalInsights(List<Data> rows) {
    final oldest = <String, int>{};
    final groups = <(String, String), List<Data>>{};
    for (final row in rows) {
      if (!resolved(row)) {
        final key = staffKey(row);
        final age = row['days_open'] as int? ?? 0;
        if (age >= (oldest[key] ?? 0)) oldest[key] = age;
      }
      final site = textOf(jobFor(row), 'site').trim().toLowerCase();
      groups.putIfAbsent((site, textOf(row, 'category')), () => []).add(row);
    }
    final workload = oldest.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final repeats = groups.values.where((g) => g.length > 1).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    return Column(
      children: [
        ExpansionTile(
          title: const Text('Oldest active request by assignee'),
          subtitle: const Text(
            'Calendar days since receipt, including time on hold',
          ),
          children: [
            for (final entry in workload)
              ListTile(
                title: Text(assignees[entry.key] ?? 'Unassigned'),
                trailing: Text('${entry.value} days'),
              ),
          ],
        ),
        ExpansionTile(
          title: const Text('Repeat categories by site'),
          subtitle: const Text(
            'Requests in the same category at the same site',
          ),
          children: [
            for (final group in repeats)
              ExpansionTile(
                title: Text(
                  "${jobFor(group.first)['site']} · ${group.first['category']} (${group.length})",
                ),
                children: [
                  for (final row in group)
                    ListTile(
                      title: Text("${row['code']} · ${row['title']}"),
                      onTap: () => open(row),
                    ),
                ],
              ),
          ],
        ),
      ],
    );
  }

  Widget sitePicker() => DropdownButtonFormField<String>(
    key: ValueKey(('site', jobFilter)),
    initialValue: jobs.any((j) => j['id'] == jobFilter) ? jobFilter : '',
    decoration: const InputDecoration(labelText: 'Project'),
    isExpanded: true,
    items: [
      const DropdownMenuItem(value: '', child: Text('All Projects')),
      for (final job in jobs)
        DropdownMenuItem(
          value: job['id'] as String,
          child: Text("${job['site']} · ${job['code']}"),
        ),
    ],
    onChanged: (value) =>
        setState(() => jobFilter = value == '' ? null : value),
  );

  String get draftPrefix =>
      FieldDraft.prefix(widget.api.serverOrigin, widget.user['id'] as String);

  Widget phonePhotos() {
    final projects = writableJobs.where((job) => job['photos_linked'] == true);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Project uploads',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        if (projects.isEmpty)
          const Panel(
            child: Text('No writable projects linked to CompanyCam.'),
          ),
        for (final job in projects)
          Card(
            child: ListTile(
              leading: const Icon(Icons.add_a_photo_outlined, color: green),
              title: Text(textOf(job, 'site')),
              subtitle: Text(textOf(job, 'code')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => uploadProjectPhoto(job),
            ),
          ),
        const SizedBox(height: 16),
        const Text(
          'Service request photos',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        if (complaints.isEmpty)
          const Panel(child: Text('No service requests available.')),
        for (final row in complaints)
          Card(
            child: ListTile(
              leading: const Icon(Icons.photo_library_outlined, color: green),
              title: Text(textOf(row, 'title')),
              subtitle: Text(textOf(row, 'code')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => open(row, photosFirst: true),
            ),
          ),
      ],
    );
  }

  Widget alerts() {
    final attention = complaints
        .where(
          (row) =>
              ((canReport || row['assigned_to'] == widget.user['id']) &&
                  (row['due_today'] == true || row['due_tomorrow'] == true)) ||
              row['overdue'] == true ||
              (row['assigned_to'] == widget.user['id'] && !resolved(row)) ||
              ([
                    'supervisor',
                    'engineer',
                    'manager',
                  ].contains(widget.user['role']) &&
                  row['status'] == 'verification') ||
              (widget.user['role'] == 'engineer' &&
                  row['status'] == 'engineer_review'),
        )
        .toList();
    bool showType(String type) => alertFilter == 'All' || alertFilter == type;
    final alertsShown = attention.where(
      (row) =>
          alertFilter == 'All' ||
          (showType('Assignments') &&
              row['assigned_to'] == widget.user['id']) ||
          (showType('Approvals') &&
              ['verification', 'engineer_review'].contains(row['status'])) ||
          (showType('Due') &&
              [
                row['overdue'],
                row['due_today'],
                row['due_tomorrow'],
              ].contains(true)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (kIsWeb)
          const PageHeading(
            'Alerts',
            'Assignments, overdue work and pending reviews.',
          ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final type in [
                'All',
                'Assignments',
                'Updates',
                'Approvals',
                'Due',
                'Uploads',
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(type),
                    selected: alertFilter == type,
                    onSelected: (_) => setState(() => alertFilter = type),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (!kIsWeb && !['Due', 'Uploads'].contains(alertFilter))
          RequestNotifications(
            key: ObjectKey(snapshot),
            api: widget.api,
            rows: complaints,
            filter: alertFilter,
            open: open,
          ),
        if (showType('Uploads'))
          for (final alert in records(snapshot ?? {}, 'upload_alerts'))
            for (final row in complaints.where((r) => r['id'] == alert['id']))
              ListTile(
                title: Text("Repeated upload failures · ${row['code']}"),
                subtitle: Text("${alert['failures']} failures in 24 hours"),
                onTap: () => open(row),
              ),
        if (!client && alertFilter == 'All')
          FutureBuilder<List<String>>(
            future: FieldDraft.pending(draftPrefix),
            builder: (context, snapshot) {
              final keys = snapshot.data ?? [];
              return Column(
                children: [
                  for (final row in complaints)
                    for (final kind in ['photo', 'update'])
                      if (keys.contains("${row['id']}|$kind"))
                        ListTile(
                          title: Text(
                            "Pending ${kind == 'photo' ? 'photo' : 'progress'} draft · ${row['code']}",
                          ),
                          subtitle: const Text(
                            'Open the request to review and send.',
                          ),
                          onTap: () => open(row),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline),
                            tooltip: 'Discard draft',
                            onPressed: () async {
                              final discard = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  title: const Text(
                                    'Discard this device draft?',
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(ctx),
                                      child: const Text('Keep'),
                                    ),
                                    TextButton(
                                      onPressed: () => Navigator.pop(ctx, true),
                                      child: const Text('Discard'),
                                    ),
                                  ],
                                ),
                              );
                              if (discard == true) {
                                await FieldDraft(
                                  "$draftPrefix${row['id']}|$kind",
                                ).remove();
                                if (mounted) setState(() {});
                              }
                            },
                          ),
                        ),
                ],
              );
            },
          ),
        if (alertsShown.isEmpty &&
            (!showType('Uploads') ||
                records(snapshot ?? {}, 'upload_alerts').isEmpty))
          if (kIsWeb ||
              ['Due', 'Uploads'].contains(alertFilter) ||
              complaints.isEmpty)
            const Text('No requests need attention.'),
        for (final row in alertsShown)
          Card(
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: row['overdue'] == true
                    ? const Color(0xffffede4)
                    : const Color(0xffdef0e2),
                child: Icon(
                  row['overdue'] == true
                      ? Icons.schedule
                      : Icons.assignment_outlined,
                  color: row['overdue'] == true
                      ? const Color(0xff975012)
                      : green,
                ),
              ),
              trailing: const Icon(Icons.chevron_right),
              title: Text(
                "${row['title']}",
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                [
                  textOf(row, 'code'),
                  if (row['status'] == 'rework') 'Returned for rework',
                  if (row['assigned_to'] == widget.user['id'])
                    'Assigned to you',
                  if (row['overdue'] == true) 'Overdue',
                  if (row['due_today'] == true) 'Due today',
                  if (row['due_tomorrow'] == true) 'Due tomorrow',
                  if (row['status'] == 'verification') 'Awaiting verification',
                  if (row['status'] == 'engineer_review')
                    'Awaiting engineer review',
                ].join(' · '),
              ),
              onTap: () => open(row),
            ),
          ),
      ],
    );
  }

  bool trackedByMe(Data request) =>
      request['requested_by_me'] == true ||
      request['assigned_by_me'] == true ||
      request['received_by_me'] == true ||
      request['my_responsibility'] == true;

  Future<void> changeOwnPassword() async {
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ChangePasswordForm(api: widget.api),
    );
    if (changed != true || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Password changed. Sign in with your new password.'),
      ),
    );
    widget.onSignOut();
  }

  Widget profile() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (kIsWeb)
        const PageHeading('Profile', 'Your RMCS account')
      else
        GardenStrip(
          art: 'profile-garden',
          colors: const [Color(0xffe6f7d9), Color(0xffe1f4ea)],
          child: Row(
            children: [
              CircleAvatar(
                radius: 30,
                backgroundColor: const Color(0xff128236),
                foregroundColor: Colors.white,
                child: Text(
                  textOf(widget.user, 'name')
                      .trim()
                      .split(RegExp(r'\s+'))
                      .where((p) => p.isNotEmpty)
                      .take(2)
                      .map((p) => p.characters.first)
                      .join(),
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 24,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      textOf(widget.user, 'name'),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 21,
                      ),
                    ),
                    Text(roleLabels[widget.user['role']] ?? ''),
                    const SizedBox(height: 5),
                    Text(
                      client ? 'Client' : 'Staff',
                      style: const TextStyle(
                        color: fieldGreen,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      const SizedBox(height: 12),
      Panel(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.badge_outlined, color: fieldGreen),
              title: Text(kIsWeb ? textOf(widget.user, 'name') : 'My Profile'),
              subtitle: Text(textOf(widget.user, 'email')),
            ),
            if (!kIsWeb) ...[
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.place_outlined, color: fieldGreen),
                title: const Text('Work Zones'),
                subtitle: Text(
                  jobs
                      .map((j) => textOf(j, 'location'))
                      .where((s) => s.isNotEmpty)
                      .toSet()
                      .take(3)
                      .join(', '),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => setState(() => tab = 2),
              ),
              if (!client)
                ListTile(
                  leading: const Icon(
                    Icons.cloud_upload_outlined,
                    color: fieldGreen,
                  ),
                  title: const Text('Offline Drafts'),
                  subtitle: const Text('Review and send saved work'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => setState(() {
                    alertFilter = 'All';
                    tab = 3;
                  }),
                ),
              ListTile(
                leading: const Icon(Icons.help_outline, color: fieldGreen),
                title: const Text('Help & Support'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Help & Support'),
                    content: const Text(
                      'For project access or sign-in assistance, contact your RMCS manager. Include your service request number when reporting an issue.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Close'),
                      ),
                    ],
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.info_outline, color: fieldGreen),
                title: const Text('About RMCS'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showAboutDialog(
                  context: context,
                  applicationName: 'RMCS',
                  applicationVersion: '1.0.5',
                  applicationIcon: const RmcsMark(),
                ),
              ),
            ],
            if (canManageAccounts) ...[
              const Divider(height: 1),
              ListTile(
                leading: const Icon(
                  Icons.manage_accounts_outlined,
                  color: fieldGreen,
                ),
                title: const Text('User Accounts'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => UserAccounts(api: widget.api),
                  ),
                ),
              ),
            ],
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.lock_outline, color: fieldGreen),
              title: const Text('Change Password'),
              trailing: const Icon(Icons.chevron_right),
              onTap: changeOwnPassword,
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.logout, color: Color(0xffac4434)),
              title: const Text(signOutLabel),
              onTap: widget.onSignOut,
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      Panel(
        child: ExpansionTile(
          title: const Text('My Request Tracking'),
          children: [
            if (!complaints.any(trackedByMe))
              const ListTile(
                title: Text('No requests linked to your profile yet.'),
              ),
            for (final request in complaints.where(trackedByMe))
              ListTile(
                title: Text("${request['code']} · ${request['title']}"),
                subtitle: Text(responsibilityLabel(request)),
                onTap: () => open(request),
              ),
          ],
        ),
      ),
    ],
  );
}

class PageHeading extends StatelessWidget {
  const PageHeading(this.title, this.subtitle, {super.key, this.action});
  final String title;
  final String subtitle;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 27,
                letterSpacing: -.65,
              ),
            ),
            if (subtitle.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  subtitle,
                  style: const TextStyle(color: muted, fontSize: 14),
                ),
              ),
          ],
        ),
      ),
      if (action != null) ...[const SizedBox(width: 10), action!],
    ],
  );
}

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(15),
    this.onTap,
  });
  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    elevation: kIsWeb ? 0 : 1.2,
    shadowColor: const Color(0x38436a5a),
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(13),
      side: const BorderSide(color: line),
    ),
    child: InkWell(
      onTap: onTap,
      child: Padding(padding: padding, child: child),
    ),
  );
}

class RequestIdentity extends StatelessWidget {
  const RequestIdentity({
    super.key,
    required this.row,
    this.site = '',
    this.navigable = false,
    this.image,
  });
  final Data row;
  final String site;
  final bool navigable;
  final Widget? image;
  @override
  Widget build(BuildContext context) {
    final category = textOf(row, 'category');
    final priority = textOf(row, 'priority');
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(11),
          child: SizedBox(
            width: navigable ? 68 : 76,
            height: navigable ? 74 : 80,
            child:
                image ??
                DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xffe4f4d6), Color(0xffbfddd2)],
                    ),
                  ),
                  child: Icon(
                    categoryIcon(category),
                    color: fieldGreen,
                    size: 27,
                  ),
                ),
          ),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    textOf(row, 'code'),
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: ink,
                    ),
                  ),
                  if (priority.isNotEmpty) PriorityTag(priority),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                textOf(row, 'title'),
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  color: fieldInk,
                  fontSize: 16,
                ),
              ),
              if (site.isNotEmpty)
                Row(
                  children: [
                    const Icon(
                      Icons.place_outlined,
                      size: 14,
                      color: fieldGreen,
                    ),
                    const SizedBox(width: 3),
                    Expanded(
                      child: Text(
                        site,
                        style: const TextStyle(fontSize: 12, color: muted),
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                children: [
                  if (!navigable) StatusTag(row: row),
                  if (row['overdue'] == true)
                    const Text(
                      'Overdue',
                      style: TextStyle(
                        color: Color(0xffa33b26),
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        if (navigable) const Icon(Icons.chevron_right, color: muted, size: 18),
      ],
    );
  }
}

class StatusTag extends StatelessWidget {
  const StatusTag({super.key, required this.row});
  final Data row;
  @override
  Widget build(BuildContext context) {
    final status = textOf(row, 'status');
    final (background, foreground) = switch (status) {
      'closed' || 'solved' => (const Color(0xffe3f3e5), green),
      'in_progress' ||
      'assigned' => (const Color(0xffe4f1fa), const Color(0xff1b5e86)),
      'verification' ||
      'engineer_review' ||
      'on_hold' ||
      'pending' => (const Color(0xfffff1d7), const Color(0xff855315)),
      'rework' => (const Color(0xfffce8e4), const Color(0xff9f3931)),
      _ => (const Color(0xffedf1ee), muted),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text(
          statusLabels[status] ?? status,
          style: TextStyle(
            color: foreground,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

IconData categoryIcon(String category) => switch (category) {
  'Irrigation' => Icons.water_drop_outlined,
  'Trees' || 'Softscape' => Icons.eco_outlined,
  'Electrical' => Icons.lightbulb_outline,
  'Drainage' => Icons.water_outlined,
  'Hardscape' => Icons.grid_view_rounded,
  _ => Icons.handyman_outlined,
};
