import 'dart:convert';

import 'package:flutter/services.dart';

part 'protection_plan.dart';
part 'goal_plan.dart';
part 'step_series.dart';

enum FocusMode {
  reminder('Reminder'),
  hard('Hard Mode');

  const FocusMode(this.label);
  final String label;
}

enum WallpaperTheme {
  lime('Lime'),
  ember('Ember'),
  ice('Ice'),
  violet('Violet'),
  slate('Slate');

  const WallpaperTheme(this.label);

  final String label;
}

String dayKey(DateTime date) {
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '${date.year}-$month-$day';
}

DateTime calendarDay(DateTime date, [int offset = 0]) =>
    DateTime(date.year, date.month, date.day + offset);

DateTime mondayOf(DateTime date) =>
    calendarDay(date, DateTime.monday - date.weekday);

enum StepReminder {
  off('Off'),
  reminder('Reminder'),
  hard('Hard reminder');

  const StepReminder(this.label);
  final String label;
}

String minuteLabel(int count) => count == 1 ? '1 minute' : '$count minutes';

class Step {
  const Step({
    required this.id,
    required this.title,
    required this.day,
    this.done = false,
    this.started = false,
    this.startedAtMillis,
    this.completedAtMillis,
    this.completedDay,
    this.timesMoved = 0,
    this.moveDays = const [],
    this.habitId,
    this.habitDay,
    this.startMinute,
    this.durationMinutes = 30,
    this.reminder = StepReminder.off,
  });

  final String id, title, day;
  final bool done, started;
  final int? startedAtMillis, startMinute;
  final int? completedAtMillis;
  final String? completedDay;
  final int timesMoved;
  final List<String> moveDays;

  int reschedulesBetween(DateTime from, DateTime until) {
    final first = dayKey(from);
    final end = dayKey(until);
    return moveDays
        .where((date) => date.compareTo(first) >= 0 && date.compareTo(end) < 0)
        .length;
  }

  Step reschedule(String destination, DateTime now) => destination == day
      ? this
      : copyWith(
          day: destination,
          started: false,
          timesMoved: timesMoved + 1,
          moveDays: [...moveDays, dayKey(now)],
        );
  final String? habitId, habitDay;
  final int durationMinutes;
  final StepReminder reminder;

  bool isDue(DateTime now) {
    final date = day.compareTo(dayKey(now));
    return date < 0 ||
        (date == 0 && (startMinute ?? 0) <= now.hour * 60 + now.minute);
  }

  int compareSchedule(Step other) {
    final date = day.compareTo(other.day);
    return date == 0
        ? (startMinute ?? -1).compareTo(other.startMinute ?? -1)
        : date;
  }

  Step copyWith({
    String? day,
    bool? done,
    bool? started,
    int? startedAtMillis,
    int? completedAtMillis,
    int? timesMoved,
    List<String>? moveDays,
  }) => Step(
    id: id,
    title: title,
    day: day ?? this.day,
    done: done ?? this.done,
    started: started ?? this.started,
    startedAtMillis: started == false
        ? null
        : startedAtMillis ?? this.startedAtMillis,
    completedAtMillis: done == false
        ? null
        : completedAtMillis ?? this.completedAtMillis,
    completedDay: done == false
        ? null
        : completedAtMillis == null
        ? completedDay
        : dayKey(DateTime.fromMillisecondsSinceEpoch(completedAtMillis)),
    timesMoved: timesMoved ?? this.timesMoved,
    moveDays: moveDays ?? this.moveDays,
    habitId: habitId,
    habitDay: habitDay,
    startMinute: startMinute,
    durationMinutes: durationMinutes,
    reminder: reminder,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'day': day,
    'done': done,
    'started': started,
    'startedAtMillis': startedAtMillis,
    'completedAtMillis': completedAtMillis,
    if (completedDay != null) 'completedDay': completedDay,
    'timesMoved': timesMoved,
    if (moveDays.isNotEmpty) 'moveDays': moveDays,
    'habitId': habitId,
    'habitDay': habitDay,
    'startMinute': startMinute,
    'durationMinutes': durationMinutes,
    'reminder': reminder.name,
  };

