import 'dart:convert';

import 'package:flutter/services.dart';

part 'protection_plan.dart';

enum FocusMode {
  reminder('Reminder'),
  hard('Hard Mode');

  const FocusMode(this.label);
  final String label;
}

enum WallpaperTheme {
  lime('Lime'),
  ember('Ember'),
  ice('Ice');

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

class Step {
  const Step({
    required this.id,
    required this.title,
    required this.day,
    this.done = false,
    this.started = false,
    this.startedAtMillis,
    this.startMinute,
    this.durationMinutes = 30,
    this.reminder = StepReminder.off,
  });

  final String id, title, day;
  final bool done, started;
  final int? startedAtMillis, startMinute;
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
  }) => Step(
    id: id,
    title: title,
    day: day ?? this.day,
    done: done ?? this.done,
    started: started ?? this.started,
    startedAtMillis: started == false
        ? null
        : startedAtMillis ?? this.startedAtMillis,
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
  const StepSession(this.stepId, this.endMillis);

  final String stepId;
  final int endMillis;

  Duration remaining(DateTime now) {
    final millis = endMillis - now.millisecondsSinceEpoch;
    return Duration(milliseconds: millis < 0 ? 0 : millis);
  }

  Map<String, Object> toJson() => {'stepId': stepId, 'endMillis': endMillis};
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
  });

  final String package;
  final String name;
  final int minutes;
  final int? weekendMinutes;
  final FocusMode? mode;

  int minutesOn(DateTime date) =>
      _isWeekend(date) ? weekendMinutes ?? minutes : minutes;

  Map<String, Object?> toJson() => {
    'package': package,
    'name': name,
    'minutes': minutes,
    'weekendMinutes': weekendMinutes,
    'mode': mode?.name,
  };

  factory Limit.fromJson(Map<String, dynamic> json) => Limit(
    package: json['package'] as String,
    name: json['name'] as String,
    minutes: _budgetMinutes(json['minutes']),
    weekendMinutes: json['weekendMinutes'] == null
        ? null
        : _budgetMinutes(json['weekendMinutes']),
    mode: _appMode(json['mode']),
  );
}

class Plan {
  const Plan({
    this.onboardingComplete = false,
    this.tutorial,
    this.goal = '',
    this.reason = '',
    this.steps = const [],
    this.session,
    this.recoveryStepId,
    this.limits = const [],
    this.mode = FocusMode.reminder,
    this.protect = false,
    this.sharedBudgets = const [],
    this.focusBlocks = const [],
    this.pauseDelaySeconds = 0,
    this.pauseAtMillis,
    this.checkIn = false,
    this.checkInDay = DateTime.sunday,
    this.checkInHour = 19,
    this.checkInMinute = 0,
    this.wallpaperFrequency = 0,
    this.wallpaperTarget = 'lock',
    this.wallpaperTheme = WallpaperTheme.lime,
  });

  final bool onboardingComplete;
  final TutorialProgress? tutorial;
  final String goal;
  final String reason;
  final List<Step> steps;
  final StepSession? session;
  final String? recoveryStepId;
  final List<Limit> limits;
  final FocusMode mode;
  final bool protect;
  final List<SharedBudget> sharedBudgets;
  final List<FocusBlock> focusBlocks;
  final int pauseDelaySeconds;
  final int? pauseAtMillis;
  final bool checkIn;
  final int checkInDay;
  final int checkInHour;
  final int checkInMinute;
  final int wallpaperFrequency;
  final String wallpaperTarget;
  final WallpaperTheme wallpaperTheme;

  Plan copyWith({
    bool? onboardingComplete,
    Object? tutorial = _unchanged,
    String? goal,
    String? reason,
    List<Step>? steps,
    Object? session = _unchanged,
    Object? recoveryStepId = _unchanged,
    List<Limit>? limits,
    FocusMode? mode,
    bool? protect,
    List<SharedBudget>? sharedBudgets,
    List<FocusBlock>? focusBlocks,
    int? pauseDelaySeconds,
    Object? pauseAtMillis = _unchanged,
    bool? checkIn,
    int? checkInDay,
    int? checkInHour,
    int? checkInMinute,
    int? wallpaperFrequency,
    String? wallpaperTarget,
    WallpaperTheme? wallpaperTheme,
  }) => Plan(
    onboardingComplete: onboardingComplete ?? this.onboardingComplete,
    tutorial: identical(tutorial, _unchanged)
        ? this.tutorial
        : tutorial as TutorialProgress?,
    goal: goal ?? this.goal,
    reason: reason ?? this.reason,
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
    pauseDelaySeconds: pauseDelaySeconds ?? this.pauseDelaySeconds,
    pauseAtMillis: identical(pauseAtMillis, _unchanged)
        ? this.pauseAtMillis
        : pauseAtMillis as int?,
    checkIn: checkIn ?? this.checkIn,
    checkInDay: checkInDay ?? this.checkInDay,
    checkInHour: checkInHour ?? this.checkInHour,
    checkInMinute: checkInMinute ?? this.checkInMinute,
    wallpaperFrequency: wallpaperFrequency ?? this.wallpaperFrequency,
    wallpaperTarget: wallpaperTarget ?? this.wallpaperTarget,
    wallpaperTheme: wallpaperTheme ?? this.wallpaperTheme,
  );

  bool protectingAt(DateTime now) =>
      protect &&
      (pauseAtMillis == null || now.millisecondsSinceEpoch < pauseAtMillis!);

  bool get usesHardMode =>
      limits.any((limit) => (limit.mode ?? mode) == FocusMode.hard) ||
      focusBlocks.any((block) => block.apps.isNotEmpty);

