import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmcs/api.dart';
import 'package:rmcs/workspace.dart';

class _FieldApi extends Api {
  _FieldApi({
    this.requests = const [
      {
        'id': 'one',
        'job_id': 'site',
        'code': 'RM-1',
        'title': 'Leaking valve',
        'status': 'open',
        'overdue': true,
      },
    ],
  });

  final List<Data> requests;

  @override
  String get serverOrigin => 'https://example.test';
  @override
  Future<Data> get(String path) async => {
    'jobs': [
      {'id': 'site', 'site': 'Garden', 'code': 'G01', 'photos_linked': true},
    ],
    'complaints': requests,
  };
}

void main() {
  testWidgets('Phone search stays on Requests when switching between tabs', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = _FieldApi();
    addTearDown(api.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Workspace(
          api: api,
          user: const {
            'name': 'Field Engineer',
            'id': 'engineer',
            'role': 'engineer',
          },
          onSignOut: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Operations dashboard'), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
    for (final page in ['Alerts', 'Profile', 'Photos', 'Home']) {
      await tester.tap(find.text('Requests').last);
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsOneWidget);
      await tester.enterText(find.byType(EditableText), 'valve');
      tester.testTextInput.hide();
      await tester.pump();
      expect(find.text('Leaking valve'), findsOneWidget);
      await tester.tap(find.byTooltip('Project and assignee filters'));
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsOneWidget);
      await tester.tap(find.text(page).last);
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsNothing);
      expect(tester.takeException(), isNull);
    }
    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Projects').last);
    await tester.pumpAndSettle();
    expect(find.text('Garden'), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Dashboard cards open the request queues they count', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = _FieldApi(
      requests: [
        {
          'id': 'repair',
          'job_id': 'site',
          'code': 'RM-2',
          'title': 'Repair in progress',
          'status': 'in_progress',
          'priority': 'High',
          'assigned_to': 'worker',
        },
        {
          'id': 'open',
          'job_id': 'site',
          'code': 'RM-3',
          'title': 'Unassigned urgent work',
          'status': 'open',
          'priority': 'Critical',
        },
        {
          'id': 'closed',
          'job_id': 'site',
          'code': 'RM-4',
          'title': 'Closed repair',
          'status': 'closed',
          'priority': 'High',
          'assigned_to': 'worker',
          'closed_at': DateTime.now().toUtc().toIso8601String(),
        },
      ],
    );
    addTearDown(api.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Workspace(
          api: api,
          user: const {'name': 'Manager', 'id': 'manager', 'role': 'manager'},
          onSignOut: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final (cardLabel, filterLabel, requestIds) in [
      ('Assigned Requests', 'Assigned (1)', ['Repair in progress']),
      ('In Progress', 'In Progress (1)', ['Repair in progress']),
      ('Completed (This Month)', 'Closed this month (1)', ['Closed repair']),
      (
        'High Priority',
        'High priority (2)',
        ['Repair in progress', 'Unassigned urgent work'],
      ),
    ]) {
      final card = find.text(cardLabel);
      await tester.ensureVisible(card);
      final panel = find.ancestor(of: card, matching: find.byType(Panel));
      expect(
        find.descendant(of: panel, matching: find.text('${requestIds.length}')),
        findsOneWidget,
      );
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, filterLabel))
            .selected,
        isTrue,
      );
      for (final title in [
        'Repair in progress',
        'Unassigned urgent work',
        'Closed repair',
      ]) {
        expect(
          find.text(title),
          findsNWidgets(requestIds.contains(title) ? 1 : 0),
          reason: 'Opened the $cardLabel queue',
        );
      }
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
    }
    await tester.pumpWidget(const SizedBox());
  });
}