  factory Step.fromJson(Map<String, dynamic> json) {
    final minute = json['startMinute'] as int?;
    return Step(
      id: json['id'] as String,
      title: json['title'] as String,
      day: json['day'] as String,
      done: json['done'] == true,
      started: json['started'] == true,
      startedAtMillis: json['startedAtMillis'] as int?,
      completedAtMillis: json['completedAtMillis'] as int?,
      completedDay: json['completedDay'] as String?,
      timesMoved: json['timesMoved'] as int? ?? 0,
      moveDays: (json['moveDays'] as List? ?? []).whereType<String>().toList(),
      habitId: json['habitId'] as String?,
      habitDay: json['habitDay'] as String?,
      startMinute: minute?.clamp(0, 1439),
      durationMinutes: (json['durationMinutes'] as int? ?? 30).clamp(1, 720),
      reminder: minute == null
          ? StepReminder.off
          : StepReminder.values.firstWhere(
              (value) => value.name == json['reminder'],
              orElse: () => StepReminder.off,
            ),
    );
  }
}

class StepSession {
  const StepSession(this.stepId, this.endMillis, {this.startMillis});

  final String stepId;
  final int endMillis;
  final int? startMillis;

  Duration remaining(DateTime now) {
    final millis = endMillis - now.millisecondsSinceEpoch;
    return Duration(milliseconds: millis < 0 ? 0 : millis);
  }

  Map<String, Object?> toJson() => {
    'stepId': stepId,
    'endMillis': endMillis,
    'startMillis': startMillis,
  };
}

const _unchanged = Object();

enum TutorialStage { addStep, startTimer, appLimit, done }

class TutorialProgress {
  const TutorialProgress(this.stage, {this.stepId});

  final TutorialStage stage;
  final String? stepId;

  Map<String, Object?> toJson() => {'stage': stage.name, 'stepId': stepId};

  factory TutorialProgress.fromJson(Map<String, dynamic> json) =>
      TutorialProgress(
        TutorialStage.values.firstWhere(
          (stage) => stage.name == json['stage'],
          orElse: () => TutorialStage.addStep,
        ),
        stepId: json['stepId'] as String?,
      );
}

class PhoneApp {
  const PhoneApp({required this.package, required this.name, this.icon});

  final String package;
  final String name;
  final Uint8List? icon;

  factory PhoneApp.fromPlatform(Map<Object?, Object?> data) => PhoneApp(
    package: data['package'] as String,
    name: data['name'] as String,
    icon: data['icon'] as Uint8List?,
  );
}

class Limit {
  const Limit({
    required this.package,
    required this.name,
    required this.minutes,
    this.weekendMinutes,
    this.mode,
    this.nudgeText = '',
    this.nudgeMinutes = 10,
    this.earlyNudge = true,
    this.firmNudge = false,
    this.openingPause = false,
  });

  final String package;
  final String name;
  final int minutes;
  final int? weekendMinutes;
  final FocusMode? mode;
  final String nudgeText;
  final int nudgeMinutes;
  final bool earlyNudge, firmNudge;
  final bool openingPause;

  int minutesOn(DateTime date) =>
      _isWeekend(date) ? weekendMinutes ?? minutes : minutes;

  Map<String, Object?> toJson() => {
    'package': package,
    'name': name,
    'minutes': minutes,
    'weekendMinutes': weekendMinutes,
    'mode': mode?.name,
    'nudgeText': nudgeText,
    'nudgeMinutes': nudgeMinutes,
    'earlyNudge': earlyNudge,
    'firmNudge': firmNudge,
    'openingPause': openingPause,
  };

  factory Limit.fromJson(Map<String, dynamic> json) => Limit(
    package: json['package'] as String,
    name: json['name'] as String,
    minutes: _budgetMinutes(json['minutes']),
    weekendMinutes: json['weekendMinutes'] == null
        ? null
        : _budgetMinutes(json['weekendMinutes']),
    mode: _appMode(json['mode']),
    nudgeText: json['nudgeText'] as String? ?? '',
    nudgeMinutes: (json['nudgeMinutes'] as int? ?? 10).clamp(0, 30),
    earlyNudge: json['earlyNudge'] as bool? ?? true,
    firmNudge: json['firmNudge'] == true,
    openingPause: json['openingPause'] == true,
  );
}

