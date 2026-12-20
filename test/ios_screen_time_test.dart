import 'dart:async';

import 'package:focous/main.dart';
import 'package:focous/plan.dart';
import 'package:focous/views.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'saving a timed iPhone step offers the relevant reminder access',
    (tester) async {
      const channel = MethodChannel('com.focous/device');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final permissions = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'permission') {
          permissions.add(call.arguments as String);
        }
        if (call.method == 'status') {
          return {'notifications': true, 'systemAlarmsAuthorized': true};
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final tomorrow = calendarDay(DateTime.now(), 1);
      StepDraft? saved;

      for (final reminder in [StepReminder.reminder, StepReminder.hard]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    saved = await showDialog<StepDraft>(
                      context: context,
                      builder: (_) => StepDialog(
                        day: tomorrow,
                        step: Step(
                          id: 'scheduled-step',
                          title: 'Write three script ideas',
                          day: dayKey(tomorrow),
                          startMinute: 300,
                          reminder: reminder,
                        ),
                        smaller: false,
                        android: false,
                        device: FocousDevice(),
                        status: const DeviceStatus(),
                      ),
                    );
                  },
                  child: const Text('Edit timed step'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Edit timed step'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save step'));
        await tester.pumpAndSettle();
        expect(saved?.reminder, reminder);
      }

      expect(permissions, ['prepareStepReminder', 'prepareHardReminder']);
    },
  );

  testWidgets('iPhone onboarding can start protection before saving the plan', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(440, 940));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const channel = MethodChannel('com.focous/device');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var configured = false;
    var openedUsage = false;
    Plan? saved;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'status':
          return {
            'screenTime': {
              'available': true,
              'authorized': configured,
              'running': configured,
              'limitCount': configured ? 1 : 0,
            },
          };
        case 'screenTime':
          configured = true;
          return true;
        case 'recentScreenTimeUsage':
          openedUsage = true;
          return null;
        case 'save':
          saved = Plan.decode(call.arguments as String);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<void> tapText(String text) async {
      final button = find.text(text);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      MaterialApp(theme: buildTheme(), home: const FocousHome(android: false)),
    );
    await tester.pumpAndSettle();
    await tapText('My screen time crowds out things I care about.');
    await tapText('Continue');
    await tapText('I plan the work, then put off the first move.');
    await tapText('Continue');
    await tapText('Choose a direction');
    await tapText('Work and build something');
    await tapText('Continue');
    expect(find.text('What pulls you away?'), findsOneWidget);
    await tapText('Set up Screen Time');
    expect(find.text('Protection is on.'), findsOneWidget);
    expect(saved, isNull);
    await tapText('Continue');
    expect(find.text('Where your time went'), findsOneWidget);
    expect(openedUsage, isFalse);
    await tapText('View recent usage');
    expect(openedUsage, isTrue);
    expect(saved, isNull);
    await tapText('Continue');
    expect(find.text('Choose your first move.'), findsOneWidget);
  });

  testWidgets('iPhone Focus opens Screen Time and refreshes when it closes', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const channel = MethodChannel('com.focous/device');
    final screenTimeClosed = Completer<void>();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var opened = false;
    var running = false;
    var openedAdvanced = 0;
    var protectionChanges = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'load':
          return const Plan(
            onboardingComplete: true,
            tutorial: TutorialProgress(TutorialStage.appLimit),
          ).encode();
        case 'status':
          return <String, Object>{
            'screenTime': <String, Object>{
              'available': true,
              'authorized': screenTimeClosed.isCompleted,
              'running': running,
              'limitCount': screenTimeClosed.isCompleted ? 2 : 0,
              'shieldedCount': running ? 2 : 0,
              'openingPauseCount': running ? 1 : 0,
            },
          };
        case 'screenTime':
          if (call.arguments == 'advanced') {
            openedAdvanced++;
            return false;
          }
          opened = true;
          await screenTimeClosed.future;
          running = true;
          return true;
        case 'toggleScreenTimeProtection':
          protectionChanges++;
          running = !running;
          return null;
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
    expect(find.text('Protection is on'), findsNothing);

    screenTimeClosed.complete();
    await tester.pumpAndSettle();
    expect(find.text('Protection is on'), findsOneWidget);
    expect(
      find.text('2 app limits · 1 blocked now · 1 opening pause ready'),
      findsOneWidget,
    );
    expect(find.text('Manage app limits'), findsOneWidget);
    expect(find.text('Tutorial complete'), findsOneWidget);

    await tester.tap(find.text('Pause protection'));
    await tester.pumpAndSettle();
    expect(find.text('Protection is off'), findsOneWidget);
    await tester.tap(find.text('Start protection'));
    await tester.pumpAndSettle();
    expect(find.text('Protection is on'), findsOneWidget);
    expect(protectionChanges, 2);

    final advanced = find.text('Advanced protection').hitTestable();
    expect(advanced, findsOneWidget);
    await tester.tap(advanced);
    await tester.pumpAndSettle();
    expect(openedAdvanced, 1);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Settings'));
    await tester.pumpAndSettle();
    expect(advanced, findsOneWidget);
    await tester.tap(advanced);
    await tester.pumpAndSettle();
    expect(openedAdvanced, 2);

    await tester.tap(find.widgetWithText(NavigationDestination, 'Today'));
    await tester.pumpAndSettle();
    final summary = find.text('Protection is active');
    await tester.scrollUntilVisible(summary, 180);
    expect(find.text('2 apps monitored'), findsOneWidget);
  });

  testWidgets(
    'iPhone limit notification resumes an unfinished step for five minutes',
    (tester) async {
      const channel = MethodChannel('com.focous/device');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final now = DateTime.now();
      var pendingAction = 'focusStep:unfinished';
      final haptics = <Object?>[];
      Plan? saved;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add(call.arguments);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'load':
            return Plan(
              onboardingComplete: true,
              steps: [
                Step(
                  id: 'unfinished',
                  title: 'Write the opening line',
                  day: dayKey(now),
                  durationMinutes: 30,
                  started: true,
                ),
              ],
            ).encode();
          case 'status':
            return {
              'screenTime': {'available': true, 'authorized': true},
            };
          case 'takeAction':
            final action = pendingAction;
            pendingAction = '';
            return action.isEmpty ? null : action;
          case 'save':
            saved = Plan.decode(call.arguments as String);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: const FocousHome(android: false),
        ),
      );
      await tester.pumpAndSettle();

      expect(saved?.session?.stepId, 'unfinished');
      final seconds = saved?.session?.remaining(DateTime.now()).inSeconds;
      expect(seconds, inInclusiveRange(295, 300));
      expect(saved?.steps.single.durationMinutes, 30);
      expect(haptics, ['HapticFeedbackType.heavyImpact']);
    },
  );
}
