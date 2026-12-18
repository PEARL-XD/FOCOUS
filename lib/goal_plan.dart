part of 'plan.dart';

class CheckInSlot {
  const CheckInSlot(this.day, this.hour, this.minute);

  final int day, hour, minute;

  Map<String, int> toJson() => {'day': day, 'hour': hour, 'minute': minute};

  factory CheckInSlot.fromJson(Map<String, dynamic> json) => CheckInSlot(
    (json['day'] as int? ?? DateTime.wednesday).clamp(1, 7),
    (json['hour'] as int? ?? 19).clamp(0, 23),
    (json['minute'] as int? ?? 0).clamp(0, 59),
  );
}

class GoalPlan {
  const GoalPlan({
    required this.id,
    required this.title,
    this.reason = '',
    this.steps = const [],
    this.archived = false,
  });

  final String id, title, reason;
  final List<Step> steps;
  final bool archived;

  Map<String, Object> toJson() => {
    'id': id,
    'title': title,
    'reason': reason,
    'steps': steps.map((step) => step.toJson()).toList(),
    'archived': archived,
  };

  factory GoalPlan.fromJson(Map<String, dynamic> json) => GoalPlan(
    id: json['id'] as String,
    title: json['title'] as String,
    reason: json['reason'] as String? ?? '',
    steps: (json['steps'] as List? ?? [])
        .map((item) => Step.fromJson(item as Map<String, dynamic>))
        .toList(),
    archived: json['archived'] == true,
  );
}

enum StepRepeat {
  once('Does not repeat'),
  daily('Every day'),
  weekdays('Weekdays'),
  weekly('Every week');

  const StepRepeat(this.label);
  final String label;

  Iterable<DateTime> dates(DateTime first, DateTime last) sync* {
    if (this == StepRepeat.once) {
      if (!first.isAfter(last)) yield first;
      return;
    }
    final interval = this == StepRepeat.weekly ? 7 : 1;
    for (
      var day = calendarDay(first);
      !day.isAfter(last);
      day = calendarDay(day, interval)
    ) {
      if (this != StepRepeat.weekdays || day.weekday < DateTime.saturday) {
        yield day;
      }
    }
  }
}

class WeekTemplate {
  const WeekTemplate({
    required this.id,
    required this.name,
    required this.monday,
    required this.steps,
  });

  final String id, name, monday;
  final List<Step> steps;

  List<Step> apply(DateTime date, String batch) {
    final targetMonday = mondayOf(date);
    final sourceMonday = DateTime.parse(monday);
    final sourceUtc = DateTime.utc(
      sourceMonday.year,
      sourceMonday.month,
      sourceMonday.day,
    );
    return [
      for (var index = 0; index < steps.length; index++)
        Step(
          id: '$batch-template-$index',
          title: steps[index].title,
          day: dayKey(
            calendarDay(targetMonday, _offset(steps[index], sourceUtc)),
          ),
          startMinute: steps[index].startMinute,
          durationMinutes: steps[index].durationMinutes,
          reminder: steps[index].reminder,
        ),
    ];
  }

  int _offset(Step step, DateTime monday) {
    final date = DateTime.parse(step.day);
    return DateTime.utc(
      date.year,
      date.month,
      date.day,
    ).difference(monday).inDays;
  }

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'monday': monday,
    'steps': steps.map((step) => step.toJson()).toList(),
  };

  factory WeekTemplate.fromJson(Map<String, dynamic> json) => WeekTemplate(
    id: json['id'] as String,
    name: json['name'] as String,
    monday: json['monday'] as String,
    steps: (json['steps'] as List)
        .map((step) => Step.fromJson(step as Map<String, dynamic>))
        .toList(),
  );
}

extension GoalPlans on Plan {
  bool canCarry(Step step, DateTime now, {bool includeToday = false}) =>
      !step.done &&
      step.habitId == null &&
      !(session?.stepId == step.id &&
          session!.remaining(now) > Duration.zero) &&
      (includeToday ? step.isDue(now) : step.day.compareTo(dayKey(now)) < 0);