class Plan {
  const Plan({
    this.onboardingComplete = false,
    this.tutorial,
    this.goal = '',
    this.reason = '',
    this.motivationPrompt = '',
    this.goalId = 'first',
    this.savedGoals = const [],
    this.series = const [],
    this.templates = const [],
    this.focusHistory = const [],
    this.steps = const [],
    this.session,
    this.recoveryStepId,
    this.limits = const [],
    this.mode = FocusMode.reminder,
    this.protect = false,
    this.sharedBudgets = const [],
    this.focusBlocks = const [],
    this.quickFocus,
    this.taskLock,
    this.blockedWebsites = const [],
    this.websiteProtection = false,
    this.extraBrowsers = false,
    this.quietFocus = false,
    this.autoCarryForward = false,
    this.pauseDelaySeconds = 0,
    this.pauseAtMillis,
    this.checkIn = false,
    this.checkInDay = DateTime.sunday,
    this.checkInHour = 19,
    this.checkInMinute = 0,
    this.secondCheckIn,
    this.wallpaperFrequency = 0,
    this.wallpaperTarget = 'lock',
    this.wallpaperTheme = WallpaperTheme.lime,
    this.wallpaperQuotes = const [],
    this.firstQuoteMinute = 480,
    this.secondQuoteMinute = 1200,
  });

  final bool onboardingComplete;
  final TutorialProgress? tutorial;
  final String goal;
  final String reason;
  final String motivationPrompt;
  final String goalId;
  final List<GoalPlan> savedGoals;
  final List<StepSeries> series;
  final List<WeekTemplate> templates;
  final List<FocusRecord> focusHistory;
  final List<Step> steps;
  final StepSession? session;
  final String? recoveryStepId;
  final List<Limit> limits;
  final FocusMode mode;
  final bool protect;
  final List<SharedBudget> sharedBudgets;
  final List<FocusBlock> focusBlocks;
  final QuickFocus? quickFocus;
  final TaskLock? taskLock;
  final List<String> blockedWebsites;
  final bool websiteProtection, extraBrowsers, quietFocus, autoCarryForward;
  final int pauseDelaySeconds;
  final int? pauseAtMillis;
  final bool checkIn;
  final int checkInDay;
  final int checkInHour;
  final int checkInMinute;
  final CheckInSlot? secondCheckIn;
  final int wallpaperFrequency;
  final String wallpaperTarget;
  final WallpaperTheme wallpaperTheme;
  final List<String> wallpaperQuotes;
  final int firstQuoteMinute, secondQuoteMinute;

  Plan copyWith({
    bool? onboardingComplete,
    Object? tutorial = _unchanged,
    String? goal,
    String? reason,
    String? motivationPrompt,
    String? goalId,
    List<GoalPlan>? savedGoals,
    List<StepSeries>? series,
    List<WeekTemplate>? templates,
    List<FocusRecord>? focusHistory,
    List<Step>? steps,
    Object? session = _unchanged,
    Object? recoveryStepId = _unchanged,
    List<Limit>? limits,
    FocusMode? mode,
    bool? protect,
    List<SharedBudget>? sharedBudgets,
    List<FocusBlock>? focusBlocks,
    Object? quickFocus = _unchanged,
    Object? taskLock = _unchanged,
    List<String>? blockedWebsites,
    bool? websiteProtection,
    bool? extraBrowsers,
    bool? quietFocus,
    bool? autoCarryForward,
    int? pauseDelaySeconds,
    Object? pauseAtMillis = _unchanged,
    bool? checkIn,
    int? checkInDay,
    int? checkInHour,
    int? checkInMinute,
    Object? secondCheckIn = _unchanged,
    int? wallpaperFrequency,
    String? wallpaperTarget,
    WallpaperTheme? wallpaperTheme,
    List<String>? wallpaperQuotes,
    int? firstQuoteMinute,
    int? secondQuoteMinute,
  }) => Plan(
    onboardingComplete: onboardingComplete ?? this.onboardingComplete,
    tutorial: identical(tutorial, _unchanged)
        ? this.tutorial
        : tutorial as TutorialProgress?,
    goal: goal ?? this.goal,
    reason: reason ?? this.reason,
    motivationPrompt: motivationPrompt ?? this.motivationPrompt,
    goalId: goalId ?? this.goalId,
    savedGoals: savedGoals ?? this.savedGoals,
    series: series ?? this.series,
    templates: templates ?? this.templates,
    focusHistory: focusHistory ?? this.focusHistory,
    steps: steps ?? this.steps,
    session: identical(session, _unchanged)
        ? this.session
        : session as StepSession?,
    recoveryStepId: identical(recoveryStepId, _unchanged)
        ? this.recoveryStepId
        : recoveryStepId as String?,
    limits: limits ?? this.limits,
    mode: mode ?? this.mode,
    protect: protect ?? this.protect,
    sharedBudgets: sharedBudgets ?? this.sharedBudgets,
    focusBlocks: focusBlocks ?? this.focusBlocks,
    quickFocus: identical(quickFocus, _unchanged)
        ? this.quickFocus
        : quickFocus as QuickFocus?,
    taskLock: identical(taskLock, _unchanged)
        ? this.taskLock
        : taskLock as TaskLock?,
    blockedWebsites: blockedWebsites ?? this.blockedWebsites,
    websiteProtection: websiteProtection ?? this.websiteProtection,
    extraBrowsers: extraBrowsers ?? this.extraBrowsers,
    quietFocus: quietFocus ?? this.quietFocus,
    autoCarryForward: autoCarryForward ?? this.autoCarryForward,
    pauseDelaySeconds: pauseDelaySeconds ?? this.pauseDelaySeconds,
    pauseAtMillis: identical(pauseAtMillis, _unchanged)
        ? this.pauseAtMillis
        : pauseAtMillis as int?,
    checkIn: checkIn ?? this.checkIn,
    checkInDay: checkInDay ?? this.checkInDay,
    checkInHour: checkInHour ?? this.checkInHour,
    checkInMinute: checkInMinute ?? this.checkInMinute,
    secondCheckIn: identical(secondCheckIn, _unchanged)
        ? this.secondCheckIn
        : secondCheckIn as CheckInSlot?,
    wallpaperFrequency: wallpaperFrequency ?? this.wallpaperFrequency,
    wallpaperTarget: wallpaperTarget ?? this.wallpaperTarget,
    wallpaperTheme: wallpaperTheme ?? this.wallpaperTheme,
    wallpaperQuotes: wallpaperQuotes ?? this.wallpaperQuotes,
    firstQuoteMinute: firstQuoteMinute ?? this.firstQuoteMinute,
    secondQuoteMinute: secondQuoteMinute ?? this.secondQuoteMinute,
  );

