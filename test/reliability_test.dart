import 'package:flutter/material.dart' hide Step;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focous/main.dart';
import 'package:focous/plan.dart';

class _Device {
  _Device(Plan plan, {this.actions = const [], this.status = const {}})
    : saved = plan.encode();
  String saved;
  List<String> actions;
  Map<String, Object> status;
  int loads = 0;
  bool failStatus = false;
  static const channel = MethodChannel('com.focous/device');

  Future<void> launch(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 880));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'load':
          loads++;
          return saved;
        case 'save':
          saved = call.arguments as String;
        case 'takeAction':
          return actions.isEmpty ? null : actions.removeAt(0);
        case 'status':
          if (failStatus) throw PlatformException(code: 'device');
          return status;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const FocousApp());
    await tester.pumpAndSettle();
  }
}

void main() {
  const a = Step(id: 'one', title: 'Sketch the scene', day: '2026-12-13');
  const b = Step(id: 'two', title: 'Record voiceover', day: '2026-12-13');
  const c = Step(
    id: 'three',
    title: 'Read notes',
    day: '2026-12-13',
    startMinute: 1300,
  );
  const archived = GoalPlan(
    id: 'old',
    title: 'Retired',
    archived: true,
    steps: [Step(id: 'hidden', title: 'Archived task', day: '2026-12-13')],
  );
  const second = GoalPlan(
    id: 'second',
    title: 'Make a video',
    reason: 'Tell a story',
    steps: [b, c],
  );
  const plan = Plan(
    onboardingComplete: true,
    goal: 'Draw',
    steps: [a],
    savedGoals: [second, archived],
  );
  final sunday = DateTime(2026, 12, 13, 14);
  final monday = DateTime(2026, 12, 14);
  test(
    'weekly carry includes active goals and keeps later, archived and running work intact',
    () {
      expect(plan.stepsForWeek(sunday, allGoals: true).map((s) => s.id), [
        'one',
        'two',
        'three',
      ]);
      final current = plan.copyWith(
        session: StepSession(
          a.id,
          sunday.add(const Duration(minutes: 30)).millisecondsSinceEpoch,
        ),
      );
      final result = Plan.decode(
        current
            .carryMissedSteps(sunday, toTomorrow: true, allGoals: true)
            .encode(),
      );
      expect(result.session?.stepId, a.id);
      expect(result.steps.single.day, a.day);
      expect(result.savedGoals.first.steps.first.day, dayKey(monday));
      expect(result.savedGoals.first.steps.last.day, c.day);
      expect(result.savedGoals.last.steps.single.day, a.day);
    },
  );
  test(
    'multiple moves count in the weeks of the actions, even after another edit',
    () {
      final moved = b
          .reschedule(dayKey(monday), sunday)
          .reschedule('2026-12-28', monday)
          .reschedule('2026-12-28', monday);
      final saved = Step.fromJson(moved.toJson());
      expect(saved.timesMoved, 2);
      expect(saved.reschedulesBetween(mondayOf(sunday), monday), 1);
      expect(saved.reschedulesBetween(monday, calendarDay(monday, 7)), 1);
      expect(
        saved.reschedulesBetween(DateTime(2026, 12, 28), DateTime(2027, 1, 4)),
        0,
      );
      final older = Step.fromJson({...b.toJson(), 'timesMoved': 3});
      expect(older.timesMoved, 3);
      expect(older.reschedulesBetween(mondayOf(sunday), monday), 0);
    },
  );
  test(
    'a timer spanning midnight is split exactly once at the weekly boundary',
    () {
      final record = FocusRecord(
        goalId: 'first',
        title: 'Read',
        ranFullTime: true,
        started: monday
            .subtract(const Duration(minutes: 7))
            .millisecondsSinceEpoch,
        finished: monday.add(const Duration(minutes: 3)).millisecondsSinceEpoch,
      );
      expect(record.millisecondsBetween(mondayOf(sunday), monday), 420000);
      expect(
        record.millisecondsBetween(monday, calendarDay(monday, 7)),
        180000,
      );
      expect(
        record.millisecondsBetween(
          calendarDay(monday, 7),
          calendarDay(monday, 14),
        ),
        0,
      );
    },
  );
  test(
    'the next action prefers current work then other active goals, never archived goals',
    () {
      expect(plan.focusStep(sunday)?.id, a.id);
      final done = plan.copyWith(steps: [a.copyWith(done: true)]);
      expect(done.focusStep(sunday)?.id, b.id);
      final later = done.copyWith(
        savedGoals: [
          const GoalPlan(id: 'second', title: 'Later', steps: [c]),
          archived,
        ],
      );
      expect(later.focusStep(sunday), isNull);
      expect(later.nextStep(sunday)?.id, c.id);
      expect(later.copyWith(savedGoals: [archived]).nextStep(sunday), isNull);
    },
  );
  test(
    'extra browser support is opt in and setup guidance survives a restart',
    () {
      expect(Plan.decode('{}').extraBrowsers, isFalse);
      final restored = Plan.decode(
        plan
            .copyWith(
              extraBrowsers: true,
              motivationPrompt: 'Start with one line.',
            )
            .encode(),
      );
      expect(restored.extraBrowsers, isTrue);
      expect(restored.motivationPrompt, 'Start with one line.');
    },
  );
  testWidgets(
    'a second tap waits during the full hard quote, then opens the correct goal prompt',
    (tester) async {
      final device = _Device(
        plan,
        actions: ['hardQuote:one', 'promptStep:two'],
      );
      await device.launch(tester);
      expect(find.text('Start today.'), findsOneWidget);
      expect(device.actions, ['promptStep:two']);
      expect(find.text('Close'), findsNothing);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Tell a story'), findsOneWidget);
      expect(device.actions, isEmpty);
      await tester.tap(find.text('Start step'));
      await tester.pumpAndSettle();
      final saved = Plan.decode(device.saved);
      expect(saved.goalId, 'second');
      expect(saved.session?.stepId, b.id);
      expect(
        saved.savedGoals
            .firstWhere((g) => g.id == 'first')
            .steps
            .single
            .started,
        isFalse,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'weekly check-in can start another active goal and ignores archived tasks',
    (tester) async {
      final due = b.copyWith(day: dayKey(DateTime.now()));
      final device = _Device(
        plan.copyWith(
          steps: [],
          savedGoals: [
            GoalPlan(id: 'second', title: second.title, steps: [due]),
            archived,
          ],
        ),
        actions: ['week'],
      );
      await device.launch(tester);
      expect(find.text('Across all active goals'), findsOneWidget);
      expect(find.text('Archived task'), findsNothing);
      await tester.tap(find.text('Start 5 minutes').last);
      await tester.pumpAndSettle();
      final saved = Plan.decode(device.saved);
      expect(saved.goalId, 'second');
      expect(saved.session?.stepId, b.id);
      expect(saved.session!.endMillis - saved.session!.startMillis!, 300000);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'marking another goal done from a widget leaves the running timer alone',
    (tester) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final active = plan.copyWith(
        steps: [a.copyWith(started: true, startedAtMillis: now)],
        session: StepSession(a.id, now + 600000, startMillis: now),
      );
      final device = _Device(
        active,
        actions: ['widgetDone:two', 'widgetDone:two'],
      );
      await device.launch(tester);
      final saved = Plan.decode(device.saved);
      expect(saved.session?.endMillis, now + 600000);
      expect(saved.goalId, 'first');
      expect(saved.savedGoals.first.steps.first.done, isTrue);
      expect(saved.focusHistory, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('a status error does not discard an independent reminder tap', (
    tester,
  ) async {
    final device = _Device(plan, actions: ['quickStep:one'])..failStatus = true;
    await device.launch(tester);
    expect(device.actions, isEmpty);
    expect(Plan.decode(device.saved).session?.stepId, a.id);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final marker in [
    'deviceSyncPending',
    'reminderSyncPending',
    'protectionSyncPending',
  ]) {
    testWidgets('retry clears $marker and retains the stored plan', (
      tester,
    ) async {
      final device = _Device(plan, status: {marker: true});
      await device.launch(tester);
      expect(find.text('Retry sync'), findsOneWidget);
      final before = device.loads;
      device.status = {};
      await tester.tap(find.text('Retry sync'));
      await tester.pumpAndSettle();
      expect(device.loads, greaterThan(before));
      expect(find.text('Retry sync'), findsNothing);
      expect(Plan.decode(device.saved).steps.single.id, a.id);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
