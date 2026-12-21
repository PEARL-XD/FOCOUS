import 'package:focous/main.dart';
import 'package:focous/plan.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'saved plans keep scheduled time and duration, and old steps stay usable',
    () {
      final legacy = Step.fromJson(<String, dynamic>{
        'id': 'old',
        'title': 'A previous step',
        'day': '2026-12-04',
      });
      expect(legacy.durationMinutes, 30);
      expect(legacy.startMinute, isNull);
      expect(legacy.reminder, StepReminder.off);

      const run = Step(
        id: 'run',
        title: 'Morning run',
        day: '2026-12-05',
        startMinute: 5 * 60,
        durationMinutes: 30,
        reminder: StepReminder.hard,
      );
      final plan = Plan.decode(const Plan(steps: [run]).encode());
      final step = plan.steps.single;
      expect(step.startMinute, 300);
      expect(step.durationMinutes, 30);
      expect(step.reminder, StepReminder.hard);
      expect(
        plan.nextStep(DateTime(2026, 12, 5, 4, 59), dueOnly: true),
        isNull,
      );
      expect(plan.nextStep(DateTime(2026, 12, 5, 5), dueOnly: true)?.id, 'run');
    },
  );

  testWidgets('iOS shield review waits for a due step and an explicit start', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final later = DateTime.now().add(const Duration(hours: 1));
    final plan = Plan(
      onboardingComplete: true,
      steps: [
        Step(
          id: 'gym',
          title: 'Go to the gym',
          day: dayKey(later),
          startMinute: later.hour * 60 + later.minute,
          durationMinutes: 90,
        ),
        Step(id: 'tidy', title: 'Tidy wardrobe', day: dayKey(DateTime.now())),
      ],
    );
    var saved = plan.encode();
    String? pendingAction = 'reviewShieldStep:gym';
    const channel = MethodChannel('com.focous/device');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'load':
          return saved;
        case 'save':
          saved = call.arguments as String;
        case 'takeAction':
          final action = pendingAction;
          pendingAction = null;
          return action;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(const FocousApp());
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(Plan.decode(saved).session, isNull);
    await tester.pumpWidget(const SizedBox.shrink());

    pendingAction = 'reviewShieldStep:tidy';
    await tester.pumpWidget(const FocousApp());
    await tester.pumpAndSettle();
    expect(Plan.decode(saved).session, isNull);
    final start = find.widgetWithText(FilledButton, 'Start 5 minutes');
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(Plan.decode(saved).session?.stepId, 'tidy');
  });

  testWidgets(
    'five-minute recovery keeps a running timer and restarts a stopped one',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final original = Plan(
        onboardingComplete: true,
        steps: [
          Step(id: 'run', title: 'Morning run', day: dayKey(DateTime.now())),
        ],
      );
      var saved = original.encode();
      String? pendingAction;
      const channel = MethodChannel('com.focous/device');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'load':
            return saved;
          case 'save':
            saved = call.arguments as String;
          case 'status':
            return <String, Object>{};
          case 'takeAction':
            final action = pendingAction;
            pendingAction = null;
            return action;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      pendingAction = 'promptStep:run';
      await tester.pumpWidget(const FocousApp());
      await tester.pumpAndSettle();
      expect(
        find.text(
          'You can start again from right here. One small action is enough to get moving.',
        ),
        findsOneWidget,
      );
      final start = find.text('Start step');
      await tester.ensureVisible(start);
      await tester.tap(start);
      await tester.pumpAndSettle();
      final planned = Plan.decode(saved);
      expect(planned.steps.single.started, isTrue);
      expect(
        planned.session?.remaining(DateTime.now()).inMinutes,
        inInclusiveRange(29, 30),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      final older = Step(
        id: 'other',
        title: 'An older task',
        day: '2025-01-01',
      );
      saved = planned.copyWith(steps: [older, ...planned.steps]).encode();
      pendingAction = 'focusStep:run';
      await tester.pumpWidget(const FocousApp());
      await tester.pumpAndSettle();
      final running = Plan.decode(saved);
      expect(running.session?.startMillis, planned.session?.startMillis);
      expect(running.session?.endMillis, planned.session?.endMillis);
      expect(running.focusHistory, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());

      saved = running.copyWith(session: null).encode();
      pendingAction = 'focusStep:run';
      await tester.pumpWidget(const FocousApp());
      await tester.pumpAndSettle();
      final quick = Plan.decode(saved);
      expect(quick.session?.stepId, 'run');
      expect(quick.steps.first.started, isFalse);
      expect(quick.steps.last.durationMinutes, 30);
      expect(quick.steps.last.startedAtMillis, isNotNull);
      expect(
        quick.session?.remaining(DateTime.now()).inMinutes,
        inInclusiveRange(4, 5),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