  bool protectingAt(DateTime now) =>
      protect &&
      (pauseAtMillis == null || now.millisecondsSinceEpoch < pauseAtMillis!);

  bool get usesHardMode =>
      limits.any(
        (limit) => limit.openingPause || (limit.mode ?? mode) == FocusMode.hard,
      ) ||
      focusBlocks.any((block) => block.apps.isNotEmpty) ||
      (quickFocus?.isActive(DateTime.now()) ?? false) ||
      (taskLock?.apps.isNotEmpty == true && lockedStep != null);

  bool get usesReminders =>
      limits.any((limit) => (limit.mode ?? mode) == FocusMode.reminder);

  Iterable<Step> get activeSteps sync* {
    yield* steps;
    for (final goal in savedGoals) {
      if (!goal.archived) yield* goal.steps;
    }
  }

  Step? get lockedStep => activeSteps
      .where((step) => step.id == taskLock?.stepId && !step.done)
      .firstOrNull;

  Plan withAppLimits(List<Limit> updated) {
    final apps = updated.map((limit) => limit.package).toSet();
    final quickFocus = this.quickFocus;
    final selected = quickFocus?.apps.intersection(apps);
    final task = taskLock;
    final taskApps = task?.apps.intersection(apps) ?? const <String>{};
    return copyWith(
      limits: updated,
      protect: protect && apps.isNotEmpty,
      pauseAtMillis: apps.isEmpty ? null : pauseAtMillis,
      sharedBudgets: [
        for (final group in sharedBudgets)
          group.withApps(group.apps.intersection(apps)),
      ],
      focusBlocks: [
        for (final block in focusBlocks)
          block.withApps(block.apps.intersection(apps)),
      ],
      quickFocus: quickFocus == null || selected == null || selected.isEmpty
          ? null
          : QuickFocus(until: quickFocus.until, apps: selected),
      taskLock: task == null || (task.apps.isNotEmpty && taskApps.isEmpty)
          ? null
          : TaskLock(task.stepId, apps: taskApps),
    );
  }

  Step? nextStep(DateTime now, {bool dueOnly = false}) {
    Step? earliest(Iterable<Step> items) {
      Step? result;
      for (final item in items) {
        if (item.done ||
            (dueOnly
                ? !item.isDue(now)
                : item.day.compareTo(dayKey(now)) > 0)) {
          continue;
        }
        if (result == null || item.compareSchedule(result) < 0) result = item;
      }
      return result;
    }

    return earliest(steps) ?? earliest(activeSteps);
  }

  Step? focusStep(DateTime now) =>
      _focusIn(steps, now) ?? _focusIn(activeSteps, now);

