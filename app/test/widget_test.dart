import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rmcs/main.dart';
import 'package:rmcs/field_ui.dart';

void main() {
  testWidgets(
    'Greeting changes at noon, at 6 pm, and after resuming on a new day',
    (tester) async {
      var time = DateTime(2026, 11, 28, 11, 59, 59);
      await tester.pumpWidget(
        MaterialApp(home: FieldGreeting(now: () => time)),
      );
      expect(find.text('Good morning'), findsOneWidget);
      time = DateTime(2026, 11, 28, 12);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Good afternoon'), findsOneWidget);
      time = DateTime(2026, 11, 28, 18);
      await tester.pump(const Duration(hours: 6));
      expect(find.text('Good evening'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      time = DateTime(2026, 11, 29, 8);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text('Good morning'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('Sign-in validates empty credentials on a mobile viewport', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const RmcsApp());
    await tester.ensureVisible(find.text('Log In'));
    await tester.tap(find.text('Log In'));
    await tester.pump();
    expect(find.text('Enter your email.'), findsOneWidget);
    expect(find.text('Enter your password.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
