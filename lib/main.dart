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

class _FocousHomeState extends State<FocousHome> with WidgetsBindingObserver {
  final _device = FocousDevice();
  Plan _plan = const Plan();
  DeviceStatus _status = const DeviceStatus();
  Future<void> _writes = Future.value();
  bool _loading = true;
  bool _loadFailed = false;
  bool _setupOpen = false;
  int _tab = 0;
  DateTime _selectedDay = calendarDay(DateTime.now());
  Timer? _clock;
  Duration _remaining = Duration.zero;
  bool _showingStepAlert = false;
  int _protectionTick = 0;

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
      if (mounted && !_loading) await _refresh(checkAction: true);
    });
    _load();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_plan.session != null) _updateTimer(live: true);
      if (_android && _tab == 2) {
        final now = DateTime.now();
        final countingDown =
            _plan.pauseAtMillis != null && _plan.protectingAt(now);
        final tick =
            now.millisecondsSinceEpoch ~/ (countingDown ? 1000 : 60000);
        if (tick != _protectionTick) setState(() => _protectionTick = tick);
      }
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _device.onAction(null);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_loading) {
      _refresh(checkAction: true);
      if (_plan.session != null) _updateTimer();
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
      final action = checkAction ? await _device.takeAction() : null;
      if (!mounted) return;
      setState(() => _status = status);
      switch (action) {
        case 'focus':
          setState(() => _tab = 2);
        case 'today':
          setState(() => _tab = 0);
        case 'week':
          setState(() => _tab = 1);
          if (mounted) _review();
        case 'start':
          setState(() => _tab = 0);
          await _beginSession(quick: true);
        case final String command when command.contains(':'):
          await _stepAction(command);
      }
    } catch (_) {
      if (mounted) _notice('Could not refresh device controls. Try again.');
    }
  }

  Future<void> _openScreenTime() async {
    try {
      final savedLimit = await _device.openScreenTime();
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

  void _notice(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _persist(Plan updated) {
    final pending = _writes.then((_) => _device.save(updated));
    _writes = pending.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return pending;
  }

  Future<void> _finishSetup(Plan updated) async {
    await _persist(updated);
    if (!mounted) return;
    setState(() {
      _plan = updated;
      _setupOpen = false;
      _tab = 0;
    });
    await _refresh();
  }

  Future<void> _update(Plan updated) async {
    final previous = _plan;
    final session = updated.session;
    final valid =
        session == null ||
        updated.steps.any((step) => step.id == session.stepId && !step.done);
    final recoveryId = updated.recoveryStepId;
    final now = DateTime.now();
    final recovery = updated.steps.any(
      (step) => step.id == recoveryId && !step.done && step.isDue(now),
    );
    final next = updated.copyWith(
      session: valid ? session : null,
      recoveryStepId: recovery ? recoveryId : null,
    );
    setState(() {
      _plan = next;
      _remaining = next.session?.remaining(DateTime.now()) ?? Duration.zero;
    });
    try {
      await _persist(next);
      if (mounted && identical(_plan, next)) await _refresh();
    } catch (_) {
      if (mounted) {
        if (identical(_plan, next) &&
            !identical(previous.tutorial, next.tutorial)) {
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

  Future<void> _editGoal() async {
    final values = await showDialog<(String, String)>(
      context: context,
      builder: (_) => GoalDialog(goal: _plan.goal, reason: _plan.reason),
    );
    if (values != null && mounted) {
      await _update(_plan.copyWith(goal: values.$1, reason: values.$2));
    }
  }

  Future<void> _editStep([Step? step, bool smaller = false]) async {
    final values = await showDialog<StepDraft>(
      context: context,
      builder: (_) => StepDialog(
        step: step,
        day: smaller
            ? calendarDay(DateTime.now())
            : step != null
            ? DateTime.parse(step.day)
            : _tab == 1
            ? _selectedDay
            : calendarDay(DateTime.now()),
        smaller: smaller,
        android: _android,
        device: _device,
        status: _status,
      ),
    );
    if (values == null || !mounted) return;
    final day = dayKey(values.day);
    final keepStarted =
        step != null &&
        !smaller &&
        day == step.day &&
        values.startMinute == step.startMinute;
    final updated = Step(
      id: step?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      title: values.title,
      day: day,
      done: step?.done ?? false,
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

  Future<void> _toggle(Step step) => _update(
    _plan.copyWith(
      steps: _plan.steps
          .map(
            (item) => item.id == step.id
                ? item.copyWith(done: !item.done, started: false)
                : item,
          )
          .toList(),
    ),
  );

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
                  ? item.copyWith(
                      day: dayKey(day),
                      started: dayKey(day) == item.day && item.started,
                    )
                  : item,
            )
            .toList(),
      ),
    );
  }

  Future<void> _openStep(Step step) async {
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
                  title: Text('Start ${step.durationMinutes} minutes'),
                  onTap: () => Navigator.pop(context, 'start'),
                ),
              for (final item in [
                (
                  step.done ? 'Mark incomplete' : 'Mark done',
                  Icons.check_circle_outline,
                  'done',
                ),
                ('Make it smaller', Icons.unfold_less, 'smaller'),
                ('Move to another day', Icons.event_outlined, 'move'),
                ('Edit step', Icons.edit_outlined, 'edit'),
                ('Remove step', Icons.delete_outline, 'remove'),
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
        final confirm = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Remove this step?'),
            content: Text(step.title),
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
        if (confirm == true && mounted) {
          await _update(
            _plan.copyWith(
              steps: _plan.steps.where((item) => item.id != step.id).toList(),
            ),
          );
        }
    }
  }

  Future<void> _review() async {
    final now = DateTime.now();
    final thisWeek = _plan.stepsForWeek(now);
    final due = _plan.steps.where((step) => !step.done && step.isDue(now));
    final selected = await showModalBottomSheet<Step>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => ReviewSheet(
        completed: thisWeek.where((step) => step.done).length,
        total: thisWeek.length,
        due: due.toList()..sort((a, b) => a.day.compareTo(b.day)),
      ),
    );
    if (selected != null && mounted) await _openStep(selected);
  }

  Future<void> _stepAction(String command) async {
    final parts = command.split(':');
    if (parts.length != 2 || !_plan.onboardingComplete) return;
    final step = _plan.steps.where((item) => item.id == parts[1]).firstOrNull;
    if (step == null || step.done) return;
    if (parts.first == 'focusStep') {
      if (_plan.focusStep(DateTime.now())?.id != step.id) {
        setState(() => _tab = 0);
        _notice('Your next step has changed.');
        return;
      }
      await _beginSession(selected: step, quick: true);
      return;
    }
    if (parts.first == 'quickStep') {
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
        if (_showingStepAlert) return;
        _showingStepAlert = true;
        try {
          final start = await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (_) =>
                StepQuoteDialog(step: step, hard: parts.first == 'hardQuote'),
          );
          if (start == true && mounted) await _beginSession(selected: step);
        } finally {
          _showingStepAlert = false;
        }
    }
  }

  Future<void> _beginSession({
    Step? selected,
    bool quick = false,
    bool fromToday = false,
  }) async {
    final now = DateTime.now();
    final candidate =
        selected ?? _plan.focusStep(now) ?? _plan.nextStep(now, dueOnly: quick);
    if (candidate == null) {
      if (!quick || _plan.nextStep(now) == null) await _editStep();
      return;
    }
    final step = _plan.steps
        .where((item) => item.id == candidate.id && !item.done)
        .firstOrNull;
    if (step == null) return;
    setState(() => _tab = 0);
    final practiced =
        fromToday &&
        _tutorialStage == TutorialStage.startTimer &&
        step.id == _tutorialStep?.id;
    final tutorial = practiced
        ? const TutorialProgress(TutorialStage.appLimit)
        : _plan.tutorial;
    if (!quick &&
        _plan.session?.stepId == step.id &&
        _remaining > Duration.zero) {
      if (practiced) await _update(_plan.copyWith(tutorial: tutorial));
      return;
    }
    final minutes = quick ? 5 : step.durationMinutes;
    if (!_android) unawaited(HapticFeedback.heavyImpact());
    await _update(
      _plan.copyWith(
        steps: [
          for (final item in _plan.steps)
            item.id == step.id
                ? item.copyWith(
                    started: true,
                    startedAtMillis: now.millisecondsSinceEpoch,
                  )
                : item,
        ],
        tutorial: tutorial,
        recoveryStepId: step.id == _plan.recoveryStepId
            ? _plan.recoveryStepId
            : null,
        session: StepSession(
          step.id,
          now.add(Duration(minutes: minutes)).millisecondsSinceEpoch,
        ),
      ),
    );
  }

  Future<void> _endSession() => _update(_plan.copyWith(session: null));

  void _updateTimer({bool live = false}) {
    final remaining = _plan.session?.remaining(DateTime.now()) ?? Duration.zero;
    if (live &&
        !_android &&
        !_status.notifications &&
        _remaining > Duration.zero &&
        remaining == Duration.zero &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      unawaited(HapticFeedback.mediumImpact());
    }
    if (_remaining.inSeconds != remaining.inSeconds ||
        (remaining == Duration.zero && _remaining != Duration.zero)) {
      setState(() => _remaining = remaining);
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

  Future<void> _toggleProtection() async {
    final now = DateTime.now();
    if (!_plan.protectingAt(now) || _plan.pauseAtMillis != null) {
      await _update(_plan.copyWith(protect: true, pauseAtMillis: null));
      return;
    }
    final delay = _plan.pauseDelaySeconds;
    await _update(
      delay == 0
          ? _plan.copyWith(protect: false, pauseAtMillis: null)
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
    final sections = [
      TodayView(
        plan: _plan,
        status: _status,
        now: now,
        sessionStep: _sessionStep,
        tutorialStage: tutorial,
        tutorialStep: practiceStep,
        focusStep: _plan.focusStep(now),
        remaining: _remaining,
        onEditGoal: _editGoal,
        onAddStep: _editStep,
        onStep: _openStep,
        onStart: () => _beginSession(selected: practiceStep, fromToday: true),
        onEndSession: _endSession,
        onMarkSessionDone: _markSessionDone,
        onFocus: () => setState(() => _tab = 2),
        onWeek: () => setState(() => _tab = 1),
      ),
      WeekView(
        plan: _plan,
        selectedDay: _selectedDay,
        onSelectDay: (day) => setState(() => _selectedDay = day),
        onAddStep: _editStep,
        onToggle: _toggle,
        onStep: _openStep,
        onReview: _review,
      ),
      FocusView(
        plan: _plan,
        status: _status,
        android: _android,
        onMode: (mode) => _update(_plan.copyWith(mode: mode)),
        now: now,
        onProtect: _toggleProtection,
        onPauseDelay: (seconds) =>
            _update(_plan.copyWith(pauseDelaySeconds: seconds)),
        onEditBudget: _editSharedBudget,
        onEditBlock: _editFocusBlock,
        onPermission: _permission,
        onAddApp: _addLimit,
        onEditApp: _editLimit,
        onOpenScreenTime: _openScreenTime,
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
        onSetup: () => setState(() => _setupOpen = true),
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