  Step? _focusIn(Iterable<Step> candidates, DateTime now) {
    final recovery = candidates
        .where(
          (step) => step.id == recoveryStepId && !step.done && step.isDue(now),
        )
        .firstOrNull;
    if (recovery != null) return recovery;
    Step? nextDue;
    Step? latestStarted;
    var latestStart = -1;
    for (final step in candidates) {
      if (step.done) continue;
      if (step.isDue(now) &&
          (nextDue == null || step.compareSchedule(nextDue) < 0)) {
        nextDue = step;
      }
      if (!step.started) continue;
      if (step.id == session?.stepId) return step;
      final startedAt = step.startedAtMillis ?? -1;
      if (latestStarted == null || startedAt > latestStart) {
        latestStarted = step;
        latestStart = startedAt;
      }
    }
    return latestStarted ?? nextDue;
  }

  List<Step> stepsForWeek(DateTime date, {bool allGoals = false}) {
    final monday = mondayOf(date);
    final first = dayKey(monday);
    final end = dayKey(calendarDay(monday, 7));
    return (allGoals ? activeSteps : steps)
        .where(
          (step) =>
              step.day.compareTo(first) >= 0 && step.day.compareTo(end) < 0,
        )
        .toList()
      ..sort((a, b) => a.compareSchedule(b));
  }

  String encode() => jsonEncode({
    'onboardingComplete': onboardingComplete,
    'tutorial': tutorial?.toJson(),
    'goal': goal,
    'reason': reason,
    if (motivationPrompt.isNotEmpty) 'motivationPrompt': motivationPrompt,
    'goalId': goalId,
    'savedGoals': savedGoals.map((goal) => goal.toJson()).toList(),
    'series': [
      for (final item in series)
        item.toJson(
          active:
              item.goalId == goalId ||
              savedGoals.any((g) => g.id == item.goalId && !g.archived),
        ),
    ],
    'templates': templates.map((template) => template.toJson()).toList(),
    'focusHistory': focusHistory.map((record) => record.toJson()).toList(),
    'steps': steps.map((step) => step.toJson()).toList(),
    'otherGoalSteps': [
      for (final goal in savedGoals)
        if (!goal.archived)
          for (final step in goal.steps) step.toJson(),
    ],
    'session': session?.toJson(),
    'recoveryStepId': recoveryStepId,
    'limits': limits.map((limit) => limit.toJson()).toList(),
    'mode': mode.name,
    'protect': protect,
    'sharedBudgets': sharedBudgets.map((group) => group.toJson()).toList(),
    'focusBlocks': focusBlocks.map((block) => block.toJson()).toList(),
    'quickFocus': quickFocus?.toJson(),
    'taskLock': taskLock?.toJson(),
    'blockedWebsites': blockedWebsites,
    'websiteProtection': websiteProtection,
    'extraBrowsers': extraBrowsers,
    'quietFocus': quietFocus,
    'autoCarryForward': autoCarryForward,
    'pauseDelaySeconds': pauseDelaySeconds,
    'pauseAtMillis': pauseAtMillis,
    'checkIn': checkIn,
    'checkInDay': checkInDay,
    'checkInHour': checkInHour,
    'checkInMinute': checkInMinute,
    'secondCheckIn': secondCheckIn?.toJson(),
    'wallpaperFrequency': wallpaperFrequency,
    'wallpaperTarget': wallpaperTarget,
    'wallpaperTheme': wallpaperTheme.name,
    'wallpaperQuotes': wallpaperQuotes,
    'firstQuoteMinute': firstQuoteMinute,
    'secondQuoteMinute': secondQuoteMinute,
  });

