import 'package:flutter/material.dart';
import 'api.dart';
import 'complaint.dart' show activityLabels;
import 'field_ui.dart';

class RequestNotifications extends StatefulWidget {
  const RequestNotifications({
    super.key,
    required this.api,
    required this.rows,
    required this.filter,
    required this.open,
  });
  final Api api;
  final List<Data> rows;
  final String filter;
  final ValueChanged<Data> open;
  @override
  State<RequestNotifications> createState() => _RequestNotificationsState();
}

class _RequestNotificationsState extends State<RequestNotifications> {
  final events = <({Data row, Data event, DateTime time})>[];
  int offset = 0;
  bool busy = false;
  bool failed = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (busy) return;
    setState(() {
      busy = true;
      failed = false;
    });
    final batch = widget.rows.skip(offset).take(6).toList();
    try {
      final results = await Future.wait(
        batch.map(
          (row) async => records(
            await widget.api.get('complaints/${row['id']}'),
            'history',
          ),
        ),
      );
      if (!mounted) return;
      setState(() {
        for (final (i, history) in results.indexed) {
          for (final event in history) {
            final time = DateTime.tryParse(
              textOf(event, 'created_at'),
            )?.toLocal();
            if (time != null) {
              events.add((row: batch[i], event: event, time: time));
            }
          }
        }
        events.sort((a, b) => b.time.compareTo(a.time));
        offset += batch.length;
      });
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final local = MaterialLocalizations.of(context);
    final today = DateUtils.dateOnly(DateTime.now());
    DateTime? previous;
    final tiles = <Widget>[];
    for (final item in events) {
      final action = textOf(item.event, 'action');
      final type = switch (action) {
        'assign' => 'Assignments',
        'verify' || 'close' || 'rework' => 'Approvals',
        _ => 'Updates',
      };
      if (widget.filter != 'All' && type != widget.filter) continue;
      final day = DateUtils.dateOnly(item.time);
      if (previous != day) {
        previous = day;
        tiles.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 12, 0, 6),
            child: Text(
              day == today
                  ? 'Today'
                  : day == DateTime(today.year, today.month, today.day - 1)
                  ? 'Yesterday'
                  : local.formatMediumDate(day),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
          ),
        );
      }
      tiles.add(
        Card(
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: const Color(0xffe1f4e5),
              child: Icon(
                type == 'Approvals'
                    ? Icons.task_alt
                    : type == 'Assignments'
                    ? Icons.assignment_outlined
                    : Icons.update,
                color: fieldGreen,
              ),
            ),
            title: Text(
              activityLabels[action] ?? action,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: Text(
              "${item.row['code']} · ${item.row['title']}\n${textOf(item.event, 'actor')} · ${local.formatTimeOfDay(TimeOfDay.fromDateTime(item.time))}",
            ),
            onTap: () => widget.open(item.row),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...tiles,
        if (busy) const LinearProgressIndicator(minHeight: 2),
        if (failed || (!busy && offset < widget.rows.length))
          TextButton(
            onPressed: load,
            child: Text(
              failed
                  ? 'Retry notifications'
                  : 'Load activity from more requests',
            ),
          ),
      ],
    );
  }
}