  Plan carryMissedSteps(
    DateTime now, {
    bool toTomorrow = false,
    bool allGoals = false,
  }) {
    final destination = dayKey(calendarDay(now, toTomorrow ? 1 : 0));
    var changed = false;
    var clearSession = false;

    Step move(Step step) {
      changed = true;
      clearSession = clearSession || session?.stepId == step.id;
      return step.reschedule(destination, now);
    }

    List<Step> carry(List<Step> steps) => [
      for (final step in steps)
        if (canCarry(step, now, includeToday: toTomorrow)) move(step) else step,
    ];

    final current = carry(steps);
    final other = allGoals
        ? [
            for (final goal in savedGoals)
              if (goal.archived)
                goal
              else
                GoalPlan(
                  id: goal.id,
                  title: goal.title,
                  reason: goal.reason,
                  steps: carry(goal.steps),
                ),
          ]
        : savedGoals;
    return changed
        ? copyWith(
            steps: current,
            savedGoals: other,
            session: clearSession ? null : session,
          )
        : this;
  }

  Plan activateGoal(GoalPlan next, {bool archiveCurrent = false}) {
    if (next.id == goalId) return this;
    return copyWith(
      goalId: next.id,
      goal: next.title,
      reason: next.reason,
      steps: next.steps,
      session: null,
      recoveryStepId: null,
      savedGoals: [
        for (final goal in savedGoals)
          if (goal.id != next.id) goal,
        if (goal.isNotEmpty || steps.isNotEmpty)
          GoalPlan(
            id: goalId,
            title: goal,
            reason: reason,
            steps: steps,
            archived: archiveCurrent,
          ),
      ],
    );
  }
}

class HabitStreak {
  const HabitStreak(this.title, this.current, this.best);

  final String title;
  final int current, best;

  static List<HabitStreak> forSteps(Iterable<Step> steps, DateTime now) {
    final groups = <String, List<Step>>{};
    final today = dayKey(now);
    for (final step in steps) {
      final id = step.habitId;
      if (id != null) (groups[id] ??= []).add(step);
    }
    return [for (final entries in groups.values) _count(entries, today)];
  }

  static HabitStreak _count(List<Step> entries, String today) {
    String scheduled(Step step) => step.habitDay ?? step.day;
    entries.sort((a, b) => scheduled(a).compareTo(scheduled(b)));
    var current = 0;
    var best = 0;
    for (final step in entries) {
      final date = scheduled(step);
      if (date.compareTo(today) > 0) break;
      // Keep credit for old records that predate completion timestamps.
      final stamp = step.completedAtMillis;
      final completed =
          step.completedDay ??
          (stamp == null
              ? date
              : dayKey(DateTime.fromMillisecondsSinceEpoch(stamp)));
      if (step.done && completed == date) {
        current++;
        if (current > best) best = current;
      } else if (date != today) {
        current = 0;
      }
    }
    final title = entries
        .lastWhere(
          (step) => scheduled(step).compareTo(today) <= 0,
          orElse: () => entries.first,
        )
        .title;
    return HabitStreak(title, current, best);
  }
}

class FocusRecord {
  const FocusRecord({
    required this.goalId,
    required this.title,
    required this.started,
    required this.finished,
    required this.ranFullTime,
  });

  final String goalId, title;
  final int started, finished;
  final bool ranFullTime;

  Duration get duration => Duration(milliseconds: finished - started);

  int millisecondsBetween(DateTime from, DateTime until) {
    final first = from.millisecondsSinceEpoch;
    final end = until.millisecondsSinceEpoch;
    return (finished.clamp(first, end) - started.clamp(first, end)).clamp(
      0,
      end - first,
    );
  }

  Map<String, Object> toJson() => {
    'goalId': goalId,
    'title': title,
    'started': started,
    'finished': finished,
    'ranFullTime': ranFullTime,
  };

  factory FocusRecord.fromJson(Map<String, dynamic> json) => FocusRecord(
    goalId: json['goalId'] as String,
    title: json['title'] as String,
    started: json['started'] as int,
    finished: json['finished'] as int,
    ranFullTime: json['ranFullTime'] == true,
  );
}

extension FocusHistory on Plan {
  FocusRecord? recordSession(DateTime now) {
    final current = session;
    if (current == null) return null;
    final step = steps.where((step) => step.id == current.stepId).firstOrNull;
    final start = current.startMillis ?? step?.startedAtMillis;
    if (step == null ||
        start == null ||
        focusHistory.any((record) => record.started == start)) {
      return null;
    }
    final elapsed = now.millisecondsSinceEpoch;
    final end = elapsed < current.endMillis ? elapsed : current.endMillis;
    if (end <= start) return null;
    return FocusRecord(
      goalId: goalId,
      title: step.title,
      started: start,
      finished: end,
      ranFullTime: end == current.endMillis,
    );
  }
}