  factory Plan.decode(String? text) {
    if (text == null || text.isEmpty) return const Plan();
    final json = jsonDecode(text) as Map<String, dynamic>;
    final session = json['session'] as Map<String, dynamic>?;
    final tutorial = json['tutorial'] as Map<String, dynamic>?;
    final quickFocus = json['quickFocus'] as Map<String, dynamic>?;
    final plan = Plan(
      onboardingComplete: json['onboardingComplete'] as bool? ?? true,
      tutorial: tutorial == null ? null : TutorialProgress.fromJson(tutorial),
      goal: json['goal'] as String? ?? '',
      reason: json['reason'] as String? ?? '',
      motivationPrompt: json['motivationPrompt'] as String? ?? '',
      goalId: json['goalId'] as String? ?? 'first',
      series: (json['series'] as List? ?? [])
          .map((row) => StepSeries.fromJson(row as Map<String, dynamic>))
          .toList(),
      savedGoals: (json['savedGoals'] as List? ?? [])
          .map((row) => GoalPlan.fromJson(row as Map<String, dynamic>))
          .toList(),
      templates: (json['templates'] as List? ?? [])
          .map((row) => WeekTemplate.fromJson(row as Map<String, dynamic>))
          .toList(),
      focusHistory: (json['focusHistory'] as List? ?? [])
          .map((row) => FocusRecord.fromJson(row as Map<String, dynamic>))
          .toList(),
      steps: (json['steps'] as List? ?? [])
          .map((item) => Step.fromJson(item as Map<String, dynamic>))
          .toList(),
      recoveryStepId: json['recoveryStepId'] as String?,
      limits: (json['limits'] as List? ?? [])
          .map((item) => Limit.fromJson(item as Map<String, dynamic>))
          .toList(),
      session: session == null
          ? null
          : StepSession(
              session['stepId'] as String,
              session['endMillis'] as int,
              startMillis: session['startMillis'] as int?,
            ),
      mode: json['mode'] == 'hard' ? FocusMode.hard : FocusMode.reminder,
      protect: json['protect'] == true,
      sharedBudgets: (json['sharedBudgets'] as List? ?? [])
          .map((item) => SharedBudget.fromJson(item as Map<String, dynamic>))
          .toList(),
      focusBlocks: (json['focusBlocks'] as List? ?? [])
          .map((item) => FocusBlock.fromJson(item as Map<String, dynamic>))
          .toList(),
      quickFocus: quickFocus == null ? null : QuickFocus.fromJson(quickFocus),
      taskLock: json['taskLock'] is Map<String, dynamic>
          ? TaskLock.fromJson(json['taskLock'] as Map<String, dynamic>)
          : null,
      blockedWebsites: (json['blockedWebsites'] as List? ?? [])
          .whereType<String>()
          .map(websiteDomain)
          .whereType<String>()
          .toSet()
          .take(50)
          .toList(),
      websiteProtection: json['websiteProtection'] == true,
      extraBrowsers: json['extraBrowsers'] == true,
      quietFocus: json['quietFocus'] == true,
      autoCarryForward: json['autoCarryForward'] == true,
      pauseDelaySeconds: switch (json['pauseDelaySeconds']) {
        final int seconds when const [15, 30, 60, 300].contains(seconds) =>
          seconds,
        _ => 0,
      },
      pauseAtMillis: json['pauseAtMillis'] as int?,
      checkIn: json['checkIn'] == true,
      checkInDay: (json['checkInDay'] as int? ?? DateTime.sunday).clamp(1, 7),
      checkInHour: (json['checkInHour'] as int? ?? 19).clamp(0, 23),
      checkInMinute: (json['checkInMinute'] as int? ?? 0).clamp(0, 59),
      secondCheckIn: json['secondCheckIn'] is Map<String, dynamic>
          ? CheckInSlot.fromJson(json['secondCheckIn'] as Map<String, dynamic>)
          : null,
      wallpaperFrequency: (json['wallpaperFrequency'] as int? ?? 0).clamp(0, 2),
      wallpaperTarget: json['wallpaperTarget'] as String? ?? 'lock',
      wallpaperTheme:
          WallpaperTheme.values
              .where((theme) => theme.name == json['wallpaperTheme'])
              .firstOrNull ??
          WallpaperTheme.lime,
      wallpaperQuotes: (json['wallpaperQuotes'] as List? ?? [])
          .whereType<String>()
          .where((quote) => quote.trim().isNotEmpty)
          .take(8)
          .toList(),
      firstQuoteMinute: (json['firstQuoteMinute'] as int? ?? 480).clamp(
        0,
        1438,
      ),
      secondQuoteMinute: (json['secondQuoteMinute'] as int? ?? 1200).clamp(
        (json['firstQuoteMinute'] as int? ?? 480).clamp(0, 1438) + 1,
        1439,
      ),
    );
    return json.containsKey('series') ? plan : plan.linkLegacySeries();
  }
}

class ScreenTimeStatus {
  const ScreenTimeStatus({
    this.available = false,
    this.authorized = false,
    this.running = false,
    this.hasHardRules = true,
    this.limitCount = 0,
    this.shieldedCount = 0,
    this.openingPauseCount = 0,
    this.taskAppCount = 0,
    this.pauseAtMillis = 0,
    this.taskChangeDelay = 0,
    this.error,
  });

  final bool available, authorized, running, hasHardRules;
  final int limitCount, shieldedCount;
  final int openingPauseCount;
  final int taskAppCount;
  final int pauseAtMillis;
  final int taskChangeDelay;
  final String? error;

