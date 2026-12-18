import 'package:flutter/material.dart' hide Step;

import 'plan.dart';
import 'views.dart';

part 'onboarding_pages.dart';

enum _Stage {
  reasons,
  habits,
  recap,
  direction,
  apps,
  access,
  usage,
  target,
  guide,
}

class SetupGuide extends StatefulWidget {
  const SetupGuide({
    super.key,
    required this.plan,
    required this.status,
    required this.android,
    required this.loadApps,
    required this.loadUsage,
    required this.openPermission,
    required this.refreshStatus,
    required this.onFinish,
    this.openScreenTime,
    this.openRecentUsage,
    this.onClose,
  });

  final Plan plan;
  final DeviceStatus status;
  final bool android;
  final Future<List<PhoneApp>> Function() loadApps;
  final Future<RecentUsage> Function(List<String>) loadUsage;
  final Future<void> Function(String) openPermission;
  final Future<void> Function() refreshStatus;
  final Future<void> Function(Plan) onFinish;
  final Future<void> Function()? openScreenTime;
  final Future<void> Function()? openRecentUsage;
  final VoidCallback? onClose;

  @override
  State<SetupGuide> createState() => _SetupGuideState();
}

class _SetupGuideState extends State<SetupGuide> {
  _Stage _stage = _Stage.reasons;
  final _reasons = <_Signal>{};
  final _habits = <_Signal>{};
  _Direction? _direction;
  late final _goal = TextEditingController(text: widget.plan.goal);
  final _step = TextEditingController();
  late final _limits = {
    for (final item in widget.plan.limits) item.package: item,
  };
  late FocusMode _mode = widget.plan.mode;
  late bool _enableProtection =
      widget.plan.protectingAt(DateTime.now()) ||
      !widget.plan.onboardingComplete;
  Future<RecentUsage>? _history;
  bool _finishing = false;
  bool _openingScreenTime = false;

  bool get _hasScreenTimeUsage =>
      widget.openRecentUsage != null &&
      widget.status.screenTime.authorized &&
      widget.status.screenTime.limitCount > 0;

  List<_Stage> get _stages => [
    _Stage.reasons,
    _Stage.habits,
    _Stage.recap,
    _Stage.direction,
    if (widget.android || widget.openScreenTime != null) _Stage.apps,
    if (widget.android && _limits.isNotEmpty) _Stage.access,
    if (widget.android
        ? _limits.isNotEmpty
        : _hasScreenTimeUsage || _stage == _Stage.usage)
      _Stage.usage,
    _Stage.target,
    _Stage.guide,
  ];

  Plan get _protectionPlan =>
      widget.plan.withAppLimits(_limits.values.toList()).copyWith(mode: _mode);

  bool get _ready => widget.status.hasProtectionAccess(_protectionPlan);

  @override
  void dispose() {
    _goal.dispose();
    _step.dispose();
    super.dispose();
  }

