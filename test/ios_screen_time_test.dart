import 'dart:async';

import 'package:focous/main.dart';
import 'package:focous/plan.dart';
import 'package:focous/views.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('iPhone Focus opens Screen Time and refreshes when it closes', (
    tester,
  ) async {
    const channel = MethodChannel('com.focous/device');
    final screenTimeClosed = Completer<void>();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var opened = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'load':
          return const Plan(onboardingComplete: true).encode();
        case 'status':
          return <String, Object>{
            'screenTime': <String, Object>{
              'available': true,
              'authorized': screenTimeClosed.isCompleted,
              'running': screenTimeClosed.isCompleted,
              'limitCount': screenTimeClosed.isCompleted ? 2 : 0,
              'shieldedCount': screenTimeClosed.isCompleted ? 1 : 0,
            },
          };
        case 'screenTime':
          opened = true;
          await screenTimeClosed.future;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(
      MaterialApp(theme: buildTheme(), home: const FocousHome(android: false)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NavigationDestination, 'Focus'));
    await tester.pumpAndSettle();

    final setup = find.text('Set up Screen Time');
    expect(setup, findsOneWidget);
    await tester.tap(setup);
    await tester.pump();
    expect(opened, isTrue);
    expect(find.text('Hard Mode is active'), findsNothing);

    screenTimeClosed.complete();
    await tester.pumpAndSettle();
    expect(find.text('Hard Mode is active'), findsOneWidget);
    expect(find.text('2 app limits · 1 shielded'), findsOneWidget);
    expect(find.text('Manage app limits'), findsOneWidget);

    await tester.tap(find.widgetWithText(NavigationDestination, 'Today'));
    await tester.pumpAndSettle();
    final summary = find.text('Protection is active');
    await tester.scrollUntilVisible(summary, 180);
    expect(find.text('2 apps monitored'), findsOneWidget);
  });
}
