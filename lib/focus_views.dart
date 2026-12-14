part of 'views.dart';

class FocusView extends StatelessWidget {
  const FocusView({
    super.key,
    required this.plan,
    required this.status,
    required this.android,
    required this.now,
    required this.onMode,
    required this.onPauseDelay,
    required this.onEditBudget,
    required this.onEditBlock,
    required this.onProtect,
    required this.onPermission,
    required this.onAddApp,
    required this.onEditApp,
    required this.onOpenScreenTime,
    required this.onRefresh,
    this.highlightAddApp = false,
  });

  final Plan plan;
  final DeviceStatus status;
  final bool android, highlightAddApp;
  final DateTime now;
  final ValueChanged<int> onPauseDelay;
  final void Function(SharedBudget?) onEditBudget;
  final void Function(FocusBlock?) onEditBlock;
  final ValueChanged<FocusMode> onMode;
  final VoidCallback onProtect, onAddApp, onOpenScreenTime;
  final ValueChanged<String> onPermission;
  final void Function(String, String) onEditApp;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final hard = plan.mode == FocusMode.hard;
    final useHard = plan.limits.isEmpty ? hard : plan.usesHardMode;
    final useReminder = plan.limits.isEmpty ? !hard : plan.usesReminders;
    final needsOverlay = useHard && !status.overlay;
    final needsNotifications = useReminder && !status.notifications;
    final ready =
        status.usageAccess &&
        ((useHard && status.overlay) || (useReminder && status.notifications));
    final enabled = plan.protectingAt(now);
    final running = enabled && status.running;
    final pendingPause = enabled ? plan.pauseAtMillis : null;
    final pauseSeconds = pendingPause == null
        ? 0
        : ((pendingPause - now.millisecondsSinceEpoch) / 1000).ceil();
    final assigned = {for (final budget in plan.sharedBudgets) ...budget.apps};
    return PageList(
      onRefresh: onRefresh,
      showTutorialTarget: highlightAddApp,
      children: [
        const PageHeading(
          'Focus',
          caption: 'Decide how much time distractions get.',
        ),
        if (!android)
          TutorialTarget(
            highlighted: highlightAddApp,
            child: _ScreenTimeCard(
              status: status.screenTime,
              onManage: onOpenScreenTime,
            ),
          )
        else ...[
          const SectionTitle('Default app mode'),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _ModeTile(
                  icon: Icons.notifications_none,
                  name: 'Reminder',
                  description: 'A nudge you can dismiss.',
                  selected: !hard,
                  onTap: () => onMode(FocusMode.reminder),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _ModeTile(
                  icon: Icons.lock_outline,
                  name: 'Hard Mode',
                  description: 'Locks the app at your limit.',
                  selected: hard,
                  onTap: () => onMode(FocusMode.hard),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Surface(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    IconTile(
                      running ? Icons.shield : Icons.shield_outlined,
                      highlight: running,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        running ? 'Protection is active' : 'Protection is off',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  pendingPause != null
                      ? 'Protection pauses in $pauseSeconds s.'
                      : 'Daily budgets reset at midnight. Choose an app to override the default mode.',
                  style: const TextStyle(color: muted, height: 1.4),
                ),
                const SizedBox(height: 12),
                if (enabled || (ready && plan.limits.isNotEmpty))
                  FilledButton.icon(
                    onPressed: onProtect,
                    icon: Icon(enabled ? Icons.pause : Icons.shield_outlined),
                    label: Text(
                      pendingPause != null
                          ? 'Cancel pause'
                          : enabled
                          ? 'Pause protection'
                          : 'Start protection',
                    ),
                  )
                else
                  Text(
                    plan.limits.isEmpty
                        ? 'Add an app limit to get started.'
                        : 'Enable the permissions below to start.',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                const SizedBox(height: 8),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Pause delay'),
                  trailing: DropdownButton<int>(
                    value: plan.pauseDelaySeconds,
                    onChanged: (value) {
                      if (value != null) onPauseDelay(value);
                    },
                    items: [
                      for (final option in _pauseOptions.entries)
                        DropdownMenuItem(
                          value: option.key,
                          child: Text(option.value),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (!status.usageAccess || needsOverlay || needsNotifications) ...[
            const SizedBox(height: 17),
            const SectionTitle('Device permissions'),
            const SizedBox(height: 8),
            Surface(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Column(
                children: [
                  if (!status.usageAccess)
                    _PermissionRow(
                      'Usage access',
                      'Counts time in the apps you select.',
                      Icons.insights,
                      () => onPermission('usage'),
                    ),
                  if (needsOverlay)
                    _PermissionRow(
                      'Display over apps',
                      'Shows the lock screen for Hard Mode and focus blocks.',
                      Icons.layers_outlined,
                      () => onPermission('overlay'),
                    ),
                  if (needsNotifications)
                    _PermissionRow(
                      'Notifications',
                      'Delivers focus nudges at your limit.',
                      Icons.notifications_outlined,
                      () => onPermission('notifications'),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 17),
          SectionTitle(
            'Daily limits',
            action: TutorialTarget(
              highlighted: highlightAddApp,
              child: TextButton.icon(
                onPressed: onAddApp,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add app'),
              ),
            ),
          ),
          const SizedBox(height: 6),
          if (plan.limits.isEmpty)
            const Surface(
              child: Text('No apps selected.', style: TextStyle(color: muted)),
            ),
          for (final limit in plan.limits)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Surface(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 2,
                ),
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const IconTile(Icons.apps),
                  title: Text(
                    limit.name,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  subtitle: Text(
                    '${(limit.mode ?? plan.mode).label} · '
                    '${_budgetSummary(limit.minutesOn(now), status.usage[limit.package])}'
                    '${limit.weekendMinutes == null ? '' : '\n${limit.minutes} min weekdays · ${limit.weekendMinutes} min weekends'}',
                  ),
                  trailing: const Icon(Icons.edit_outlined, size: 18),
                  onTap: () => onEditApp(limit.package, limit.name),
                ),
              ),
            ),
          const SizedBox(height: 12),
          SectionTitle(
            'Scheduled focus blocks',
            action: TextButton.icon(
              onPressed: plan.limits.isEmpty ? null : () => onEditBlock(null),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add block'),
            ),
          ),
          if (plan.focusBlocks.isEmpty)
            const Surface(
              child: Text(
                'Block selected apps during a recurring time window.',
              ),
            ),
          for (final block in plan.focusBlocks)
            _RuleSummary(
              name: block.name,
              icon: Icons.schedule_outlined,
              detail:
                  '${[for (var i = 0; i < _ruleDays.length; i++)
                    if (block.days.contains(i + 1)) _ruleDays[i]].join(', ')}\n'
                  '${_timeOfDay(block.startMinute).format(context)} – '
                  '${_timeOfDay(block.endMinute).format(context)}'
                  '${block.endMinute < block.startMinute ? ' next day' : ''}\n'
                  '${_appNames(plan, block.apps)}'
                  '${running && status.overlay && block.apps.isNotEmpty && block.isActive(now) ? '\nActive now' : ''}',
              onTap: () => onEditBlock(block),
            ),
          const SizedBox(height: 12),
          SectionTitle(
            'Shared budgets',
            action: TextButton.icon(
              onPressed: plan.limits.length - assigned.length < 2
                  ? null
                  : () => onEditBudget(null),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add budget'),
            ),
          ),
          if (plan.sharedBudgets.isEmpty)
            const Surface(
              child: Text('Give two or more apps one combined daily budget.'),
            ),
          for (final group in plan.sharedBudgets)
            _RuleSummary(
              name: group.name,
              icon: Icons.hourglass_top,
              detail:
                  '${_appNames(plan, group.apps)}\n'
                  '${_budgetSummary(group.minutesOn(now), status.usageAccess ? group.apps.fold<int>(0, (sum, app) => sum + (status.usage[app] ?? 0)) : null)}'
                  '${group.weekendMinutes == null ? '' : '\n${group.minutes} min weekdays · ${group.weekendMinutes} min weekends'}',
              onTap: () => onEditBudget(group),
            ),
        ],
      ],
    );
  }

  String _appNames(Plan plan, Set<String> packages) {
    final names = plan.limits
        .where((app) => packages.contains(app.package))
        .map((app) => app.name);
    return names.isEmpty ? 'Choose apps' : names.join(', ');
  }

  String _budgetSummary(int minutes, int? seconds) => seconds == null
      ? '$minutes min today'
      : '${seconds ~/ 60} of $minutes min today';
}

class _RuleSummary extends StatelessWidget {
  const _RuleSummary({
    required this.name,
    required this.icon,
    required this.detail,
    required this.onTap,
  });

  final String name, detail;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6, bottom: 2),
    child: Surface(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: IconTile(icon),
        title: Text(name),
        subtitle: Text(detail),
        trailing: const Icon(Icons.edit_outlined, size: 18),
        onTap: onTap,
      ),
    ),
  );
}

class _ScreenTimeCard extends StatelessWidget {
  const _ScreenTimeCard({required this.status, required this.onManage});

  final ScreenTimeStatus status;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    final details = switch (status) {
      ScreenTimeStatus(available: false) =>
        'App limits require iOS 16 or later.',
      ScreenTimeStatus(:final error?) => error,
      ScreenTimeStatus(authorized: false) =>
        'Allow Screen Time, then choose the apps you want to limit.',
      ScreenTimeStatus(limitCount: 0) =>
        'Choose an app and set its own daily budget.',
      ScreenTimeStatus(
        :final limitCount,
        :final running,
        :final shieldedCount,
      ) =>
        '${limitCount == 1 ? '1 app limit' : '$limitCount app limits'} · '
            '${running ? '$shieldedCount shielded' : 'Protection paused'}',
    };
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconTile(Icons.shield_outlined, highlight: status.running),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  status.running
                      ? status.hasHardRules
                            ? 'Hard Mode is active'
                            : 'Reminders are active'
                      : 'Screen Time',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(details, style: const TextStyle(color: muted, height: 1.4)),
          if (status.available) ...[
            const SizedBox(height: 6),
            const Text(
              'Set daily limits, shared budgets, or scheduled focus blocks.',
              style: TextStyle(color: muted, height: 1.4),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: onManage,
              icon: const Icon(Icons.hourglass_bottom),
              label: Text(
                status.authorized ? 'Manage app limits' : 'Set up Screen Time',
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ModeTile extends StatelessWidget {
  const _ModeTile({
    required this.icon,
    required this.name,
    required this.description,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String name, description;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    child: Material(
      color: selected ? activePanel : panel,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: selected ? activeBorder : line),
        borderRadius: BorderRadius.circular(17),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 114),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 19, color: selected ? lime : muted),
                const SizedBox(height: 7),
                Text(
                  name,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                Text(
                  description,
                  style: const TextStyle(fontSize: 12, color: muted),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow(this.name, this.description, this.icon, this.onTap);

  final String name, description;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon),
    title: Text(name),
    subtitle: Text(description),
    trailing: const Icon(Icons.chevron_right),
    onTap: onTap,
  );
}

class SettingsView extends StatelessWidget {
  const SettingsView({
    super.key,
    required this.plan,
    required this.status,
    required this.android,
    required this.onUpdate,
    required this.onPermission,
    required this.onWallpaper,
    required this.onSetup,
    this.onTutorial,
  });

  final Plan plan;
  final DeviceStatus status;
  final bool android;
  final ValueChanged<Plan> onUpdate;
  final ValueChanged<String> onPermission;
  final VoidCallback onWallpaper, onSetup;
  final VoidCallback? onTutorial;

  @override
  Widget build(BuildContext context) {
    final time = TimeOfDay(hour: plan.checkInHour, minute: plan.checkInMinute);
    return PageList(
      children: [
        const PageHeading(
          'Settings',
          caption: 'Make the reminders work for you.',
        ),
        if (onTutorial != null) ...[
          Surface(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const IconTile(
                Icons.touch_app_outlined,
                highlight: true,
              ),
              title: const Text('Interactive tutorial'),
              subtitle: const Text('Practice with the real controls.'),
              trailing: const Icon(Icons.chevron_right),
              onTap: onTutorial,
            ),
          ),
          const SizedBox(height: 20),
        ],
        const SectionTitle('Weekly check-in'),
        const SizedBox(height: 10),
        Surface(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: plan.checkIn,
                title: const Text('Remind me to check in'),
                subtitle: const Text(
                  'Review what got done and choose your next move.',
                ),
                onChanged: (enabled) =>
                    onUpdate(plan.copyWith(checkIn: enabled)),
              ),
              if (plan.checkIn && !status.notifications)
                _PermissionRow(
                  'Enable notifications',
                  'Allow the weekly reminder.',
                  Icons.notifications_outlined,
                  () => onPermission('notifications'),
                ),
              if (plan.checkIn) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Day'),
                  trailing: DropdownButton<int>(
                    value: plan.checkInDay,
                    items: List.generate(
                      7,
                      (i) => DropdownMenuItem(
                        value: i + 1,
                        child: Text(dayNames[i]),
                      ),
                    ),
                    onChanged: (day) {
                      if (day != null) onUpdate(plan.copyWith(checkInDay: day));
                    },
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Time'),
                  trailing: TextButton(
                    onPressed: () async {
                      final result = await showTimePicker(
                        context: context,
                        initialTime: time,
                      );
                      if (result != null) {
                        onUpdate(
                          plan.copyWith(
                            checkInHour: result.hour,
                            checkInMinute: result.minute,
                          ),
                        );
                      }
                    },
                    child: Text(time.format(context)),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),
        const SectionTitle('Motivational wallpaper'),
        const SizedBox(height: 10),
        WallpaperPreview(plan: plan, android: android),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: WallpaperTheme.values
              .map(
                (item) => ChoiceChip(
                  label: Text(item.label),
                  selected: plan.wallpaperTheme == item,
                  onSelected: (_) =>
                      onUpdate(plan.copyWith(wallpaperTheme: item)),
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 8),
        if (android)
          Surface(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Apply to'),
                  trailing: DropdownButton<String>(
                    value: plan.wallpaperTarget,
                    items: const [
                      DropdownMenuItem(
                        value: 'lock',
                        child: Text('Lock screen'),
                      ),
                      DropdownMenuItem(
                        value: 'home',
                        child: Text('Home screen'),
                      ),
                      DropdownMenuItem(value: 'both', child: Text('Both')),
                    ],
                    onChanged: (target) {
                      if (target != null) {
                        onUpdate(plan.copyWith(wallpaperTarget: target));
                      }
                    },
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Automatic refresh'),
                  trailing: DropdownButton<int>(
                    value: plan.wallpaperFrequency,
                    items: const [
                      DropdownMenuItem(value: 0, child: Text('Off')),
                      DropdownMenuItem(value: 1, child: Text('Daily')),
                      DropdownMenuItem(value: 2, child: Text('Twice daily')),
                    ],
                    onChanged: (frequency) {
                      if (frequency != null) {
                        onUpdate(plan.copyWith(wallpaperFrequency: frequency));
                      }
                    },
                  ),
                ),
                if (plan.wallpaperFrequency > 0)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      plan.wallpaperFrequency == 1
                          ? 'Follows your next step. Quote changes around 8:00 AM.'
                          : 'Follows your next step. Quotes change around 8:00 AM and 8:00 PM.',
                      style: const TextStyle(color: muted),
                    ),
                  ),
              ],
            ),
          )
        else
          const Text(
            'Save the image from the share sheet, then choose it in iPhone Wallpaper settings.',
            style: TextStyle(color: muted),
          ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            onPressed: onWallpaper,
            icon: const Icon(Icons.wallpaper_outlined),
            label: Text(android ? 'Apply now' : 'Share wallpaper'),
          ),
        ),
        const SizedBox(height: 20),
        Surface(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.school_outlined),
            title: const Text('Setup guide'),
            subtitle: const Text('Walk through FOCOUS again.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: onSetup,
          ),
        ),
      ],
    );
  }
}

const wallpaperQuotes = [
  'There is no tomorrow.',
  'Give the goal five minutes.',
  'Keep the promise you made.',
  'Do the next hard thing.',
  'Make today count.',
  'Take the next step.',
  'You set the target. Move.',
  'Give this day a direction.',
];

class WallpaperPreview extends StatelessWidget {
  const WallpaperPreview({
    super.key,
    required this.plan,
    required this.android,
  });
  final Plan plan;
  final bool android;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final quoteDay = android && plan.wallpaperFrequency > 0 && now.hour < 8
        ? calendarDay(now, -1)
        : now;
    final utc = DateTime.utc(quoteDay.year, quoteDay.month, quoteDay.day);
    final ordinal = utc.difference(DateTime.utc(now.year)).inDays + 1;
    final twice = plan.wallpaperFrequency == 2;
    final day = (ordinal + quoteDay.year) * (twice ? 2 : 1);
    final evening = twice && (now.hour >= 20 || now.hour < 8);
    final quoteIndex = (day + (evening ? 1 : 0)) % wallpaperQuotes.length;
    final next = android ? plan.focusStep(now) : plan.nextStep(now);
    final colors = switch (plan.wallpaperTheme) {
      WallpaperTheme.ember => (
        const Color(0xFF281814),
        const Color(0xFFFFA36E),
      ),
      WallpaperTheme.ice => (const Color(0xFF161F2C), const Color(0xFFAED7FF)),
      WallpaperTheme.lime => (const Color(0xFF171A14), lime),
    };
    return Semantics(
      label: 'Wallpaper preview',
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 183),
        decoration: BoxDecoration(
          color: colors.$1,
          borderRadius: BorderRadius.circular(19),
        ),
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'FOCOUS',
              style: TextStyle(
                color: colors.$2,
                letterSpacing: 1.8,
                fontSize: 10,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 15),
            Text(
              wallpaperQuotes[quoteIndex],
              style: const TextStyle(
                color: Colors.white,
                fontSize: 25,
                height: 1.1,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 12),
            if (next case final step?)
              Text(
                step.title,
                style: TextStyle(color: colors.$2, fontWeight: FontWeight.w600),
              )
            else if (plan.goal.isNotEmpty)
              Text(
                plan.goal,
                style: TextStyle(color: colors.$2, fontWeight: FontWeight.w600),
              ),
          ],
        ),
      ),
    );
  }
}
