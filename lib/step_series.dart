part of 'plan.dart';

/// The first step keeps its original ID. Other occurrences have the original
/// date in their ID, so moving a step never changes its place in a series.
class StepSeries {
  const StepSeries({
    required this.goalId,
    required this.template,
    required this.repeat,
    this.until,
    this.through,
    this.skipped = const {},
  });

  final String goalId;
  final Step template;
  final StepRepeat repeat;
  final String? until, through;
  final Set<String> skipped;

  String get id => template.id;

  bool contains(Step step) =>
      step.id == id ||
      (step.id.startsWith('$id-') &&
          step.id.length == id.length + 11 &&
          _daySuffix.hasMatch(step.id));

  String originalDay(Step step) =>
      step.id == id ? template.day : step.id.substring(id.length + 1);

  Step occurrence(String day, {String? existingId}) => Step(
    id: existingId ?? (day == template.day ? id : '$id-$day'),
    day: day,
    title: template.title,
    habitId: template.habitId,
    habitDay: template.habitId == null ? null : day,
    startMinute: template.startMinute,
    durationMinutes: template.durationMinutes,
    reminder: template.reminder,
  );

  StepSeries advance(String? cursor, {Set<String>? exclusions}) => StepSeries(
    goalId: goalId,
    template: template,
    repeat: repeat,
    until: until,
    through: cursor,
    skipped: exclusions ?? skipped,
  );

  Map<String, Object?> toJson({bool active = true}) => {
    'goalId': goalId,
    'template': template.toJson(),
    'repeat': repeat.name,
    'until': until,
    'through': through,
    'skipped': skipped.toList(),
    // Both native queues use these ISO weekdays to keep scheduling past the
    // last materialized date without waking Flutter or writing to the plan.
    if (active &&
        template.reminder != StepReminder.off &&
        through != null &&
        (until == null || through!.compareTo(until!) < 0))
      'alertWeekdays': switch (repeat) {
        StepRepeat.weekly => [DateTime.parse(template.day).weekday],
        StepRepeat.weekdays => [1, 2, 3, 4, 5],
        StepRepeat.daily => [1, 2, 3, 4, 5, 6, 7],
        StepRepeat.once => <int>[],
      },
  };

  factory StepSeries.fromJson(Map<String, dynamic> json) => StepSeries(
    goalId: json['goalId'] as String,
    template: Step.fromJson(json['template'] as Map<String, dynamic>),
    repeat: StepRepeat.values.byName(json['repeat'] as String),
    until: json['until'] as String?,
    through: json['through'] as String?,
    skipped: (json['skipped'] as List? ?? []).cast<String>().toSet(),
  );

  // The previous planner wrote one numeric parent and date-suffixed copies.
  // Infer only existing groups. Never extend them past their recorded dates.
  static final _datedId = RegExp(r'^(\d+)-(\d{4}-\d{2}-\d{2})$');
  static final _daySuffix = RegExp(r'-\d{4}-\d{2}-\d{2}$');

  static Iterable<StepSeries> legacy(String goalId, List<Step> rows) sync* {
    final groups = <String, Map<String, Step>>{};
    final roots = <String, Step>{};
    for (final step in rows) {
      final match = _datedId.firstMatch(step.id);
      if (match == null) {
        roots[step.id] = step;
      } else {
        (groups[match[1]!] ??= {})[match[2]!] = step;
      }
    }
    for (final entry in groups.entries) {
      final root = roots[entry.key];
      final dates = entry.value;
      if (root != null) dates[root.habitDay ?? root.day] = root;
      final keys = dates.keys.toList()..sort();
      final first = DateTime.parse(keys.first);
      final last = DateTime.parse(keys.last);
      final source = root ?? dates[keys.first]!;
      final days = keys.map(DateTime.parse);
      final repeat =
          keys.length > 1 && days.every((d) => d.weekday == first.weekday)
          ? StepRepeat.weekly
          : days.every((d) => d.weekday <= DateTime.friday) &&
                StepRepeat.daily
                    .dates(first, last)
                    .any((d) => d.weekday > DateTime.friday)
          ? StepRepeat.weekdays
          : StepRepeat.daily;
      yield StepSeries(
        goalId: goalId,
        template: Step(
          id: entry.key,
          day: root?.habitDay ?? root?.day ?? keys.first,
          title: source.title,
          startMinute: source.startMinute,
          durationMinutes: source.durationMinutes,
          reminder: source.reminder,
          habitId: source.habitId,
        ),
        repeat: repeat,
        until: keys.last,
        through: keys.last,
        skipped: repeat
            .dates(first, last)
            .map(dayKey)
            .where((key) => !dates.containsKey(key))
            .toSet(),
      );
    }
  }
}

extension RecurringSteps on Plan {
  static const lookAheadDays = 180;

  StepSeries? seriesFor(Step step) =>
      series.where((s) => s.goalId == goalId && s.contains(step)).firstOrNull;

