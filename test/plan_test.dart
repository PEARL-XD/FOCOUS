import 'package:flutter_test/flutter_test.dart';
import 'package:focous/plan.dart';

void main() {
  test(
    'a smaller missed step takes priority while it is due and unfinished',
    () {
      final now = DateTime(2026, 12, 9, 9);
      const started = Step(
        id: 'older',
        title: 'Record a draft',
        day: '2026-12-08',
        started: true,
      );
      const smaller = Step(
        id: 'script',
        title: 'Write three opening lines',
        day: '2026-12-09',
        startMinute: 8 * 60,
      );
      const plan = Plan(steps: [started, smaller], recoveryStepId: 'script');

      expect(Plan.decode(plan.encode()).focusStep(now)?.id, 'script');
      expect(plan.focusStep(DateTime(2026, 12, 9, 7))?.id, 'older');
      expect(
        plan
            .copyWith(steps: [started, smaller.copyWith(done: true)])
            .focusStep(now)
            ?.id,
        'older',
      );
    },
  );

  test('weekly plan includes Monday to Sunday across a year boundary', () {
    const plan = Plan(
      steps: [
        Step(id: '1', title: 'Write the hook', day: '2026-12-28'),
        Step(id: '2', title: 'Record a draft', day: '2027-01-01'),
        Step(id: '3', title: 'Review the draft', day: '2027-01-04'),
      ],
    );
    expect(plan.stepsForWeek(DateTime(2027, 1, 1)).map((step) => step.id), [
      '1',
      '2',
    ]);
  });

  test(
    'the next step keeps an overdue action and skips finished and future work',
    () {
      const plan = Plan(
        steps: [
          Step(id: 'later', title: 'Publish', day: '2026-12-10'),
          Step(id: 'done', title: 'Outline', day: '2026-12-02', done: true),
          Step(id: 'today', title: 'Film', day: '2026-12-04'),
          Step(id: 'overdue', title: 'Write three lines', day: '2026-12-03'),
        ],
      );
      expect(plan.nextStep(DateTime(2026, 12, 4))?.id, 'overdue');
    },
  );

  test(
    'device storage round trips Hard Mode, limits and scheduled settings',
    () {
      const plan = Plan(
        goal: 'Publish a first video',
        protect: true,
        mode: FocusMode.hard,
        limits: [Limit(package: 'example.video', name: 'Video', minutes: 30)],
        checkIn: true,
        checkInDay: DateTime.friday,
        checkInHour: 20,
        checkInMinute: 15,
        wallpaperFrequency: 2,
        wallpaperTheme: WallpaperTheme.ice,
      );

      final disk = Plan.decode(plan.encode());
      expect(disk.goal, plan.goal);
      expect(disk.protect, isTrue);
      expect(disk.mode, FocusMode.hard);
      expect(disk.limits.single.minutes, 30);
      expect(disk.checkInDay, DateTime.friday);
      expect(disk.checkInHour, 20);
      expect(disk.checkInMinute, 15);
      expect(disk.wallpaperFrequency, 2);
      expect(disk.wallpaperTheme, WallpaperTheme.ice);
    },
  );
}
