import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmcs/api.dart';
import 'package:rmcs/complaint.dart';

class _ReviewApi extends Api {
  @override
  String get serverOrigin => 'https://example.test';
  @override
  Future<Data> get(String path) async => {
    'history': [
      {
        'action': 'submit',
        'actor': 'Field technician',
        'remarks': 'Valve replaced.',
        'created_at': '2026-11-28T06:00:00Z',
      },
      {
        'action': 'verify',
        'actor': 'Field supervisor',
        'remarks': 'Flow checked.',
        'created_at': '2026-11-28T07:00:00Z',
      },
    ],
  };
}

void main() {
  for (final (role, status, action, heading, note) in [
    (
      'supervisor',
      'verification',
      'Verify Work',
      'Work summary',
      'Valve replaced.',
    ),
    (
      'engineer',
      'engineer_review',
      'Close Request',
      'Closure summary',
      'Flow checked.',
    ),
  ]) {
    testWidgets('Phone $role sees the evidence before confirming $action', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 740);
      addTearDown(tester.view.reset);
      final api = _ReviewApi();
      addTearDown(api.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ComplaintPage(
            api: api,
            user: {'id': 'staff', 'role': role},
            complaint: {
              'id': 'request',
              'code': 'RM-1',
              'title': 'Irrigation leak',
              'status': status,
              'progress': 100,
              'priority': 'High',
            },
            job: const {'site': 'Garden', 'location': 'North lawn'},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, action));
      await tester.pumpAndSettle();
      expect(find.text(heading), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ActionForm),
          matching: find.textContaining(note),
        ),
        findsOneWidget,
      );
      expect(find.text('Completion photos'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ActionForm),
          matching: find.text('Irrigation leak'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