  void _go(_Stage stage) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _stage = stage;
      if (stage == _Stage.usage &&
          widget.android &&
          widget.status.usageAccess) {
        _history = widget.loadUsage(_limits.keys.toList());
      }
    });
  }

  void _next() {
    final stages = _stages;
    _go(stages[stages.indexOf(_stage) + 1]);
  }

  void _back() {
    final index = _stages.indexOf(_stage);
    if (index > 0) {
      _go(_stages[index - 1]);
    } else {
      widget.onClose?.call();
    }
  }

  Future<void> _showScreenTime(Future<void> Function()? open) async {
    if (open == null || _openingScreenTime) return;
    setState(() => _openingScreenTime = true);
    try {
      await open();
    } finally {
      if (mounted) setState(() => _openingScreenTime = false);
    }
  }

  void _pickDirection(_Direction direction) {
    setState(() {
      if (_goal.text.isEmpty || _goal.text == _direction?.goal) {
        _goal.text = direction.goal;
      }
      if (_step.text.isEmpty || _step.text == _direction?.step) {
        _step.text = direction.step;
      }
      _direction = direction;
    });
  }

  Future<void> _pickApps() async {
    final selected = await showModalBottomSheet<List<PhoneApp>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => _SetupAppPicker(
        apps: widget.loadApps(),
        selected: _limits.values.toList(),
      ),
    );
    if (selected == null || !mounted) return;
    final items = {
      for (final app in selected)
        app.package:
            _limits[app.package] ??
            Limit(package: app.package, name: app.name, minutes: 30),
    };
    setState(() {
      _limits
        ..clear()
        ..addAll(items);
      _history = null;
    });
  }

  Future<void> _editLimit(Limit limit) async {
    final minutes = await showDialog<int>(
      context: context,
      builder: (_) => LimitDialog(name: limit.name, current: limit.minutes),
    );
    if (minutes == null || !mounted) return;
    setState(() {
      if (minutes == 0) {
        _limits.remove(limit.package);
      } else {
        _limits[limit.package] = Limit(
          package: limit.package,
          name: limit.name,
          minutes: minutes,
          weekendMinutes: limit.weekendMinutes,
          mode: limit.mode,
          nudgeText: limit.nudgeText,
          nudgeMinutes: limit.nudgeMinutes,
          earlyNudge: limit.earlyNudge,
          firmNudge: limit.firmNudge,
          openingPause: limit.openingPause,
        );
      }
    });
  }

  Future<void> _finish({bool skip = false}) async {
    if (_finishing) return;
    setState(() => _finishing = true);
    final plan = widget.plan;
    final now = DateTime.now();
    final text = _step.text.trim();
    final goal = _goal.text.trim();
    final addStep =
        text.isNotEmpty &&
        !plan.steps.any((step) => step.title == text && !step.done);
    final updated = skip
        ? plan
        : _protectionPlan.copyWith(
            goal: goal.isEmpty ? plan.goal : goal,
            steps: [
              ...plan.steps,
              if (addStep)
                Step(
                  id: now.microsecondsSinceEpoch.toString(),
                  title: text,
                  day: dayKey(now),
                ),
            ],
            protect:
                widget.android &&
                _limits.isNotEmpty &&
                (plan.onboardingComplete
                    ? plan.protect
                    : _enableProtection && _ready),
            pauseAtMillis: _limits.isEmpty ? null : plan.pauseAtMillis,
          );
    try {
      final showTutorial =
          !skip &&
          (widget.android || widget.status.screenTime.available) &&
          !plan.onboardingComplete;
      await widget.onFinish(
        updated.copyWith(
          onboardingComplete: true,
          motivationPrompt: skip
              ? null
              : _habits.firstOrNull?.guidance ?? _reasons.firstOrNull?.guidance,
          tutorial: showTutorial
              ? const TutorialProgress(TutorialStage.addStep)
              : updated.tutorial,
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(() => _finishing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Setup could not be saved. Try again.')),
        );
      }
    }
  }

  (IconData, String, String) get _heading => switch (_stage) {
    _Stage.reasons => (
      Icons.explore_outlined,
      'What brought you here?',
      'Before you set a target, pick any reasons that fit.',
    ),
    _Stage.habits => (
      Icons.replay_outlined,
      'When do you lose momentum?',
      'Choose the moments you want to handle differently.',
    ),
    _Stage.recap => (
      Icons.adjust,
      'Here’s where to start.',
      'Use one moment from your day to make more room for what matters.',
    ),
    _Stage.direction => (
      Icons.near_me_outlined,
      'What deserves more of your time?',
      'Pick one area. You can name the exact target in a moment.',
    ),
    _Stage.apps => (
      Icons.apps,
      'What pulls you away?',
      'Choose installed apps to give each one a daily time budget.',
    ),
    _Stage.access => (
      Icons.shield_outlined,
      'Set up your protection.',
      'Choose how FOCOUS responds, then enable the device access for that mode.',
    ),
    _Stage.usage => (
      Icons.insights_outlined,
      'Where your time went',
      widget.android
          ? 'A starting point using recent Android records for the apps you chose.'
          : 'See the last seven complete days of Screen Time for the apps you chose.',
    ),
    _Stage.target => (
      Icons.flag_outlined,
      'Choose your first move.',
      'Set a target and one concrete action you can take today.',
    ),
    _Stage.guide => (
      Icons.play_circle_outline,
      'Here’s how FOCOUS works.',
      'Set a step, protect some time, then check in and adjust.',
    ),
  };

  String get _buttonText => switch (_stage) {
    _Stage.recap => 'Choose a direction',
    _Stage.apps
        when !widget.android && widget.status.screenTime.limitCount == 0 =>
      'Continue without app limits',
    _Stage.apps when widget.android && _limits.isEmpty =>
      'Continue without app limits',
    _Stage.guide
        when (widget.android || widget.status.screenTime.available) &&
            !widget.plan.onboardingComplete =>
      'Start tutorial',
    _Stage.guide => 'Open FOCOUS',
    _ => 'Continue',
  };

  @override
  Widget build(BuildContext context) {
    final (icon, title, caption) = _heading;
    final progressStages = widget.android ? _Stage.values : _stages;
    final number = progressStages.indexOf(_stage) + 1;
    final content = switch (_stage) {
      _Stage.reasons => _survey(reasonOptions, _reasons),
      _Stage.habits => _survey(habitOptions, _habits),
      _Stage.recap => _recap(),
      _Stage.direction => _directions(),
      _Stage.apps => widget.android ? _apps() : _iosProtection(),
      _Stage.access => _permissions(),
      _Stage.usage => widget.android ? _usage() : _iosUsage(),
      _Stage.target => _target(),
      _Stage.guide => _guide(),
    };
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_finishing) _back();
      },
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 9, 14, 10),
                child: Row(
                  children: [
                    if (number > 1)
                      IconButton(
                        onPressed: _finishing ? null : _back,
                        icon: const Icon(Icons.arrow_back),
                        tooltip: 'Previous setup step',
                      )
                    else ...[
                      const BrandMark(),
                      const SizedBox(width: 10),
                      const Text(
                        'FOCOUS',
                        style: TextStyle(
                          fontSize: 15,
                          letterSpacing: 1.6,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
                    const Spacer(),
                    TextButton(
                      onPressed: _finishing
                          ? null
                          : widget.onClose ?? () => _finish(skip: true),
                      child: Text(
                        widget.onClose == null ? 'Skip setup' : 'Close guide',
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 22),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: number / progressStages.length,
                    minHeight: 3,
                    color: lime,
                    backgroundColor: line,
                    semanticsLabel: 'Setup progress',
                  ),
                ),
              ),
              Expanded(
                child: ListView(
                  key: ValueKey(_stage),
                  padding: const EdgeInsets.fromLTRB(22, 23, 22, 26),
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: IconTile(icon, highlight: true),
                    ),
                    const SizedBox(height: 6),
                    PageHeading(title, caption: caption),
                    ...content,
                  ],
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 8, 22, 12),
            child: FilledButton(
              onPressed: _finishing
                  ? null
                  : (_stage == _Stage.guide ? _finish : _next),
              child: _finishing
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(_buttonText),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _iosProtection() => [
    const Text(
      'Give FOCOUS Screen Time access to choose apps, see their usage report, and start protection during setup.',
      style: TextStyle(color: muted),
    ),
    const SizedBox(height: 12),
    if (widget.status.screenTime.limitCount > 0)
      Text(
        widget.status.screenTime.running
            ? 'Protection is on.'
            : 'Limits saved. Turn on protection in App limits when you’re ready.',
      ),
    FilledButton.icon(
      onPressed: _openingScreenTime
          ? null
          : () => _showScreenTime(widget.openScreenTime),
      icon: const Icon(Icons.shield_outlined),
      label: Text(
        widget.status.screenTime.authorized
            ? 'Open App limits'
            : 'Set up Screen Time',
      ),
    ),
  ];

  List<Widget> _survey(List<_Signal> options, Set<_Signal> choices) => [
    for (final option in options)
      _OptionTile(
        icon: option.icon,
        label: option.label,
        selected: choices.contains(option),
        multiple: true,
        onTap: () => setState(() {
          if (!choices.remove(option)) choices.add(option);
        }),
      ),
  ];

  List<Widget> _recap() {
    final answers = [..._reasons, ..._habits];
    final guidance =
        _habits.firstOrNull?.guidance ??
        _reasons.firstOrNull?.guidance ??
        'Try giving one task five minutes today. You can adjust from there.';
    return [
      Surface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (answers.isNotEmpty) ...[
              const Text(
                'What you noticed',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 10),
              for (final answer in answers)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.check, size: 17, color: lime),
                      const SizedBox(width: 9),
                      Expanded(child: Text(answer.recap)),
                    ],
                  ),
                ),
              const Divider(height: 25),
            ],
            Text(guidance, style: const TextStyle(color: muted, height: 1.45)),
          ],
        ),
      ),
    ];
  }

  List<Widget> _directions() => [
    for (final choice in directions)
      _OptionTile(
        icon: choice.icon,
        label: choice.label,
        selected: _direction == choice,
        onTap: () => _pickDirection(choice),
      ),
  ];

  List<Widget> _apps() => [
    FilledButton.tonalIcon(
      onPressed: _pickApps,
      icon: const Icon(Icons.add),
      label: Text(_limits.isEmpty ? 'Choose apps' : 'Change selected apps'),
    ),
    const SizedBox(height: 10),
    for (final limit in _limits.values)
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Surface(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const IconTile(Icons.timer_outlined),
            title: Text(limit.name),
            subtitle: Text('${minuteLabel(limit.minutes)} per day'),
            trailing: const Icon(Icons.edit_outlined, size: 18),
            onTap: () => _editLimit(limit),
          ),
        ),
      ),
  ];

  List<Widget> _permissions() => [
    _OptionTile(
      icon: Icons.notifications_none,
      label: 'Reminder Mode',
      detail: 'A dismissible nudge to return to your next step.',
      selected: _mode == FocusMode.reminder,
      onTap: () => setState(() => _mode = FocusMode.reminder),
    ),
    _OptionTile(
      icon: Icons.lock_outline,
      label: 'Hard Mode',
      detail: 'A block screen when a selected app reaches its budget.',
      selected: _mode == FocusMode.hard,
      onTap: () => setState(() => _mode = FocusMode.hard),
    ),
    const SizedBox(height: 8),
    _AccessCard(
      icon: Icons.bar_chart,
      title: 'Usage access',
      description:
          'Android shares app usage records so FOCOUS can count time in the apps you chose. This stays on your device.',
      granted: widget.status.usageAccess,
      onOpen: () => widget.openPermission('usage'),
    ),
    if (_protectionPlan.usesHardMode)
      _AccessCard(
        icon: Icons.layers_outlined,
        title: 'Display over apps',
        description:
            'Lets FOCOUS place its block screen over a selected app when your time is up.',
        granted: widget.status.overlay,
        onOpen: () => widget.openPermission('overlay'),
      ),
    if (_protectionPlan.usesReminders)
      _AccessCard(
        icon: Icons.notifications_outlined,
        title: widget.status.notifications
            ? 'Focus reminders'
            : 'Notifications',
        description:
            'Allow the Focus reminders notification category for app-limit nudges.',
        granted: widget.status.focusReminders,
        onOpen: () => widget.openPermission('focusReminders'),
      ),
    if (!_ready) ...[
      const Text(
        'You can continue and finish this setup later in Focus.',
        style: TextStyle(color: muted),
      ),
      TextButton.icon(
        onPressed: widget.refreshStatus,
        icon: const Icon(Icons.refresh),
        label: const Text('Check permissions again'),
      ),
    ],
  ];

  List<Widget> _usage() => [
    if (!widget.status.usageAccess)
      const Surface(
        child: Text(
          'Usage access is off. You can add limits now and see usage once you enable access in Focus.',
        ),
      )
    else
      FutureBuilder<RecentUsage>(
        future: _history,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: CircularProgressIndicator(),
              ),
            );
          }
          if (snapshot.hasError) {
            return const Surface(
              child: Text(
                'Android could not load recent usage. You can continue setting up your limits.',
              ),
            );
          }
          final usage = snapshot.data;
          if (usage == null || usage.days == 0) {
            return const Surface(
              child: Text(
                'There are no complete days of recent usage available yet. You can start protecting time today.',
              ),
            );
          }
          return _UsageSummary(usage: usage, apps: _limits.values.toList());
        },
      ),
  ];

  List<Widget> _iosUsage() => [
    if (_hasScreenTimeUsage)
      FilledButton.icon(
        onPressed: _openingScreenTime
            ? null
            : () => _showScreenTime(widget.openRecentUsage),
        icon: const Icon(Icons.insights_outlined),
        label: const Text('View recent usage'),
      )
    else
      const Surface(
        child: Text('Choose apps in Screen Time to see their usage here.'),
      ),
  ];

  List<Widget> _target() => [
    TextField(
      controller: _goal,
      maxLength: 80,
      textCapitalization: TextCapitalization.sentences,
      textInputAction: TextInputAction.next,
      decoration: const InputDecoration(
        labelText: 'My target',
        hintText: 'Publish my first video',
      ),
    ),
    const SizedBox(height: 10),
    TextField(
      controller: _step,
      maxLength: 140,
      textCapitalization: TextCapitalization.sentences,
      decoration: const InputDecoration(
        labelText: 'My first step',
        hintText: 'Write three opening lines',
      ),
    ),
    const SizedBox(height: 10),
    const Text(
      'You can add or edit these later on Today.',
      style: TextStyle(color: muted),
    ),
  ];

  List<Widget> _guide() => [
    if ((widget.android || widget.status.screenTime.available) &&
        !widget.plan.onboardingComplete)
      const _GuideItem(
        Icons.touch_app_outlined,
        'Try it on your dashboard',
        'Add a step, start its timer, and give a distracting app a daily limit.',
      ),
    const _GuideItem(
      Icons.track_changes,
      'Today',
      'See your target and start the timer for your next step.',
    ),
    const _GuideItem(
      Icons.calendar_view_week_outlined,
      'Week',
      'Plan your steps and check in. Finish a step, make it smaller, or move it.',
    ),
    if (widget.android)
      const _GuideItem(
        Icons.shield_outlined,
        'Focus',
        'Add or edit app limits, switch modes, and pause protection when needed.',
      )
    else if (widget.status.screenTime.available)
      const _GuideItem(
        Icons.shield_outlined,
        'Focus',
        'Use Apple’s Screen Time picker to choose apps and set daily limits.',
      ),
    const _GuideItem(
      Icons.wallpaper_outlined,
      'Settings',
      'Pick a wallpaper or turn on your weekly check-in.',
    ),
    if (widget.android &&
        !widget.plan.onboardingComplete &&
        _limits.isNotEmpty &&
        _ready)
      Surface(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Start protection when I finish'),
          value: _enableProtection,
          onChanged: (value) => setState(() => _enableProtection = value),
        ),
      ),
  ];
}