  factory ScreenTimeStatus.fromPlatform(Map<Object?, Object?> value) =>
      ScreenTimeStatus(
        available: value['available'] == true,
        authorized: value['authorized'] == true,
        running: value['running'] == true,
        hasHardRules: value['hasHardRules'] != false,
        limitCount: value['limitCount'] as int? ?? 0,
        shieldedCount: value['shieldedCount'] as int? ?? 0,
        openingPauseCount: value['openingPauseCount'] as int? ?? 0,
        taskAppCount: value['taskAppCount'] as int? ?? 0,
        pauseAtMillis: value['pauseAtMillis'] as int? ?? 0,
        taskChangeDelay: value['taskChangeDelay'] as int? ?? 0,
        error: value['error'] as String?,
      );
}

enum AndroidProtection {
  off('Protection is off'),
  needsAccess('Protection needs access'),
  partial('Partial protection'),
  active('Protection is active');

  const AndroidProtection(this.label);
  final String label;
}

class DeviceStatus {
  const DeviceStatus({
    this.usageAccess = false,
    this.overlay = false,
    this.notifications = false,
    this.notificationsInSummary = false,
    bool? focusReminders,
    bool? timerAlerts,
    this.partialProtection = false,
    this.protectionSyncPending = false,
    this.deviceSyncPending = false,
    this.reminderSyncPending = false,
    this.stepPings = true,
    this.weeklyAlerts = true,
    this.usageAlerts = true,
    this.alarmControls = true,
    this.exactAlarms = false,
    this.systemAlarmsAvailable = false,
    this.systemAlarmsAuthorized = false,
    this.running = false,
    this.websiteAccess = false,
    this.quietAccess = false,
    this.quietAvailable = false,
    this.usage = const {},
    this.screenTime = const ScreenTimeStatus(),
  }) : focusReminders = focusReminders ?? notifications,
       timerAlerts = timerAlerts ?? notifications;

  final bool usageAccess;
  final bool overlay;
  final bool notifications;
  final bool notificationsInSummary;
  final bool focusReminders, partialProtection, timerAlerts;
  final bool protectionSyncPending;
  final bool deviceSyncPending,
      reminderSyncPending,
      stepPings,
      alarmControls,
      weeklyAlerts,
      usageAlerts;
  final bool exactAlarms;
  final bool systemAlarmsAvailable, systemAlarmsAuthorized;
  final bool running;
  final bool websiteAccess, quietAccess, quietAvailable;
  final Map<String, int> usage;
  final ScreenTimeStatus screenTime;

  bool taskLockActive(Plan plan, DateTime now, {required bool android}) {
    if (plan.taskLock == null) return false;
    if (android) {
      return plan.protectingAt(now) && plan.taskLock!.apps.isNotEmpty;
    }
    return !protectionSyncPending &&
        screenTime.running &&
        screenTime.taskAppCount > 0 &&
        (screenTime.pauseAtMillis == 0 ||
            screenTime.pauseAtMillis > now.millisecondsSinceEpoch);
  }

  bool hasProtectionAccess(Plan plan) =>
      usageAccess &&
      (!plan.usesHardMode || overlay) &&
      (!plan.usesReminders || focusReminders);

  AndroidProtection protectionFor(Plan plan, DateTime now) {
    if (plan.limits.isEmpty || !plan.protectingAt(now)) {
      return AndroidProtection.off;
    }
    if (!usageAccess) return AndroidProtection.needsAccess;
    if (partialProtection) return AndroidProtection.partial;
    if (!hasProtectionAccess(plan)) return AndroidProtection.needsAccess;
    return running ? AndroidProtection.active : AndroidProtection.off;
  }

  factory DeviceStatus.fromPlatform(Map<Object?, Object?> value) =>
      DeviceStatus(
        usageAccess: value['usageAccess'] == true,
        overlay: value['overlay'] == true,
        notifications: value['notifications'] == true,
        notificationsInSummary: value['notificationsInSummary'] == true,
        focusReminders: value['focusReminders'] as bool?,
        timerAlerts: value['timerAlerts'] as bool?,
        protectionSyncPending: value['protectionSyncPending'] == true,
        deviceSyncPending: value['deviceSyncPending'] == true,
        reminderSyncPending: value['reminderSyncPending'] == true,
        stepPings: value['stepPings'] != false,
        weeklyAlerts: value['weeklyAlerts'] != false,
        usageAlerts: value['usageAlerts'] != false,
        alarmControls: value['alarmControls'] != false,
        partialProtection: value['partialProtection'] == true,
        exactAlarms: value['exactAlarms'] == true,
        systemAlarmsAvailable: value['systemAlarmsAvailable'] == true,
        systemAlarmsAuthorized: value['systemAlarmsAuthorized'] == true,
        running: value['running'] == true,
        websiteAccess: value['websiteAccess'] == true,
        quietAccess: value['quietAccess'] == true,
        quietAvailable: value['quietAvailable'] == true,
        usage: Map<String, int>.from(value['usage'] as Map? ?? {}),
        screenTime: ScreenTimeStatus.fromPlatform(
          value['screenTime'] as Map<Object?, Object?>? ?? const {},
        ),
      );
}

