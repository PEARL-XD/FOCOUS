import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart' hide Step;
import 'package:flutter/services.dart';

import 'onboarding.dart';
import 'plan.dart';
import 'views.dart';

void main() => runApp(const FocousApp());

class FocousApp extends StatelessWidget {
  const FocousApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'FOCOUS',
    restorationScopeId: 'focous',
    debugShowCheckedModeBanner: false,
    theme: buildTheme(),
    builder: (_, child) =>
        AnnotatedRegion<SystemUiOverlayStyle>(value: systemBars, child: child!),
    home: const FocousHome(),
  );
}

class FocousHome extends StatefulWidget {
  const FocousHome({super.key, this.android});

  final bool? android;

  @override
  State<FocousHome> createState() => _FocousHomeState();
}

class _FocousHomeState extends State<FocousHome>
    with WidgetsBindingObserver, RestorationMixin {
  final _device = FocousDevice();
  Plan _plan = const Plan();
  DeviceStatus _status = const DeviceStatus();
  bool _changingScreenTimeProtection = false;
  Future<void> _writes = Future.value();
  bool _loading = true;
  bool _loadFailed = false;
  bool _setupOpen = false;
  // Changing the wallpaper can recreate the Android activity when the
  // system palette changes. Return to the tab the user was working on.
  final _selectedTab = RestorableInt(0);
  int get _tab => _selectedTab.value;
  set _tab(int index) => _selectedTab.value = index;

  @override
  String get restorationId => 'home';

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(_selectedTab, 'tab');
  }

  DateTime _selectedDay = calendarDay(DateTime.now());
  Timer? _clock;
  Duration _remaining = Duration.zero;
  bool _drainingActions = false;
  bool _actionRequested = false;
  int _protectionTick = 0;
  String? _carryDay;

  Step? get _sessionStep => _plan.steps
      .where((step) => step.id == _plan.session?.stepId && !step.done)
      .firstOrNull;

  bool get _android => widget.android ?? Platform.isAndroid;
  bool get _supportsTutorial => _android || _status.screenTime.available;

  Step? get _tutorialStep => _plan.steps
      .where((step) => step.id == _plan.tutorial?.stepId && !step.done)
      .firstOrNull;

  TutorialStage? get _tutorialStage {
    if (!_supportsTutorial) return null;
    final stage = _plan.tutorial?.stage;
    if (stage == TutorialStage.startTimer && _tutorialStep == null) {
      return TutorialStage.addStep;
    }
    return stage;
  }

  Future<void> _startTutorial() async {
    setState(() => _tab = 0);
    await _update(
      _plan.copyWith(tutorial: const TutorialProgress(TutorialStage.addStep)),
    );
  }

  Future<void> _closeTutorial() => _update(_plan.copyWith(tutorial: null));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _device.onAction(() async {
      if (mounted && !_loading) await _resumePlan();
    }, onSyncStatus: _refresh);
    _load();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      _carryOnNewDay();
      if (_plan.session != null) _updateTimer(live: true);
      final focusPage = _tab == 2;
      final wallpaperPage = _tab == 3;
      if (focusPage || wallpaperPage || _tab == 0) {
        final now = DateTime.now();
        final countingDown =
            (_android &&
                _plan.pauseAtMillis != null &&
                _plan.protectingAt(now)) ||
            (!_android &&
                _status.screenTime.pauseAtMillis >
                    now.millisecondsSinceEpoch) ||
            (_android &&
                focusPage &&
                (_plan.quickFocus?.isActive(now) ?? false));
        final tick =
            now.millisecondsSinceEpoch ~/ (countingDown ? 1000 : 60000);
        if (tick != _protectionTick) setState(() => _protectionTick = tick);
      }
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    _selectedTab.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _device.onAction(null);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_loading) {
      unawaited(_resumePlan());
    }
  }

  Future<void> _load() async {
    try {
      final plan = await _device.load();
      if (!mounted) return;
      setState(() {
        _plan = plan;
        _loading = false;
        _loadFailed = false;
      });
      await _acknowledgeWidget(plan);
      if (!mounted) return;
      _carryOnNewDay();
      _updateTimer();
      await _refresh(checkAction: true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadFailed = true;
        });
      }
    }
  }

  Future<void> _refresh({bool checkAction = false}) async {
    try {
      final status = await _device.status();
      if (!mounted) return;
      setState(() => _status = status);
    } catch (_) {
      if (mounted) _notice('Could not refresh device controls. Try again.');
    }
    if (!mounted || !checkAction) return;
    try {
      await _drainActions();
    } on PlatformException {
      if (mounted) _notice('Could not open your reminder. Try again.');
    } on MissingPluginException {
      // Older builds may have no native reminder inbox.
    }
  }

  // A second tap can arrive while a quote or timer confirmation is still open.
  // Leave that action in the native inbox until its predecessor is complete.
  Future<void> _drainActions() async {
    _actionRequested = true;
    if (_drainingActions || !_plan.onboardingComplete) return;
    _drainingActions = true;
    try {
      while (mounted) {
        _actionRequested = false;
        final action = await _device.takeAction();
        if (!mounted) return;
        if (action == null) {
          if (_actionRequested) continue;
          break;
        }
        switch (action) {
          case 'focus':
            setState(() => _tab = 2);
          case 'today':
            setState(() => _tab = 0);
          case 'week':
            setState(() => _tab = 1);
            await _review();
          case 'start':
            setState(() => _tab = 0);
            await _beginSession(quick: true);
          case final String command when command.startsWith('widgetFocus:'):
            await _focusBlockFromWidget(
              command.substring('widgetFocus:'.length),
            );
          case final String command when command.contains(':'):
            await _stepAction(command);
        }
      }
    } finally {
      _drainingActions = false;
    }
  }

  Future<void> _focusBlockFromWidget(String blockId) async {
    setState(() => _tab = 2);
    try {
      final change = await _device.changeWidgetFocusBlock(blockId);
      if (!mounted) return;
      if (change == 'manage') {
        await _openScreenTime(showAdvanced: true);
      } else {
        await _refresh();
        if (!mounted) return;
        if (change == 'started') _notice('25-minute focus block started.');
        if (change == 'ended') _notice('Focus block ended.');
      }
    } on PlatformException catch (error) {
      if (mounted) {
        _notice(error.message ?? 'Could not change the focus block.');
      }
    }
  }

  Future<void> _openScreenTime({
    bool showUsage = false,
    bool showAdvanced = false,
  }) async {
    try {
      final savedLimit = await _device.openScreenTime(
        showUsage: showUsage,
        showAdvanced: showAdvanced,
      );
      if (!mounted) return;
      if (savedLimit && _tutorialStage == TutorialStage.appLimit) {
        await _update(
          _plan.copyWith(tutorial: const TutorialProgress(TutorialStage.done)),
        );
      } else {
        await _refresh();
      }
    } on PlatformException catch (error) {
      if (mounted) _notice(error.message ?? 'Could not open Screen Time.');
    }
  }

  Future<void> _openRecentScreenTimeUsage() async {
    try {
      await _device.openRecentScreenTimeUsage();
    } on PlatformException catch (error) {
      if (mounted) _notice(error.message ?? 'Could not open the usage report.');
    }
  }

  void _notice(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<Plan?> _persist(Plan updated) {
    final pending = _writes.then((_) => _device.save(updated));
    _writes = pending.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return pending;
  }

  Future<void> _acknowledgeWidget(Plan plan) async {
    try {
      await _device.acknowledgeWidget(plan);
    } on PlatformException {
      // The pending completion remains durable for the next reconciliation.
    } on MissingPluginException {
      // Older native adapters do not have widget completions.
    }
  }

  Future<void> _resumePlan() async {
    final queued = _writes;
    await queued;
    if (!mounted) return;
    final before = _plan;
    try {
      final saved = await _device.load();
      if (!mounted) return;
      if (identical(_writes, queued) && identical(_plan, before)) {
        if (saved.encode() != before.encode()) {
          setState(() {
            _plan = saved;
            _remaining =
                saved.session?.remaining(DateTime.now()) ?? Duration.zero;
          });
        }
        await _acknowledgeWidget(saved);
      }
    } on PlatformException catch (error) {
      if (mounted) _notice(error.message ?? 'Could not load widget changes.');
    }
    if (!mounted) return;
    _carryOnNewDay();
    if (_plan.session != null) _updateTimer();
    await _refresh(checkAction: true);
  }

  Future<void> _finishSetup(Plan updated) async {
    final merged = await _persist(updated);
    if (!mounted) return;
    setState(() {
      _plan = merged ?? updated;
      _setupOpen = false;
      _tab = 0;
    });
    if (merged != null) await _acknowledgeWidget(merged);
    if (!mounted) return;
    await _refresh(checkAction: true);
  }

  Future<void> _update(Plan updated) async {
    final now = DateTime.now();
    updated = updated.extendSeries(now, visibleDay: _selectedDay);
    if (updated.autoCarryForward) {
      updated = updated.carryMissedSteps(now, allGoals: true);
    }
    final previous = _plan;
    final session = updated.session;
    final valid =
        session == null ||
        updated.steps.any((step) => step.id == session.stepId && !step.done);
    final recoveryId = updated.recoveryStepId;
    final ended =
        previous.session != session ||
        !valid ||
        previous.session?.remaining(now) == Duration.zero;
    final record = ended ? previous.recordSession(now) : null;
    final recovery = updated.steps.any(
      (step) => step.id == recoveryId && !step.done && step.isDue(now),
    );
    final next = updated.copyWith(
      session: valid ? session : null,
      recoveryStepId: recovery ? recoveryId : null,
      focusHistory: [...updated.focusHistory, ?record],
      taskLock: updated.lockedStep == null ? null : updated.taskLock,
    );
    setState(() {
      _plan = next;
      _remaining = next.session?.remaining(DateTime.now()) ?? Duration.zero;
    });
    try {
      final merged = await _persist(next);
      if (mounted && identical(_plan, next)) {
        if (merged != null) {
          setState(() {
            _plan = merged;
            _remaining =
                merged.session?.remaining(DateTime.now()) ?? Duration.zero;
          });
          await _acknowledgeWidget(merged);
        }
        if (mounted) await _refresh();
      }
    } catch (_) {
      if (mounted) {
        if (identical(_plan, next)) {
          setState(() {
            _plan = previous;
            _remaining =
                previous.session?.remaining(DateTime.now()) ?? Duration.zero;
          });
        }
        _notice('Could not save to this device. Try the change again.');
      }
    }
  }

  void _carryOnNewDay() {
    if (_loading) return;
    final now = DateTime.now();
    final today = dayKey(now);
    if (today == _carryDay) return;
    _carryDay = today;
    var updated = _plan.extendSeries(now, visibleDay: _selectedDay);
    if (updated.autoCarryForward) {
      updated = updated.carryMissedSteps(now, allGoals: true);
    }
    if (!identical(updated, _plan)) unawaited(_update(updated));
  }

  void _selectDay(DateTime day) {
    setState(() => _selectedDay = day);
    final updated = _plan.extendSeries(DateTime.now(), visibleDay: day);
    if (!identical(updated, _plan)) unawaited(_update(updated));
  }

  Future<void> _editGoal() async {
    final values = await showDialog<(String, String)>(
      context: context,
      builder: (_) => GoalDialog(goal: _plan.goal, reason: _plan.reason),
    );
    if (values != null && mounted) {
      await _update(_plan.copyWith(goal: values.$1, reason: values.$2));
    }
  }

  Future<void> _manageGoals() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => GoalsSheet(plan: _plan),
    );
    if (choice == null || !mounted) return;
    if (choice == 'new') {
      final values = await showDialog<(String, String)>(
        context: context,
        builder: (_) => const GoalDialog(goal: '', reason: ''),
      );
      if (values == null || !mounted) return;
      await _activateGoal(
        GoalPlan(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          title: values.$1,
          reason: values.$2,
        ),
      );
    } else if (choice == 'archive') {
      final goalId = _plan.goalId;
      final locked = _plan.lockedStep;
      if (locked != null && _plan.steps.any((step) => step.id == locked.id)) {
        final allowArchive = await _confirmRuleChange(
          task: true,
          consequence: 'Archiving this goal will end its task lock.',
        );
        if (!allowArchive ||
            !mounted ||
            _plan.goalId != goalId ||
            _plan.lockedStep?.id != locked.id) {
          return;
        }
      }
      final next =
          _plan.savedGoals.where((goal) => !goal.archived).firstOrNull ??
          GoalPlan(
            id: DateTime.now().microsecondsSinceEpoch.toString(),
            title: '',
          );
      await _activateGoal(next, archiveCurrent: true);
    } else {
      final goal = _plan.savedGoals
          .where((goal) => goal.id == choice)
          .firstOrNull;
      if (goal != null) await _activateGoal(goal);
    }
  }

  Future<void> _activateGoal(
    GoalPlan goal, {
    bool archiveCurrent = false,
  }) async {
    final running = _plan.session;
    if (goal.id != _plan.goalId &&
        running != null &&
        running.remaining(DateTime.now()) > Duration.zero) {
      final current = _plan;
      final confirmed = await _confirmTimerChange(running);
      if (!confirmed || !mounted || !identical(_plan, current)) return;
    }
    setState(() {
      _tab = 0;
      _selectedDay = calendarDay(DateTime.now());
    });
    await _update(_plan.activateGoal(goal, archiveCurrent: archiveCurrent));
  }

  Future<bool?> _seriesScope(Step step, {required bool removing}) async {
    if (_plan.seriesFor(step) == null) return false;
    return showDialog<bool>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(removing ? 'Remove repeating step' : 'Edit repeating step'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Only this step'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, true),
            child: Text(removing ? 'Entire series' : 'Series from today'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }

  Future<void> _editStep([Step? step, bool smaller = false]) async {
    final goalId = _plan.goalId;
    final entire = step == null || smaller
        ? false
        : await _seriesScope(step, removing: false);
    if (entire == null || !mounted || _plan.goalId != goalId) return;
    final series = entire ? _plan.seriesFor(step) : null;
    if (entire && series == null) return;
    final source = series?.template ?? step;
    final values = await showDialog<StepDraft>(
      context: context,
      builder: (_) => StepDialog(
        step: source,
        series: series,
        day: smaller
            ? calendarDay(DateTime.now())
            : source != null
            ? DateTime.parse(source.day)
            : _tab == 1
            ? _selectedDay
            : calendarDay(DateTime.now()),
        smaller: smaller,
        android: _android,
        device: _device,
        status: _status,
      ),
    );
    if (values == null || !mounted || goalId != _plan.goalId) return;
    if (step != null && !_plan.steps.any((row) => row.id == step.id)) return;
    final day = dayKey(values.day);
    final id = source?.id ?? DateTime.now().microsecondsSinceEpoch.toString();
    if (values.repeat != StepRepeat.once) {
      final updated = StepSeries(
        goalId: goalId,
        template: Step(
          id: id,
          title: values.title,
          day: day,
          startMinute: values.startMinute,
          durationMinutes: values.durationMinutes,
          reminder: values.reminder,
          habitId: values.trackHabit ? id : null,
        ),
        repeat: values.repeat,
        until: values.repeatUntil == null ? null : dayKey(values.repeatUntil!),
      );
      if (series != null) {
        final locked = _plan.lockedStep;
        final edited = _plan.editSeries(series, updated, DateTime.now());
        if (locked != null && edited.lockedStep == null) {
          final allowed = await _confirmRuleChange(
            task: true,
            consequence:
                'This schedule removes the locked step and ends its task lock.',
          );
          if (!allowed ||
              !mounted ||
              goalId != _plan.goalId ||
              _plan.lockedStep?.id != locked.id) {
            return;
          }
        }
        await _update(_plan.editSeries(series, updated, DateTime.now()));
      } else {
        await _update(
          _plan.copyWith(
            series: [..._plan.series, updated],
            tutorial: _tutorialStage == TutorialStage.addStep
                ? TutorialProgress(TutorialStage.startTimer, stepId: id)
                : _plan.tutorial,
          ),
        );
      }
      return;
    }
    final keepStarted =
        step != null &&
        !smaller &&
        day == step.day &&
        values.startMinute == step.startMinute;
    final habitId = step?.habitId ?? (values.trackHabit ? id : null);
    final moved = step?.reschedule(day, DateTime.now());
    final updated = Step(
      id: id,
      title: values.title,
      day: day,
      done: step?.done ?? false,
      completedAtMillis: step?.completedAtMillis,
      completedDay: step?.completedDay,
      habitId: habitId,
      habitDay: step?.habitDay ?? (habitId == null ? null : day),
      timesMoved: moved?.timesMoved ?? 0,
      moveDays: moved?.moveDays ?? const [],
      started: keepStarted && step.started,
      startedAtMillis: keepStarted ? step.startedAtMillis : null,
      startMinute: values.startMinute,
      durationMinutes: values.durationMinutes,
      reminder: values.reminder,
    );
    final steps = _plan.steps.where((item) => item.id != updated.id).toList();
    final reset = _plan.session?.stepId == step?.id && !keepStarted;
    final tutorial = step == null && _tutorialStage == TutorialStage.addStep
        ? TutorialProgress(TutorialStage.startTimer, stepId: updated.id)
        : _plan.tutorial;
    await _update(
      _plan.copyWith(
        steps: [...steps, updated],
        session: reset ? null : _plan.session,
        recoveryStepId: smaller && !updated.done
            ? updated.id
            : _plan.recoveryStepId,
        tutorial: tutorial,
      ),
    );
  }

  GoalPlan? _otherGoalFor(String id) => _plan.savedGoals
      .where(
        (goal) => !goal.archived && goal.steps.any((step) => step.id == id),
      )
      .firstOrNull;

  Future<void> _toggle(Step step) async {
    // A widget can complete a step in another goal. Do not switch goals or
    // interrupt the current session just to update that step.
    final owner = _otherGoalFor(step.id);
    final rows = owner?.steps ?? _plan.steps;
    final current = rows.where((item) => item.id == step.id).firstOrNull;
    if (current == null || current.done != step.done) return;
    final changed = current.copyWith(
      done: !current.done,
      started: false,
      completedAtMillis: DateTime.now().millisecondsSinceEpoch,
    );
    final steps = [
      for (final row in rows)
        if (row.id == step.id) changed else row,
    ];
    await _update(
      owner == null
          ? _plan.copyWith(steps: steps)
          : _plan.copyWith(
              savedGoals: [
                for (final goal in _plan.savedGoals)
                  if (goal.id == owner.id)
                    GoalPlan(
                      id: goal.id,
                      title: goal.title,
                      reason: goal.reason,
                      steps: steps,
                    )
                  else
                    goal,
              ],
            ),
    );
  }

  Future<void> _move(Step step) async {
    final day = await showDatePicker(
      context: context,
      firstDate: calendarDay(DateTime.now()),
      initialDate: calendarDay(DateTime.now()),
      lastDate: calendarDay(DateTime.now(), 365),
    );
    if (day == null || !mounted) return;
    await _update(
      _plan.copyWith(
        session: _plan.session?.stepId == step.id && dayKey(day) != step.day
            ? null
            : _plan.session,
        steps: _plan.steps
            .map(
              (item) => item.id == step.id
                  ? item.reschedule(dayKey(day), DateTime.now())
                  : item,
            )
            .toList(),
      ),
    );
  }

  Future<void> _openStep(Step step) async {
    final otherGoal = _otherGoalFor(step.id);
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  step.title,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (!step.done)
                ListTile(
                  leading: const Icon(Icons.play_arrow),
                  title: Text('Start ${minuteLabel(step.durationMinutes)}'),
                  onTap: () => Navigator.pop(context, 'start'),
                ),
              for (final item in [
                (
                  step.done ? 'Mark incomplete' : 'Mark done',
                  Icons.check_circle_outline,
                  'done',
                ),
                if (otherGoal == null) ...[
                  if (!step.done) ...[
                    ('Make it smaller', Icons.unfold_less, 'smaller'),
                    ('Move to another day', Icons.event_outlined, 'move'),
                  ],
                  ('Edit step', Icons.edit_outlined, 'edit'),
                  ('Remove step', Icons.delete_outline, 'remove'),
                ] else
                  ('Open ${otherGoal.title}', Icons.arrow_forward, 'goal'),
              ])
                ListTile(
                  leading: Icon(item.$2),
                  title: Text(item.$1),
                  onTap: () => Navigator.pop(context, item.$3),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'goal':
        final owner = _otherGoalFor(step.id);
        if (owner != null) await _openGoalForStep(owner, step.id);
      case 'start':
        await _beginSession(selected: step);
      case 'done':
        await _toggle(step);
      case 'smaller':
        await _editStep(step, true);
      case 'move':
        await _move(step);
      case 'edit':
        await _editStep(step);
      case 'remove':
        final goalId = _plan.goalId;
        final entire = await _seriesScope(step, removing: true);
        if (entire == null || !mounted || goalId != _plan.goalId) return;
        final confirm = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(
              entire ? 'Remove the entire series?' : 'Remove this step?',
            ),
            content: Text(
              entire
                  ? 'This removes every occurrence of “${step.title}”, including completed entries and habit streaks. Future reminders will stop.'
                  : step.title,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Keep'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Remove'),
              ),
            ],
          ),
        );
        if (confirm == true && mounted && goalId == _plan.goalId) {
          final locked = _plan.lockedStep;
          if (locked != null &&
              _plan.removeStep(step, entireSeries: entire).lockedStep == null) {
            final allowRemoval = await _confirmRuleChange(
              task: true,
              consequence: 'Removing this step will end its task lock.',
            );
            if (!allowRemoval ||
                !mounted ||
                _plan.lockedStep?.id != locked.id ||
                goalId != _plan.goalId) {
              return;
            }
          }
          await _update(_plan.removeStep(step, entireSeries: entire));
        }
    }
  }

  Future<void> _weekTemplates() async {
    final week = _plan.stepsForWeek(_selectedDay);
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) =>
          TemplatesSheet(templates: _plan.templates, canSave: week.isNotEmpty),
    );
    if (action == null || !mounted) return;
    if (action == 'save') {
      final name = await showDialog<String>(
        context: context,
        builder: (_) => const TemplateNameDialog(),
      );
      if (name == null || !mounted) return;
      await _update(
        _plan.copyWith(
          templates: [
            ..._plan.templates,
            WeekTemplate(
              id: DateTime.now().microsecondsSinceEpoch.toString(),
              name: name,
              monday: dayKey(mondayOf(_selectedDay)),
              steps: week,
            ),
          ],
        ),
      );
    } else if (action.startsWith('remove:')) {
      await _update(
        _plan.copyWith(
          templates: _plan.templates
              .where((template) => 'remove:${template.id}' != action)
              .toList(),
        ),
      );
    } else {
      final template = _plan.templates
          .where((template) => template.id == action)
          .firstOrNull;
      if (template == null) return;
      final steps = template
          .apply(_selectedDay, DateTime.now().microsecondsSinceEpoch.toString())
          .where(
            (step) => !_plan.steps.any(
              (existing) =>
                  existing.day == step.day &&
                  existing.title == step.title &&
                  existing.startMinute == step.startMinute,
            ),
          )
          .toList();
      await _update(_plan.copyWith(steps: [..._plan.steps, ...steps]));
      if (mounted) {
        _notice(
          steps.isEmpty
              ? 'Those steps are already in this week.'
              : '${steps.length} ${steps.length == 1 ? 'step' : 'steps'} added.',
        );
      }
    }
  }

  Future<void> _review() async {
    final now = DateTime.now();
    final thisWeek = _plan.stepsForWeek(now, allGoals: true);
    final titles = <String, String>{
      if (_plan.savedGoals.any((g) => !g.archived)) ...{
        for (final step in _plan.steps) step.id: _plan.goal,
        for (final goal in _plan.savedGoals.where((g) => !g.archived))
          for (final step in goal.steps) step.id: goal.title,
      },
    };
    final due =
        _plan.activeSteps
            .where((step) => !step.done && step.isDue(now))
            .toList()
          ..sort((a, b) => a.compareSchedule(b));
    final selected = await showModalBottomSheet<({String action, Step? step})>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => ReviewSheet(
        completed: thisWeek.where((step) => step.done).length,
        total: thisWeek.length,
        goalTitles: titles,
        laterToday: _plan.activeSteps
            .where((s) => !s.done && s.day == dayKey(now) && !s.isDue(now))
            .length,
        due: due,
        canCarry: due.any(
          (step) => _plan.canCarry(step, now, includeToday: true),
        ),
      ),
    );
    if (selected == null || !mounted) return;
    final step = selected.step;
    switch (selected.action) {
      case 'carry':
        final updated = _plan.carryMissedSteps(
          DateTime.now(),
          toTomorrow: true,
          allGoals: true,
        );
        if (!identical(updated, _plan)) await _update(updated);
      case 'start' when step != null:
        await _beginSession(selected: step, quick: true);
      case 'smaller' when step != null:
        final owner = _otherGoalFor(step.id);
        if (owner != null) {
          await _activateGoal(owner);
          if (!mounted || _plan.goalId != owner.id) return;
        }
        final current = _plan.steps
            .where((row) => row.id == step.id && !row.done)
            .firstOrNull;
        if (current != null) await _editStep(current, true);
      case 'open' when step != null:
        await _openStep(step);
    }
  }

  Future<void> _showProgress() async {
    final usage = _android && _status.usageAccess && _plan.limits.isNotEmpty
        ? _device.recentUsage(
            _plan.limits.map((limit) => limit.package).toList(),
          )
        : null;
    final showScreenTimeUsage =
        !_android &&
        Platform.isIOS &&
        _status.screenTime.authorized &&
        _status.screenTime.limitCount > 0;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => ProgressSheet(
        plan: _plan,
        usage: usage,
        showScreenTimeUsage: showScreenTimeUsage,
      ),
    );
  }

  Future<void> _showProtectionStats() async {
    final history = _device.protectionStats();
    final showUsage = !_android && _status.screenTime.available;
    final compare = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => ProtectionStatsSheet(
        history: history,
        android: _android,
        showUsage: showUsage,
      ),
    );
    if (mounted && compare == true) await _openScreenTime(showUsage: true);
  }

  Future<void> _openGoalForStep(GoalPlan goal, String id) async {
    await _activateGoal(goal);
    if (!mounted || _plan.goalId != goal.id) return;
    final step = _plan.steps
        .where((row) => row.id == id && !row.done)
        .firstOrNull;
    if (step != null) await _openStep(step);
  }

  Future<void> _stepAction(String command) async {
    final parts = command.split(':');
    if (parts.length != 2 || !_plan.onboardingComplete) return;
    // Looking at a notification, including Later or Dismiss, is read-only.
    final step = _plan.activeSteps
        .where((item) => item.id == parts[1])
        .firstOrNull;
    if (step == null || step.done) return;
    if (parts.first == 'widgetDone') {
      await _toggle(step);
      return;
    }
    if (parts.first == 'reviewShieldStep') {
      final now = DateTime.now();
      setState(() => _tab = 0);
      if (!step.isDue(now)) return;
      final start = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(step.title),
          content: const Text('Ready to give this step five minutes?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Not now'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Start 5 minutes'),
            ),
          ],
        ),
      );
      final current = _plan.activeSteps
          .where((item) => item.id == step.id)
          .firstOrNull;
      if (start == true &&
          mounted &&
          current != null &&
          current.isDue(DateTime.now())) {
        await _beginSession(selected: current, quick: true);
      }
      return;
    }
    if (parts.first == 'focusStep') {
      final now = DateTime.now();
      if ((_plan.focusStep(now) ?? _plan.nextStep(now))?.id != step.id &&
          _plan.lockedStep?.id != step.id) {
        setState(() => _tab = 0);
        _notice('Your next step has changed.');
        return;
      }
      await _beginSession(selected: step, quick: true);
      return;
    }
    if (parts.first == 'quickStep' || parts.first == 'widgetStart') {
      if (parts.first == 'widgetStart' && !step.isDue(DateTime.now())) return;
      await _beginSession(selected: step, quick: true);
      return;
    }
    if (step.started) return;
    switch (parts.first) {
      case 'startStep':
        await _beginSession(selected: step);
      case 'viewStep':
        await _openStep(step);
      case 'promptStep':
      case 'hardQuote':
        final reason =
            (_plan.savedGoals
                        .where(
                          (goal) =>
                              !goal.archived &&
                              goal.steps.any((s) => s.id == step.id),
                        )
                        .firstOrNull
                        ?.reason ??
                    _plan.reason)
                .trim();
        final start = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => StepQuoteDialog(
            step: step,
            hard: parts.first == 'hardQuote',
            motivation: reason.isEmpty ? _plan.motivationPrompt : reason,
          ),
        );
        if (start == true && mounted) await _beginSession(selected: step);
    }
  }

  bool _showRunningTimer() {
    final session = _plan.session;
    if (session == null || _sessionStep == null) return false;
    final remaining = session.remaining(DateTime.now());
    if (remaining == Duration.zero) return false;
    setState(() {
      _tab = 0;
      _remaining = remaining;
    });
    _notice('Your timer is still running. You can keep going.');
    return true;
  }

  Future<bool> _confirmTimerChange(
    StepSession running, {
    String? nextTitle,
  }) async {
    final action = nextTitle == null ? 'Switch goals' : 'Switch timers';
    final change = nextTitle == null
        ? 'Switching goals'
        : 'Starting “$nextTitle”';
    final replace = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('$action?'),
        content: Text(
          '$change will end the timer for “${_sessionStep?.title ?? 'your current step'}” and save your progress.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep timer'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return mounted &&
        replace == true &&
        _plan.session?.startMillis == running.startMillis &&
        _plan.session?.stepId == running.stepId &&
        _plan.session?.endMillis == running.endMillis;
  }

  Future<void> _beginSession({
    Step? selected,
    bool quick = false,
    bool fromToday = false,
  }) async {
    // Keep a running session intact on repeated taps. An explicit request for
    // another step (including Start 5 min) goes through the switch prompt.
    if (quick &&
        (selected == null || selected.id == _plan.session?.stepId) &&
        _showRunningTimer()) {
      return;
    }
    var now = DateTime.now();
    final candidate = selected ?? _plan.focusStep(now) ?? _plan.nextStep(now);
    if (candidate == null) {
      await _editStep();
      return;
    }
    final running = _plan.session;
    if (running != null &&
        running.stepId != candidate.id &&
        running.remaining(now) > Duration.zero) {
      final confirmed = await _confirmTimerChange(
        running,
        nextTitle: candidate.title,
      );
      if (!confirmed || !mounted) return;
      now = DateTime.now();
    }
    // Switch and start in a single save, after validating the requested action.
    final owner = _otherGoalFor(candidate.id);
    final target = owner == null ? _plan : _plan.activateGoal(owner);
    final step = target.steps
        .where((item) => item.id == candidate.id && !item.done)
        .firstOrNull;
    if (step == null) return;
    setState(() {
      _tab = 0;
      if (owner != null) _selectedDay = calendarDay(now);
    });
    final practiced =
        fromToday &&
        _tutorialStage == TutorialStage.startTimer &&
        step.id == _tutorialStep?.id;
    final tutorial = practiced
        ? const TutorialProgress(TutorialStage.appLimit)
        : _plan.tutorial;
    if (_plan.session?.stepId == step.id &&
        _plan.session!.remaining(now) > Duration.zero) {
      if (practiced) await _update(_plan.copyWith(tutorial: tutorial));
      return;
    }
    final minutes = quick ? 5 : step.durationMinutes;
    if (!_android) unawaited(HapticFeedback.heavyImpact());
    await _update(
      target.copyWith(
        steps: [
          for (final item in target.steps)
            item.id == step.id
                ? item.copyWith(
                    started: true,
                    startedAtMillis: now.millisecondsSinceEpoch,
                  )
                : item,
        ],
        tutorial: tutorial,
        recoveryStepId: step.id == target.recoveryStepId
            ? target.recoveryStepId
            : null,
        session: StepSession(
          step.id,
          now.add(Duration(minutes: minutes)).millisecondsSinceEpoch,
          startMillis: now.millisecondsSinceEpoch,
        ),
      ),
    );
  }

  Future<void> _endSession() => _update(_plan.copyWith(session: null));

  void _updateTimer({bool live = false}) {
    final now = DateTime.now();
    final remaining = _plan.session?.remaining(now) ?? Duration.zero;
    if (live &&
        !_status.timerAlerts &&
        _remaining > Duration.zero &&
        remaining == Duration.zero &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      unawaited(HapticFeedback.mediumImpact());
    }
    if (_remaining.inSeconds != remaining.inSeconds ||
        (remaining == Duration.zero && _remaining != Duration.zero)) {
      setState(() => _remaining = remaining);
    }
    if (remaining == Duration.zero && _plan.recordSession(now) != null) {
      unawaited(_update(_plan));
    }
  }

  Future<void> _markSessionDone() async {
    final step = _sessionStep;
    if (step != null) await _toggle(step);
  }

  Future<void> _addLimit() async {
    final app = await showModalBottomSheet<PhoneApp>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => PhoneAppSheet(apps: _device.apps()),
    );
    if (!mounted || app == null) return;
    await _editLimit(app.package, app.name);
  }

  Future<void> _editLimit(String package, String name) async {
    final existing = _plan.limits
        .where((item) => item.package == package)
        .firstOrNull;
    final result = await showDialog<({Limit? value})>(
      context: context,
      builder: (_) => AppProtectionDialog(
        app: existing ?? Limit(package: package, name: name, minutes: 30),
        defaultMode: _plan.mode,
        existing: existing != null,
      ),
    );
    if (!mounted || result == null) return;
    if (existing != null && !await _confirmRuleChange()) return;
    if (!mounted) return;
    final limit = result.value;
    final limits = [
      ..._plan.limits.where((item) => item.package != package),
      ?limit,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final tutorial = limit != null && _tutorialStage == TutorialStage.appLimit
        ? const TutorialProgress(TutorialStage.done)
        : _plan.tutorial;
    await _update(_plan.withAppLimits(limits).copyWith(tutorial: tutorial));
  }

  Future<void> _editSharedBudget([SharedBudget? current]) async {
    final assigned = {
      for (final group in _plan.sharedBudgets)
        if (group.id != current?.id) ...group.apps,
    };
    final result = await showDialog<({SharedBudget? value})>(
      context: context,
      builder: (_) => SharedBudgetDialog(
        apps: _plan.limits
            .where((app) => !assigned.contains(app.package))
            .toList(),
        current: current,
      ),
    );
    if (!mounted || result == null) return;
    if (current != null && !await _confirmRuleChange()) return;
    if (!mounted) return;
    final budget = result.value;
    await _update(
      _plan.copyWith(
        sharedBudgets: [
          ..._plan.sharedBudgets.where((group) => group.id != current?.id),
          ?budget,
        ],
      ),
    );
  }

  Future<void> _editFocusBlock([FocusBlock? current]) async {
    final result = await showDialog<({FocusBlock? value})>(
      context: context,
      builder: (_) => FocusBlockDialog(apps: _plan.limits, current: current),
    );
    if (!mounted || result == null) return;
    if (current != null && !await _confirmRuleChange()) return;
    if (!mounted) return;
    final block = result.value;
    await _update(
      _plan.copyWith(
        focusBlocks: [
          ..._plan.focusBlocks.where((item) => item.id != current?.id),
          ?block,
        ],
      ),
    );
  }

  Future<bool> _confirmRuleChange({
    bool task = false,
    String? consequence,
  }) async {
    if (task && !_android) {
      // Read the saved Screen Time delay even during a cold start or resume.
      try {
        final screenTime = (await _device.status()).screenTime;
        if (!mounted) return false;
        if (screenTime.error != null) {
          _notice(screenTime.error!);
          return false;
        }
        return _confirmAfterDelay(screenTime.taskChangeDelay, consequence);
      } on PlatformException {
        if (mounted) {
          _notice('Could not check the task lock. Please try again.');
        }
        return false;
      }
    }
    if (!_android ||
        !_plan.usesHardMode ||
        !_plan.protectingAt(DateTime.now())) {
      return true;
    }
    return _confirmAfterDelay(_plan.pauseDelaySeconds, consequence);
  }

  Future<bool> _confirmAfterDelay(int delay, String? consequence) async {
    if (delay == 0) return true;
    return await showDialog<bool>(
          context: context,
          builder: (_) =>
              ProtectionChangeDialog(delay, consequence: consequence),
        ) ??
        false;
  }

  Future<void> _editTaskLock() async {
    if (_android &&
        _plan.lockedStep == null &&
        (!_status.usageAccess || !_status.overlay)) {
      _notice(
        'Allow usage access and Display over apps in Focus to start a task lock.',
      );
      return;
    }
    if (!_android &&
        _plan.lockedStep == null &&
        (!_status.screenTime.authorized ||
            _status.screenTime.taskAppCount == 0)) {
      await _openScreenTime(showAdvanced: _status.screenTime.limitCount > 0);
      if (!mounted ||
          !_status.screenTime.authorized ||
          _status.screenTime.taskAppCount == 0) {
        return;
      }
    }
    final candidates = _plan.activeSteps.where((step) => !step.done).toList()
      ..sort((a, b) => a.compareSchedule(b));
    if (candidates.isEmpty) return;
    final change = await showDialog<({TaskLock? lock})>(
      context: context,
      builder: (_) => TaskLockDialog(
        steps: candidates,
        apps: _android ? _plan.limits : const [],
        current: _plan.taskLock,
      ),
    );
    if (!mounted || change == null) return;
    if (_plan.lockedStep != null && !await _confirmRuleChange(task: true)) {
      return;
    }
    if (!mounted) return;
    final lock = change.lock;
    if (!_android &&
        lock != null &&
        (!_status.screenTime.authorized ||
            _status.screenTime.taskAppCount == 0)) {
      await _openScreenTime(showAdvanced: _status.screenTime.limitCount > 0);
      if (!mounted ||
          !_status.screenTime.authorized ||
          _status.screenTime.taskAppCount == 0) {
        return;
      }
    }
    await _update(
      _plan.copyWith(
        taskLock: lock,
        protect: _android && lock != null ? true : _plan.protect,
        pauseAtMillis: _android && lock != null ? null : _plan.pauseAtMillis,
      ),
    );
    if (!_android &&
        mounted &&
        lock != null &&
        _plan.taskLock?.stepId == lock.stepId) {
      try {
        await _device.enableScreenTime();
        if (mounted) await _refresh();
      } on PlatformException catch (error) {
        if (mounted) _notice(error.message ?? 'Could not start the task lock.');
      }
    }
  }

  Future<void> _editWebsites() async {
    final selection = await showDialog<(List<String>, bool)>(
      context: context,
      builder: (_) => WebsiteListDialog(
        _plan.blockedWebsites,
        extraBrowsers: _android ? _plan.extraBrowsers : null,
      ),
    );
    if (selection == null || !mounted) return;
    final (websites, extra) = selection;
    await _update(
      _plan.copyWith(
        blockedWebsites: websites,
        extraBrowsers: extra && websites.isNotEmpty,
        websiteProtection: websites.isNotEmpty && _plan.websiteProtection,
      ),
    );
  }

  Future<void> _toggleWebsites(bool enabled) async {
    if (!enabled) {
      await _update(_plan.copyWith(websiteProtection: false));
      return;
    }
    if (_plan.blockedWebsites.isEmpty) return;
    if (!_android && !_status.screenTime.authorized) {
      await _openScreenTime();
      if (!mounted || !_status.screenTime.authorized) return;
    }
    if (_android && !_status.websiteAccess) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Allow website blocking'),
          content: const Text(
            'FOCOUS uses Accessibility to check the visible address in Chrome and any additional browsers you selected against your block list. Addresses are checked on your phone and are never stored or shared.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Agree and open settings'),
            ),
          ],
        ),
      );
      if (!mounted || accepted != true) return;
      await _update(_plan.copyWith(websiteProtection: true));
      if (mounted) await _permission('websites');
      return;
    }
    await _update(_plan.copyWith(websiteProtection: true));
  }

  Future<void> _startQuickFocus() async {
    final focus = await showDialog<QuickFocus>(
      context: context,
      builder: (_) => QuickFocusDialog(_plan.limits),
    );
    if (!mounted || focus == null) return;
    await _update(
      _plan.copyWith(quickFocus: focus, protect: true, pauseAtMillis: null),
    );
  }

  Future<void> _endQuickFocus() async {
    if (!await _confirmRuleChange() || !mounted) return;
    await _update(_plan.copyWith(quickFocus: null));
  }

  Future<void> _toggleProtection() async {
    if (!_android) {
      if (_changingScreenTimeProtection) return;
      setState(() => _changingScreenTimeProtection = true);
      try {
        await _device.toggleScreenTimeProtection();
        if (mounted) await _refresh();
      } on PlatformException catch (error) {
        if (mounted) _notice(error.message ?? 'Could not change protection.');
      } finally {
        if (mounted) setState(() => _changingScreenTimeProtection = false);
      }
      return;
    }
    final now = DateTime.now();
    if (!_plan.protectingAt(now) || _plan.pauseAtMillis != null) {
      await _update(
        _plan.copyWith(
          protect: true,
          pauseAtMillis: null,
          quickFocus: _plan.protectingAt(now) ? _plan.quickFocus : null,
        ),
      );
      return;
    }
    final delay = _plan.pauseDelaySeconds;
    await _update(
      delay == 0
          ? _plan.copyWith(
              protect: false,
              pauseAtMillis: null,
              quickFocus: null,
            )
          : _plan.copyWith(
              pauseAtMillis: now
                  .add(Duration(seconds: delay))
                  .millisecondsSinceEpoch,
            ),
    );
  }

  Future<void> _permission(String key) async {
    try {
      await _device.openPermission(key);
      if (mounted) await _refresh();
    } catch (_) {
      if (mounted) _notice('Open device settings to change this permission.');
    }
  }

  Future<void> _wallpaper() async {
    try {
      await _writes;
      await _device.applyWallpaper();
      if (mounted) {
        _notice(
          _android
              ? 'Wallpaper applied.'
              : 'Wallpaper preview is ready to share.',
        );
      }
    } catch (_) {
      if (mounted) _notice('This device could not open the wallpaper.');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || _loadFailed) {
      return Scaffold(
        body: Center(
          child: _loadFailed
              ? FilledButton(
                  onPressed: _load,
                  child: const Text('Retry opening FOCOUS'),
                )
              : const CircularProgressIndicator(),
        ),
      );
    }
    if (!_plan.onboardingComplete || _setupOpen) {
      return SetupGuide(
        plan: _plan,
        status: _status,
        android: _android,
        loadApps: _device.apps,
        loadUsage: _device.recentUsage,
        openPermission: _permission,
        refreshStatus: _refresh,
        openScreenTime: _status.screenTime.available ? _openScreenTime : null,
        openRecentUsage: _status.screenTime.available
            ? _openRecentScreenTimeUsage
            : null,
        onFinish: _finishSetup,
        onClose: _setupOpen ? () => setState(() => _setupOpen = false) : null,
      );
    }
    final now = DateTime.now();
    final tutorial = _tutorialStage;
    final practiceStep = tutorial == TutorialStage.startTimer
        ? _tutorialStep
        : null;
    final highlightToday =
        _tab != 0 &&
        (tutorial == TutorialStage.addStep ||
            tutorial == TutorialStage.startTimer);
    final highlightFocus = _tab != 2 && tutorial == TutorialStage.appLimit;
    final locked = _status.taskLockActive(_plan, now, android: _android)
        ? _plan.lockedStep
        : null;
    final next = locked ?? _plan.focusStep(now) ?? _plan.nextStep(now);
    final otherGoal = next == null ? null : _otherGoalFor(next.id);
    final sections = [
      TodayView(
        plan: _plan,
        status: _status,
        now: now,
        sessionStep: _sessionStep,
        tutorialStage: tutorial,
        tutorialStep: practiceStep,
        focusStep: next,
        stepGoal: practiceStep == null ? otherGoal?.title : null,
        remaining: _remaining,
        onEditGoal: _editGoal,
        onManageGoals: _manageGoals,
        onAddStep: _editStep,
        onStep: _openStep,
        onStart: () =>
            _beginSession(selected: practiceStep ?? next, fromToday: true),
        onEndSession: _endSession,
        onMarkSessionDone: _markSessionDone,
        onFocus: () => setState(() => _tab = 2),
        onWeek: () => setState(() => _tab = 1),
      ),
      WeekView(
        plan: _plan,
        selectedDay: _selectedDay,
        onSelectDay: _selectDay,
        onAddStep: _editStep,
        onToggle: _toggle,
        onStep: _openStep,
        onReview: _review,
        onTemplates: _weekTemplates,
        onProgress: _showProgress,
      ),
      FocusView(
        plan: _plan,
        status: _status,
        android: _android,
        onMode: (mode) async {
          if (mode != _plan.mode && await _confirmRuleChange() && mounted) {
            await _update(_plan.copyWith(mode: mode));
          }
        },
        now: now,
        onProtect: _toggleProtection,
        onPauseDelay: (seconds) async {
          if (seconds != _plan.pauseDelaySeconds &&
              await _confirmRuleChange() &&
              mounted) {
            await _update(_plan.copyWith(pauseDelaySeconds: seconds));
          }
        },
        onEditBudget: _editSharedBudget,
        onEditBlock: _editFocusBlock,
        onStartQuickFocus: _startQuickFocus,
        onEndQuickFocus: _endQuickFocus,
        onTaskLock: _editTaskLock,
        onEditWebsites: _editWebsites,
        onToggleWebsites: _toggleWebsites,
        onPermission: _permission,
        onAddApp: _addLimit,
        onEditApp: _editLimit,
        onOpenScreenTime: _openScreenTime,
        onOpenAdvancedProtection: () => _openScreenTime(showAdvanced: true),
        changingScreenTimeProtection: _changingScreenTimeProtection,
        onStats: _showProtectionStats,
        onRefresh: _refresh,
        highlightAddApp: tutorial == TutorialStage.appLimit,
      ),
      SettingsView(
        plan: _plan,
        status: _status,
        android: _android,
        onUpdate: _update,
        onPermission: _permission,
        onWallpaper: _wallpaper,
        onOpenAdvancedProtection: () => _openScreenTime(showAdvanced: true),
        onSetup: () async {
          if (await _confirmRuleChange() && mounted) {
            setState(() => _setupOpen = true);
          }
        },
        onTutorial: _supportsTutorial ? _startTutorial : null,
      ),
    ];
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(22, 13, 22, 10),
              child: Row(
                children: [
                  BrandMark(),
                  SizedBox(width: 10),
                  Text(
                    'FOCOUS',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 19,
                      letterSpacing: 1.6,
                    ),
                  ),
                ],
              ),
            ),
            if (_status.deviceSyncPending ||
                _status.reminderSyncPending ||
                _status.protectionSyncPending)
              MaterialBanner(
                content: Text(
                  [
                    'Your plan is saved.',
                    if (_status.deviceSyncPending)
                      'Android could not update all reminders or protection settings.',
                    if (_status.protectionSyncPending)
                      'Your shield and widgets may still show an older plan.',
                    if (_status.reminderSyncPending)
                      'Some reminders could not be scheduled.',
                  ].join(' '),
                ),
                actions: [
                  TextButton(
                    onPressed: _resumePlan,
                    child: const Text('Retry sync'),
                  ),
                ],
              ),
            if (tutorial != null)
              TutorialBanner(
                stage: tutorial,
                tab: _tab,
                screenTime: !_android,
                onClose: _closeTutorial,
              ),
            Expanded(
              child: KeyedSubtree(key: ValueKey(_tab), child: sections[_tab]),
            ),
          ],
        ),
      ),
      bottomNavigationBar: ColoredBox(
        color: line,
        child: Padding(
          padding: const EdgeInsets.only(top: 1),
          child: NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (tab) {
              setState(() => _tab = tab);
              if (tab == 2 || tab == 3) _refresh();
            },
            destinations: [
              NavigationDestination(
                icon: TutorialTarget(
                  highlighted: highlightToday,
                  child: const Icon(Icons.track_changes),
                ),
                label: 'Today',
              ),
              const NavigationDestination(
                icon: Icon(Icons.calendar_view_week_outlined),
                label: 'Week',
              ),
              NavigationDestination(
                icon: TutorialTarget(
                  highlighted: highlightFocus,
                  child: const Icon(Icons.shield_outlined),
                ),
                label: 'Focus',
              ),
              const NavigationDestination(
                icon: Icon(Icons.tune),
                label: 'Settings',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
