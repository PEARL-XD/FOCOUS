part of 'views.dart';

class ProgressSheet extends StatelessWidget {
  const ProgressSheet({
    super.key,
    required this.plan,
    this.usage,
    this.showScreenTimeUsage = false,
  });

  final Plan plan;
  final Future<RecentUsage>? usage;
  final bool showScreenTimeUsage;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final allSteps = [
      ...plan.steps,
      for (final goal in plan.savedGoals) ...goal.steps,
    ];
    final history = [...plan.focusHistory]
      ..sort((a, b) => b.started.compareTo(a.started));
    final format = MaterialLocalizations.of(context);
    final monday = mondayOf(now);
    final undatedMoves = allSteps.fold<int>(
      0,
      (sum, step) => sum + math.max(0, step.timesMoved - step.moveDays.length),
    );
    final habits = HabitStreak.forSteps(plan.activeSteps, now);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          children: [
            const SectionTitle('Progress across goals'),
            for (var week = 0; week < 4; week++)
              _week(context, calendarDay(monday, -7 * week), allSteps, history),
            if (undatedMoves > 0)
              Text(
                'Earlier reschedules without dates ($undatedMoves) are excluded from weekly totals.',
              ),
            if (habits.isNotEmpty) ...[
              const SizedBox(height: 16),
              const SectionTitle('Habit streaks'),
              for (final habit in habits)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.local_fire_department_outlined),
                  title: Text(habit.title),
                  subtitle: Text(
                    '${habit.current} in a row · Best ${habit.best}',
                  ),
                ),
            ],
            if (usage != null)
              FutureBuilder<RecentUsage>(
                future: usage,
                builder: (context, snapshot) {
                  final recent = snapshot.data;
                  final summary = switch (recent) {
                    null when snapshot.hasError =>
                      'Could not read usage. Check usage access in Focus.',
                    null => 'Reading usage…',
                    RecentUsage(days: 0) =>
                      'No complete days recorded yet. Today is still in progress.',
                    _ =>
                      '${_minutes(Duration(seconds: recent.averageSeconds))} per day '
                          'across ${recent.days} recorded ${recent.days == 1 ? 'day' : 'days'} in the past week',
                  };
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Time on protected apps'),
                    subtitle: Text(summary),
                  );
                },
              ),
            if (showScreenTimeUsage) ...[
              const SizedBox(height: 16),
              const SectionTitle('Time on protected apps'),
              const SizedBox(height: 4),
              SizedBox(
                height: math.max(
                  58.0,
                  MediaQuery.textScalerOf(context).scale(58),
                ),
                child: const UiKitView(
                  viewType: 'com.focous/protected-usage',
                  hitTestBehavior: PlatformViewHitTestBehavior.transparent,
                ),
              ),
            ],
            const SizedBox(height: 16),
            const SectionTitle('Recent focus sessions'),
            if (history.isEmpty)
              const Text('Completed and stopped timers will appear here.'),
            for (final record in history.take(20))
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.timer_outlined),
                title: Text(record.title),
                subtitle: Text(
                  '${format.formatShortMonthDay(DateTime.fromMillisecondsSinceEpoch(record.finished))}'
                  ' · ${record.ranFullTime ? 'Timer finished' : 'Stopped early'}',
                ),
                trailing: Text(_minutes(record.duration)),
              ),
          ],
        ),
      ),
    );
  }

  Widget _week(
    BuildContext context,
    DateTime monday,
    List<Step> steps,
    List<FocusRecord> history,
  ) {
    final next = calendarDay(monday, 7);
    bool inWeek(DateTime date) => !date.isBefore(monday) && date.isBefore(next);
    final done = steps
        .where(
          (step) =>
              step.done &&
              inWeek(
                step.completedDay != null
                    ? DateTime.parse(step.completedDay!)
                    : step.completedAtMillis == null
                    ? DateTime.parse(step.day)
                    : DateTime.fromMillisecondsSinceEpoch(
                        step.completedAtMillis!,
                      ),
              ),
        )
        .length;
    final moved = steps.fold<int>(
      0,
      (total, step) => total + step.reschedulesBetween(monday, next),
    );
    final focusMillis = history.fold<int>(
      0,
      (total, record) => total + record.millisecondsBetween(monday, next),
    );
    final format = MaterialLocalizations.of(context);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        '${format.formatShortMonthDay(monday)} – '
        '${format.formatShortMonthDay(calendarDay(monday, 6))}',
      ),
      subtitle: Text(
        '$done done · $moved ${moved == 1 ? 'reschedule' : 'reschedules'} · ${_minutes(Duration(milliseconds: focusMillis))} of focus',
      ),
    );
  }

  String _minutes(Duration time) => time.inMilliseconds == 0
      ? '0 min'
      : time.inMinutes == 0
      ? '<1 min'
      : time.inHours == 0
      ? '${time.inMinutes} min'
      : '${time.inHours} hr ${time.inMinutes % 60} min';
}