  Plan linkLegacySeries() {
    final linked = [
      ...StepSeries.legacy(goalId, steps),
      for (final goal in savedGoals) ...StepSeries.legacy(goal.id, goal.steps),
    ];
    return linked.isEmpty ? this : copyWith(series: linked);
  }

  /// Refill in batches. The cursor keeps deleted or moved steps from being
  /// generated again and covers any days missed while the app was closed.
  Plan extendSeries(DateTime now, {DateTime? visibleDay}) {
    if (series.isEmpty) return this;
    final active = {
      goalId,
      for (final g in savedGoals)
        if (!g.archived) g.id,
    };
    final today = calendarDay(now);
    final visible = visibleDay != null && visibleDay.isAfter(today)
        ? visibleDay
        : today;
    final required = dayKey(calendarDay(visible, 14));
    final extra = <String, List<Step>>{};
    final revised = <StepSeries>[];
    for (final rule in series) {
      final cursor = rule.through;
      if (!active.contains(rule.goalId) ||
          (cursor != null &&
              (cursor.compareTo(required) >= 0 ||
                  (rule.until != null &&
                      cursor.compareTo(rule.until!) >= 0)))) {
        revised.add(rule);
        continue;
      }
      final anchor = DateTime.parse(rule.template.day);
      final horizon = calendarDay(
        anchor.isAfter(visible) ? anchor : visible,
        lookAheadDays,
      );
      final end = rule.until == null ? horizon : DateTime.parse(rule.until!);
      final last = end.isBefore(horizon) ? end : horizon;
      var first = cursor == null
          ? anchor
          : calendarDay(DateTime.parse(cursor), 1);
      if (first.isBefore(anchor)) first = anchor;
      if (rule.repeat == StepRepeat.weekly) {
        first = calendarDay(first, (anchor.weekday - first.weekday + 7) % 7);
      }
      final rows = rule.goalId == goalId
          ? steps
          : savedGoals.firstWhere((g) => g.id == rule.goalId).steps;
      final existing = rows.where(rule.contains).map(rule.originalDay).toSet();
      final added = extra[rule.goalId] ??= [];
      for (final date in rule.repeat.dates(first, last)) {
        final day = dayKey(date);
        if (!existing.contains(day) && !rule.skipped.contains(day)) {
          added.add(rule.occurrence(day));
        }
      }
      revised.add(rule.advance(dayKey(last)));
    }
    if (extra.isEmpty) return this;
    return copyWith(
      series: revised,
      steps: [...steps, ...?extra[goalId]],
      savedGoals: [
        for (final goal in savedGoals)
          if (!extra.containsKey(goal.id))
            goal
          else
            GoalPlan(
              id: goal.id,
              title: goal.title,
              reason: goal.reason,
              steps: [...goal.steps, ...extra[goal.id]!],
            ),
      ],
    );
  }

  Plan editSeries(StepSeries previous, StepSeries updated, DateTime now) {
    final today = dayKey(now);
    final anchor = DateTime.parse(updated.template.day);
    final rows = <Step>[];
    for (final step in steps) {
      if (!previous.contains(step)) {
        rows.add(step);
        continue;
      }
      final key = previous.originalDay(step);
      // Keep history, in-flight work, and explicit rescheduling intact.
      if (step.done ||
          step.started ||
          step.timesMoved > 0 ||
          key.compareTo(today) < 0 ||
          session?.stepId == step.id) {
        rows.add(step);
        continue;
      }
      final date = DateTime.parse(key);
      final scheduled = switch (updated.repeat) {
        StepRepeat.weekly => date.weekday == anchor.weekday,
        StepRepeat.weekdays => date.weekday < DateTime.saturday,
        _ => true,
      };
      if (scheduled &&
          (updated.until == null || key.compareTo(updated.until!) <= 0)) {
        rows.add(updated.occurrence(key, existingId: step.id));
      }
    }
    final previousEnd = previous.through;
    return copyWith(
      steps: rows,
      series: [
        for (final rule in series)
          if (rule.id == previous.id && rule.goalId == goalId)
            updated.advance(
              dayKey(calendarDay(now, -1)),
              exclusions: previous.skipped,
            )
          else
            rule,
      ],
    ).extendSeries(
      now,
      visibleDay: previousEnd == null
          ? null
          : calendarDay(DateTime.parse(previousEnd), -lookAheadDays),
    );
  }

  Plan removeStep(Step step, {bool entireSeries = false}) {
    final family = seriesFor(step);
    return copyWith(
      steps: [
        for (final row in steps)
          if (row.id != step.id &&
              !(entireSeries && family?.contains(row) == true))
            row,
      ],
      series: [
        for (final rule in series)
          if (rule != family)
            rule
          else if (!entireSeries)
            rule.advance(
              rule.through,
              exclusions: {...rule.skipped, rule.originalDay(step)},
            ),
      ],
    );
  }
}
