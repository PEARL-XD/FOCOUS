import 'package:flutter_test/flutter_test.dart';
import 'package:focous/plan.dart';

void main() {
  test(
    'existing limits keep their daily budget and inherit the default mode',
    () {
      final legacy = Plan.decode(
        '{"mode":"hard","limits":[{"package":"a","name":"App","minutes":42}]}',
      );
      expect(legacy.usesHardMode, isTrue);
      expect(legacy.usesReminders, isFalse);
      expect(legacy.limits.single.minutesOn(DateTime(2026, 12, 13)), 42);
      expect(legacy.pauseDelaySeconds, 0);
    },
  );

  test('protection rules survive a save and use the local weekend budget', () {
    const plan = Plan(
      mode: FocusMode.hard,
      protect: true,
      pauseDelaySeconds: 15,
      limits: [
        Limit(
          package: 'a',
          name: 'A',
          minutes: 30,
          weekendMinutes: 45,
          mode: FocusMode.reminder,
        ),
        Limit(package: 'b', name: 'B', minutes: 15),
      ],
      sharedBudgets: [
        SharedBudget(
          id: 'g',
          name: 'Social',
          minutes: 20,
          weekendMinutes: 60,
          apps: {'a', 'b'},
        ),
      ],
    );
    final saved = Plan.decode(plan.encode());
    final friday = DateTime(2026, 12, 11);
    final saturday = DateTime(2026, 12, 12);
    expect(saved.usesReminders, isTrue);
    expect(saved.usesHardMode, isTrue);
    expect(saved.limits.first.minutesOn(friday), 30);
    expect(saved.limits.first.minutesOn(saturday), 45);
    expect(saved.sharedBudgets.single.minutesOn(friday), 20);
    expect(saved.sharedBudgets.single.minutesOn(saturday), 60);
    expect(saved.withAppLimits([saved.limits.last]).sharedBudgets.single.apps, {
      'b',
    });
    final request = saved.copyWith(
      pauseAtMillis: friday.millisecondsSinceEpoch + 15000,
    );
    expect(
      request.protectingAt(friday.add(const Duration(seconds: 14))),
      isTrue,
    );
    expect(
      request.protectingAt(friday.add(const Duration(seconds: 15))),
      isFalse,
    );
    expect(request.copyWith(pauseAtMillis: null).protectingAt(friday), isTrue);
  });

  test(
    'a Friday overnight focus block includes early Saturday and ends on time',
    () {
      const block = FocusBlock(
        id: 'sleep',
        name: 'Bedtime',
        days: {DateTime.friday},
        startMinute: 22 * 60,
        endMinute: 7 * 60,
        apps: {'a'},
      );
      final saved = Plan.decode(
        const Plan(focusBlocks: [block]).encode(),
      ).focusBlocks.single;
      expect(saved.isActive(DateTime(2026, 12, 11, 21, 59)), isFalse);
      expect(saved.isActive(DateTime(2026, 12, 11, 22)), isTrue);
      expect(saved.isActive(DateTime(2026, 12, 12, 6, 59)), isTrue);
      expect(saved.isActive(DateTime(2026, 12, 12, 7)), isFalse);
      expect(saved.isActive(DateTime(2026, 12, 13, 6)), isFalse);
    },
  );
}