  bool get usesReminders =>
      limits.any((limit) => (limit.mode ?? mode) == FocusMode.reminder);

  Plan withAppLimits(List<Limit> updated) {
    final apps = updated.map((limit) => limit.package).toSet();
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
    );
  }

  Step? nextStep(DateTime now, {bool dueOnly = false}) {
    final candidates =
        steps
            .where(
              (step) =>
                  !step.done &&
                  (dueOnly
                      ? step.isDue(now)
                      : step.day.compareTo(dayKey(now)) <= 0),
            )
            .toList()
          ..sort((a, b) => a.compareSchedule(b));
    return candidates.firstOrNull;
  }

  Step? focusStep(DateTime now) {
    final recovery = steps
        .where(
          (step) => step.id == recoveryStepId && !step.done && step.isDue(now),
        )
        .firstOrNull;
    if (recovery != null) return recovery;
    Step? nextDue;
    Step? latestStarted;
    var latestStart = -1;
    for (final step in steps) {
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

  List<Step> stepsForWeek(DateTime date) {
    final monday = mondayOf(date);
    final first = dayKey(monday);
    final end = dayKey(calendarDay(monday, 7));
    return steps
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
    'steps': steps.map((step) => step.toJson()).toList(),
    'session': session?.toJson(),
    'recoveryStepId': recoveryStepId,
    'limits': limits.map((limit) => limit.toJson()).toList(),
    'mode': mode.name,
    'protect': protect,
    'sharedBudgets': sharedBudgets.map((group) => group.toJson()).toList(),
    'focusBlocks': focusBlocks.map((block) => block.toJson()).toList(),
    'pauseDelaySeconds': pauseDelaySeconds,
    'pauseAtMillis': pauseAtMillis,
    'checkIn': checkIn,
    'checkInDay': checkInDay,
    'checkInHour': checkInHour,
    'checkInMinute': checkInMinute,
    'wallpaperFrequency': wallpaperFrequency,
    'wallpaperTarget': wallpaperTarget,
    'wallpaperTheme': wallpaperTheme.name,
  });

  factory Plan.decode(String? text) {
    if (text == null || text.isEmpty) return const Plan();
    final json = jsonDecode(text) as Map<String, dynamic>;
    final session = json['session'] as Map<String, dynamic>?;
    final tutorial = json['tutorial'] as Map<String, dynamic>?;
    return Plan(
      onboardingComplete: json['onboardingComplete'] as bool? ?? true,
      tutorial: tutorial == null ? null : TutorialProgress.fromJson(tutorial),
      goal: json['goal'] as String? ?? '',
      reason: json['reason'] as String? ?? '',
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
            ),
      mode: json['mode'] == 'hard' ? FocusMode.hard : FocusMode.reminder,
      protect: json['protect'] == true,
      sharedBudgets: (json['sharedBudgets'] as List? ?? [])
          .map((item) => SharedBudget.fromJson(item as Map<String, dynamic>))
          .toList(),
      focusBlocks: (json['focusBlocks'] as List? ?? [])
          .map((item) => FocusBlock.fromJson(item as Map<String, dynamic>))
          .toList(),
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
      wallpaperFrequency: (json['wallpaperFrequency'] as int? ?? 0).clamp(0, 2),
      wallpaperTarget: json['wallpaperTarget'] as String? ?? 'lock',
      wallpaperTheme:
          WallpaperTheme.values
              .where((theme) => theme.name == json['wallpaperTheme'])
              .firstOrNull ??
          WallpaperTheme.lime,
    );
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
    this.error,
  });

  final bool available, authorized, running, hasHardRules;
  final int limitCount, shieldedCount;
  final String? error;

  factory ScreenTimeStatus.fromPlatform(Map<Object?, Object?> value) =>
      ScreenTimeStatus(
        available: value['available'] == true,
        authorized: value['authorized'] == true,
        running: value['running'] == true,
        hasHardRules: value['hasHardRules'] != false,
        limitCount: value['limitCount'] as int? ?? 0,
        shieldedCount: value['shieldedCount'] as int? ?? 0,
        error: value['error'] as String?,
      );
}

class DeviceStatus {
  const DeviceStatus({
    this.usageAccess = false,
    this.overlay = false,
    this.notifications = false,
    this.exactAlarms = false,
    this.running = false,
    this.usage = const {},
    this.screenTime = const ScreenTimeStatus(),
  });

  final bool usageAccess;
  final bool overlay;
  final bool notifications;
  final bool exactAlarms;
  final bool running;
  final Map<String, int> usage;
  final ScreenTimeStatus screenTime;

  factory DeviceStatus.fromPlatform(Map<Object?, Object?> value) =>
      DeviceStatus(
        usageAccess: value['usageAccess'] == true,
        overlay: value['overlay'] == true,
        notifications: value['notifications'] == true,
        exactAlarms: value['exactAlarms'] == true,
        running: value['running'] == true,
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

class FocousDevice {
  static const _channel = MethodChannel('com.focous/device');

  Future<Plan> load() async =>
      Plan.decode(await _channel.invokeMethod<String>('load'));

  Future<void> save(Plan plan) => _channel.invokeMethod('save', plan.encode());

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

  Future<bool> openScreenTime() async =>
      await _channel.invokeMethod<bool>('screenTime') ?? false;

  Future<void> applyWallpaper() => _channel.invokeMethod('wallpaper');

  void onAction(Future<void> Function()? listener) {
    _channel.setMethodCallHandler(
      listener == null
          ? null
          : (call) async {
              if (call.method == 'actionReady') await listener();
            },
    );
  }

  Future<String?> takeAction() => _channel.invokeMethod<String>('takeAction');
}