class RecentUsage {
  const RecentUsage({this.days = 0, this.seconds = const {}});

  final int days;
  final Map<String, int> seconds;

  int get averageSeconds => days > 0
      ? seconds.values.fold<int>(0, (sum, value) => sum + value) ~/ days
      : 0;
}

class ProtectionDay {
  const ProtectionDay({
    required this.day,
    required this.blocks,
    required this.budgetObserved,
    required this.hitBudget,
    this.usageSeconds,
  });

  final String day;
  final int blocks;
  final bool budgetObserved, hitBudget;
  final int? usageSeconds;

  factory ProtectionDay.fromPlatform(Map<Object?, Object?> value) =>
      ProtectionDay(
        day: value['day'] as String,
        blocks: value['blocks'] as int? ?? 0,
        budgetObserved: value['budgetObserved'] == true,
        hitBudget: value['hitBudget'] == true,
        usageSeconds: value['usageSeconds'] as int?,
      );
}

class FocousDevice {
  static const _channel = MethodChannel('com.focous/device');

  Future<Plan> load() async =>
      Plan.decode(await _channel.invokeMethod<String>('load'));

  Future<Plan?> save(Plan plan) async {
    final merged = await _channel.invokeMethod<String>('save', plan.encode());
    return merged == null ? null : Plan.decode(merged);
  }

  Future<void> acknowledgeWidget(Plan plan) =>
      _channel.invokeMethod('acknowledgeWidget', plan.encode());

  Future<DeviceStatus> status() async => DeviceStatus.fromPlatform(
    await _channel.invokeMapMethod<Object?, Object?>('status') ?? {},
  );

  Future<List<PhoneApp>> apps() async =>
      (await _channel.invokeListMethod<Object?>('apps') ?? [])
          .map((data) => PhoneApp.fromPlatform(data as Map<Object?, Object?>))
          .toList();

  Future<void> openPermission(String permission) =>
      _channel.invokeMethod('permission', permission);

  Future<RecentUsage> recentUsage(List<String> packages) async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'recentUsage',
      packages,
    );
    return RecentUsage(
      days: (result?['days'] as int?) ?? 0,
      seconds: Map<String, int>.from(result?['seconds'] as Map? ?? {}),
    );
  }

  Future<bool> openScreenTime({
    bool showUsage = false,
    bool showAdvanced = false,
  }) async =>
      await _channel.invokeMethod<bool>(
        'screenTime',
        showAdvanced ? 'advanced' : (showUsage ? true : null),
      ) ??
      false;

  Future<void> openRecentScreenTimeUsage() =>
      _channel.invokeMethod('recentScreenTimeUsage');

  Future<List<ProtectionDay>> protectionStats() async =>
      (await _channel.invokeListMethod<Object?>('protectionStats') ?? [])
          .whereType<Map<Object?, Object?>>()
          .map(ProtectionDay.fromPlatform)
          .toList();

  Future<void> enableScreenTime() => _channel.invokeMethod('enableScreenTime');

  Future<void> toggleScreenTimeProtection() =>
      _channel.invokeMethod('toggleScreenTimeProtection');

  Future<String?> changeWidgetFocusBlock(String blockId) =>
      _channel.invokeMethod<String>('widgetFocusBlock', blockId);

  Future<void> applyWallpaper() => _channel.invokeMethod('wallpaper');

  void onAction(
    Future<void> Function()? listener, {
    Future<void> Function()? onSyncStatus,
  }) {
    _channel.setMethodCallHandler(
      listener == null
          ? null
          : (call) async {
              if (call.method == 'actionReady') {
                await listener();
              } else if (call.method == 'syncStatusChanged') {
                await onSyncStatus?.call();
              }
            },
    );
  }

  Future<String?> takeAction() => _channel.invokeMethod<String>('takeAction');
}
