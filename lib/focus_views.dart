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
    required this.onStartQuickFocus,
    required this.onEndQuickFocus,
    required this.onTaskLock,
    required this.onEditWebsites,
    required this.onToggleWebsites,
    required this.onProtect,
    required this.onPermission,
    required this.onAddApp,
    required this.onEditApp,
    required this.onOpenScreenTime,
    required this.onOpenAdvancedProtection,
    required this.onStats,
    required this.onRefresh,
    this.highlightAddApp = false,
    this.changingScreenTimeProtection = false,
  });

  final Plan plan;
  final DeviceStatus status;
  final bool android, highlightAddApp;
  final bool changingScreenTimeProtection;
  final DateTime now;
  final ValueChanged<int> onPauseDelay;
  final void Function(SharedBudget?) onEditBudget;
  final void Function(FocusBlock?) onEditBlock;
  final ValueChanged<FocusMode> onMode;
  final VoidCallback onProtect, onAddApp, onOpenScreenTime;
  final VoidCallback onOpenAdvancedProtection;
  final VoidCallback onStats;
  final VoidCallback onStartQuickFocus, onEndQuickFocus;
  final VoidCallback onTaskLock;
  final VoidCallback onEditWebsites;
  final ValueChanged<bool> onToggleWebsites;
  final ValueChanged<String> onPermission;
  final void Function(String, String) onEditApp;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final hard = plan.mode == FocusMode.hard;
    final useHard = plan.limits.isEmpty ? hard : plan.usesHardMode;
    final useReminder = plan.limits.isEmpty ? !hard : plan.usesReminders;
    final needsOverlay = useHard && !status.overlay;
    final offerOverlay = plan.limits.isNotEmpty && !status.overlay;
    final offerTimer =
        plan.limits.isNotEmpty && status.notifications && !status.usageAlerts;
    final needsNotifications =
        (useReminder && !status.focusReminders) ||
        (plan.limits.isNotEmpty && !status.notifications);
    final ready = status.hasProtectionAccess(plan);
    final enabled = plan.protectingAt(now);
    final protection = status.protectionFor(plan, now);
    final running = protection == AndroidProtection.active;
    final pendingPause = enabled ? plan.pauseAtMillis : null;
    final pauseSeconds = pendingPause == null
        ? 0
        : ((pendingPause - now.millisecondsSinceEpoch) / 1000).ceil();
    final assigned = {for (final budget in plan.sharedBudgets) ...budget.apps};
    final quick = plan.quickFocus;
    final quickActive = enabled && (quick?.isActive(now) ?? false);
    return PageList(
      onRefresh: onRefresh,
      showTutorialTarget: highlightAddApp,
      children: [
        PageHeading(
          'Focus',
          caption: 'Decide how much time distractions get.',
          action: IconButton(
            onPressed: onStats,
            tooltip: 'Protection stats',
            icon: const Icon(Icons.insights_outlined),
          ),
        ),
        if (!android) ...[
          TutorialTarget(
            highlighted: highlightAddApp,
            child: _ScreenTimeCard(
              status: status.screenTime,
              now: now,
              onManage: onOpenScreenTime,
              onAdvanced: onOpenAdvancedProtection,
              onProtect: changingScreenTimeProtection ? null : onProtect,
            ),
          ),
          const SizedBox(height: 12),
        ],
        Surface(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const IconTile(Icons.lock_clock_outlined),
            title: const Text('Finish the task first'),
            subtitle: Text(
              status.protectionSyncPending
                  ? 'Retry sync to apply your latest changes to Screen Time.'
                  : plan.lockedStep == null
                  ? 'Lock selected apps until you mark a step done.'
                  : !android && !status.screenTime.running
                  ? 'Lock saved. Tap Start protection above to turn it on.'
                  : 'Unlock after completing ${plan.lockedStep!.title}',
            ),
            trailing: const Icon(Icons.chevron_right),
            enabled:
                plan.activeSteps.any((step) => !step.done) &&
                (android
                    ? plan.limits.isNotEmpty
                    : status.screenTime.available),
            onTap: onTaskLock,
          ),
        ),
        const SizedBox(height: 12),
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Block selected websites'),
                subtitle: Text(
                  android
                      ? (plan.websiteProtection && !status.websiteAccess
                            ? 'Enable FOCOUS in Android Accessibility settings.'
                            : plan.extraBrowsers
                            ? 'Checks visible addresses in Chrome, Chrome Beta, Brave and Edge.'
                            : 'Checks visible addresses in Chrome.')
                      : 'Uses iPhone Screen Time. Safari Private Browsing is unavailable while the filter is active.',
                ),
                value:
                    plan.websiteProtection &&
                    (android
                        ? status.websiteAccess
                        : status.screenTime.authorized),
                onChanged: plan.blockedWebsites.isEmpty
                    ? null
                    : onToggleWebsites,
              ),
              if (plan.blockedWebsites.isNotEmpty)
                Text(
                  plan.blockedWebsites.join(', '),
                  style: const TextStyle(color: muted),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              TextButton.icon(
                onPressed: onEditWebsites,
                icon: const Icon(Icons.language_outlined),
                label: Text(
                  plan.blockedWebsites.isEmpty
                      ? 'Add websites'
                      : 'Edit website list',
                ),
              ),
              if (plan.websiteProtection &&
                  !(android
                      ? status.websiteAccess
                      : status.screenTime.authorized))
                TextButton(
                  onPressed: () => onToggleWebsites(false),
                  child: const Text('Turn website blocking off'),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (android) ...[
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
                        protection.label,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (enabled && !ready)
                  Text(
                    !status.usageAccess
                        ? 'Allow usage access to monitor your apps.'
                        : needsOverlay
                        ? 'App blocking is off. Allow Display over apps below.'
                        : 'Reminder Mode is silent. Allow Focus reminders below.',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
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
                  title: const Text('Pause and rule change delay'),
                  subtitle: DropdownButton<int>(
                    isExpanded: true,
                    itemHeight: null,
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
          if (!status.usageAccess ||
              needsOverlay ||
              offerOverlay ||
              needsNotifications ||
              offerTimer) ...[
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
                  if (needsOverlay || offerOverlay)
                    _PermissionRow(
                      'Display over apps',
                      needsOverlay
                          ? 'Shows blocks, opening pauses, and timed check-ins over apps.'
                          : 'Optional. Shows time checks at the interval you choose for each app.',
                      Icons.layers_outlined,
                      () => onPermission('overlay'),
                    ),
                  if (offerTimer)
                    _PermissionRow(
                      'Live usage notification',
                      'Turn on App limit monitoring to show time used and time left.',
                      Icons.timer_outlined,
                      () => onPermission('usageAlerts'),
                    ),
                  if (needsNotifications)
                    _PermissionRow(
                      status.notifications
                          ? 'Focus reminders'
                          : 'Notifications',
                      status.notifications
                          ? 'Turn on the Focus reminders category in notification settings.'
                          : useReminder
                          ? 'Required for Reminder Mode and app-limit alerts.'
                          : 'Optional. Shows time used, time left, and focus reminders.',
                      Icons.notifications_outlined,
                      () => onPermission(
                        useReminder ? 'focusReminders' : 'notifications',
                      ),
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
          Surface(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  quickActive
                      ? 'Focus block ends at ${TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(quick!.until)).format(context)}'
                      : 'Block selected apps for a focus session.',
                ),
                const SizedBox(height: 8),
                if (quickActive)
                  OutlinedButton(
                    onPressed: onEndQuickFocus,
                    child: const Text('End focus block'),
                  )
                else
                  FilledButton.icon(
                    onPressed:
                        plan.limits.isNotEmpty &&
                            status.usageAccess &&
                            status.overlay
                        ? onStartQuickFocus
                        : null,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Start focus block'),
                  ),
              ],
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
                  '${group.apps.isEmpty ? 'Inactive until apps are selected' : _budgetSummary(group.minutesOn(now), status.usageAccess ? group.apps.fold<int>(0, (sum, app) => sum + (status.usage[app] ?? 0)) : null)}'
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
  const _ScreenTimeCard({
    required this.status,
    required this.now,
    required this.onManage,
    required this.onAdvanced,
    required this.onProtect,
  });

  final ScreenTimeStatus status;
  final DateTime now;
  final VoidCallback onManage, onAdvanced;
  final VoidCallback? onProtect;

  @override
  Widget build(BuildContext context) {
    final pauseSeconds =
        ((status.pauseAtMillis - now.millisecondsSinceEpoch) / 1000).ceil();
    final pausePending = pauseSeconds > 0;
    final active =
        status.running && (status.pauseAtMillis == 0 || pausePending);
    final canToggle =
        status.available && status.authorized && status.limitCount > 0;
    final pauses = status.openingPauseCount;
    final blocked = status.shieldedCount - pauses;
    final details = switch (status) {
      ScreenTimeStatus(available: false) =>
        'App limits require iOS 16 or later.',
      ScreenTimeStatus(:final error?) => error,
      ScreenTimeStatus(authorized: false) =>
        'Allow Screen Time, then choose the apps you want to limit.',
      ScreenTimeStatus(limitCount: 0) =>
        'Choose the apps you want to limit, then start protection.',
      _ when pausePending => 'Protection pauses in $pauseSeconds s.',
      ScreenTimeStatus(:final limitCount) => [
        limitCount == 1 ? '1 app limit' : '$limitCount app limits',
        if (!active) 'Rules saved',
        if (active && (blocked > 0 || pauses == 0)) '$blocked blocked now',
        if (active && pauses > 0)
          pauses == 1
              ? '1 opening pause ready'
              : '$pauses opening pauses ready',
      ].join(' · '),
    };
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconTile(Icons.shield_outlined, highlight: active),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  !canToggle
                      ? 'App protection'
                      : active
                      ? 'Protection is on'
                      : 'Protection is off',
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
          if (canToggle) ...[
            const SizedBox(height: 6),
            Text(
              active
                  ? 'Pausing stops app limits and locks until you start protection again.'
                  : 'Start to apply your saved app limits and locks.',
              style: const TextStyle(color: muted, height: 1.4),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: onProtect,
              icon: Icon(
                pausePending
                    ? Icons.undo
                    : (active ? Icons.pause : Icons.play_arrow),
              ),
              label: Text(
                pausePending
                    ? 'Cancel pause'
                    : active
                    ? 'Pause protection'
                    : 'Start protection',
              ),
            ),
          ],
          if (status.available) ...[
            const SizedBox(height: 6),
            if (canToggle)
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: onManage,
                    child: const Text('Manage app limits'),
                  ),
                  TextButton(
                    onPressed: onAdvanced,
                    child: const Text('Advanced protection'),
                  ),
                ],
              )
            else
              FilledButton.icon(
                onPressed: onManage,
                icon: const Icon(Icons.hourglass_bottom),
                label: Text(
                  status.authorized
                      ? 'Manage app limits'
                      : 'Set up Screen Time',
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
    required this.onOpenAdvancedProtection,
    required this.onSetup,
    this.onTutorial,
  });

  final Plan plan;
  final DeviceStatus status;
  final bool android;
  final ValueChanged<Plan> onUpdate;
  final ValueChanged<String> onPermission;
  final VoidCallback onWallpaper, onSetup;
  final VoidCallback onOpenAdvancedProtection;
  final VoidCallback? onTutorial;

  @override
  Widget build(BuildContext context) {
    final time = TimeOfDay(hour: plan.checkInHour, minute: plan.checkInMinute);
    final second = plan.secondCheckIn;
    return PageList(
      restorationId: 'settingsScroll',
      children: [
        const PageHeading(
          'Settings',
          caption: 'Make the reminders work for you.',
        ),
        if (!android && status.screenTime.available) ...[
          Surface(
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const IconTile(Icons.tune),
              title: const Text('Advanced protection'),
              subtitle: const Text(
                'Opening pause, shared budgets, focus schedules and task locks.',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: onOpenAdvancedProtection,
            ),
          ),
          const SizedBox(height: 16),
          const SectionTitle('Reminder permissions'),
          const SizedBox(height: 8),
          Surface(
            child: Column(
              children: [
                _PermissionRow(
                  'Step notifications',
                  status.notificationsInSummary
                      ? 'Scheduled Summary can delay your alerts.'
                      : status.notifications
                      ? 'Allowed. Manage sounds and Lock Screen alerts in iPhone Settings.'
                      : 'Allow iPhone to show your scheduled step reminders.',
                  Icons.notifications_outlined,
                  () => onPermission(
                    status.notifications
                        ? 'notificationSettings'
                        : 'notifications',
                  ),
                ),
                if (status.systemAlarmsAvailable)
                  _PermissionRow(
                    'Hard reminder alarms',
                    status.systemAlarmsAuthorized
                        ? 'Allowed. A hard reminder can ring if you haven’t started.'
                        : 'Allow FOCOUS to ring for a missed hard reminder.',
                    Icons.alarm,
                    () => onPermission(
                      status.systemAlarmsAuthorized
                          ? 'appSettings'
                          : 'systemAlarms',
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (android && (!status.timerAlerts || !status.exactAlarms))
          Surface(
            child: Column(
              children: [
                if (!status.timerAlerts)
                  _PermissionRow(
                    'Focus timer alerts',
                    'Get a notification when your timer finishes, even if you leave FOCOUS.',
                    Icons.notifications_outlined,
                    () => onPermission('timerAlerts'),
                  ),
                if (!status.exactAlarms)
                  _PermissionRow(
                    'Precise timing',
                    'Allow Android to deliver timer alerts on time.',
                    Icons.alarm,
                    () => onPermission('exactAlarms'),
                  ),
              ],
            ),
          ),
        if (status.quietAvailable) ...[
          Surface(
            child: Column(
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: plan.quietFocus,
                  title: const Text('Quiet notifications during focus'),
                  subtitle: Text(
                    android
                        ? 'Silence interruptions during task timers and focus blocks. Starred callers and alarms can still get through.'
                        : 'Use your FOCOUS Quiet shortcut for timers and blocks. Scheduled starts while the app is closed need a Shortcuts automation.',
                  ),
                  onChanged: (enabled) =>
                      onUpdate(plan.copyWith(quietFocus: enabled)),
                ),
                if (android && plan.quietFocus && !status.quietAccess)
                  _PermissionRow(
                    'Allow Do Not Disturb access',
                    'Give FOCOUS permission to run its own Do Not Disturb rule.',
                    Icons.do_not_disturb_on_outlined,
                    () => onPermission('quietFocus'),
                  ),
                if (!android)
                  const ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text('Set up Quiet Focus on iPhone'),
                    expandedCrossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Create a Focus called FOCOUS in iPhone Settings. Choose who can reach you.',
                      ),
                      SizedBox(height: 8),
                      Text(
                        'Create a shortcut called FOCOUS Quiet. If Shortcut Input equals end, turn off the FOCOUS Focus if it’s active. Otherwise, get the date from Shortcut Input and set FOCOUS Focus to On until that date.',
                      ),
                      SizedBox(height: 8),
                      Text(
                        'For each scheduled start time, create a Time of Day automation in Shortcuts. Choose the same weekdays and Run Immediately. Add Get FOCOUS Quiet End, then Run Shortcut. Select FOCOUS Quiet and pass the first action’s result as input.',
                      ),
                      SizedBox(height: 8),
                      Text(
                        'Enable the switch when ready. Update your automations if the start times or weekdays change. Shortcuts may open when you start or end a session in FOCOUS.',
                      ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 20),
        ],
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
                value: plan.autoCarryForward,
                title: const Text('Carry unfinished tasks forward'),
                subtitle: const Text(
                  'Move overdue tasks to today when FOCOUS opens. Habit dates stay fixed.',
                ),
                onChanged: (enabled) =>
                    onUpdate(plan.copyWith(autoCarryForward: enabled)),
              ),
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
              if (plan.checkIn &&
                  (!status.notifications || !status.weeklyAlerts))
                _PermissionRow(
                  status.notifications
                      ? 'Enable weekly check-ins'
                      : 'Enable notifications',
                  'Allow the weekly reminder.',
                  Icons.notifications_outlined,
                  () => onPermission(
                    status.notifications ? 'weeklyAlerts' : 'notifications',
                  ),
                ),
              if (plan.checkIn) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Day'),
                  subtitle: DropdownButton<int>(
                    isExpanded: true,
                    itemHeight: null,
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
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: second != null,
                  title: const Text('Second weekly check-in'),
                  onChanged: (enabled) => onUpdate(
                    plan.copyWith(
                      secondCheckIn: enabled
                          ? const CheckInSlot(DateTime.wednesday, 19, 0)
                          : null,
                    ),
                  ),
                ),
                if (second != null) ...[
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Second day'),
                    subtitle: DropdownButton<int>(
                      isExpanded: true,
                      itemHeight: null,
                      value: second.day,
                      items: [
                        for (var i = 0; i < 7; i++)
                          DropdownMenuItem(
                            value: i + 1,
                            child: Text(dayNames[i]),
                          ),
                      ],
                      onChanged: (day) {
                        if (day != null) {
                          onUpdate(
                            plan.copyWith(
                              secondCheckIn: CheckInSlot(
                                day,
                                second.hour,
                                second.minute,
                              ),
                            ),
                          );
                        }
                      },
                    ),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Second time'),
                    trailing: TextButton(
                      onPressed: () async {
                        final result = await showTimePicker(
                          context: context,
                          initialTime: TimeOfDay(
                            hour: second.hour,
                            minute: second.minute,
                          ),
                        );
                        if (result != null) {
                          onUpdate(
                            plan.copyWith(
                              secondCheckIn: CheckInSlot(
                                second.day,
                                result.hour,
                                result.minute,
                              ),
                            ),
                          );
                        }
                      },
                      child: Text(
                        TimeOfDay(
                          hour: second.hour,
                          minute: second.minute,
                        ).format(context),
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),
        const SectionTitle('Motivational wallpaper'),
        const SizedBox(height: 10),
        WallpaperPreview(
          plan: plan,
          android: android,
          showTaskLock: status.taskLockActive(
            plan,
            DateTime.now(),
            android: android,
          ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Custom quotes'),
          subtitle: Text(
            plan.wallpaperQuotes.isEmpty
                ? 'Using FOCOUS quotes'
                : '${plan.wallpaperQuotes.length} saved',
          ),
          trailing: const Icon(Icons.edit_outlined),
          onTap: () async {
            final quotes = await showDialog<List<String>>(
              context: context,
              builder: (_) => WallpaperQuotesDialog(plan.wallpaperQuotes),
            );
            if (quotes != null) {
              onUpdate(plan.copyWith(wallpaperQuotes: quotes));
            }
          },
        ),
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
                  subtitle: DropdownButton<String>(
                    isExpanded: true,
                    itemHeight: null,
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
                  subtitle: DropdownButton<int>(
                    isExpanded: true,
                    itemHeight: null,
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
              ],
            ),
          )
        else
          const Text(
            'Save the image from the share sheet, then choose it in iPhone Wallpaper settings.',
            style: TextStyle(color: muted),
          ),
        if (!android || plan.wallpaperFrequency > 0)
          for (final first in [
            true,
            if (!android || plan.wallpaperFrequency == 2) false,
          ])
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                first ? 'First quote refresh' : 'Second quote refresh',
              ),
              trailing: TextButton(
                child: Text(
                  _timeOfDay(
                    first ? plan.firstQuoteMinute : plan.secondQuoteMinute,
                  ).format(context),
                ),
                onPressed: () async {
                  final choice = await showTimePicker(
                    context: context,
                    initialTime: _timeOfDay(
                      first ? plan.firstQuoteMinute : plan.secondQuoteMinute,
                    ),
                  );
                  if (choice == null || !context.mounted) return;
                  final minute = choice.hour * 60 + choice.minute;
                  if (first
                      ? minute >= plan.secondQuoteMinute
                      : minute <= plan.firstQuoteMinute) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Choose a first time earlier than the second time.',
                        ),
                      ),
                    );
                    return;
                  }
                  onUpdate(
                    first
                        ? plan.copyWith(firstQuoteMinute: minute)
                        : plan.copyWith(secondQuoteMinute: minute),
                  );
                },
              ),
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
    this.showTaskLock = false,
  });
  final Plan plan;
  final bool android, showTaskLock;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final minute = now.hour * 60 + now.minute;
    final recurring = !android || plan.wallpaperFrequency > 0;
    final morning = minute < plan.firstQuoteMinute;
    final quoteDay = recurring && morning ? calendarDay(now, -1) : now;
    final utc = DateTime.utc(quoteDay.year, quoteDay.month, quoteDay.day);
    final ordinal = utc.difference(DateTime.utc(quoteDay.year)).inDays + 1;
    final twice = !android || plan.wallpaperFrequency == 2;
    final day = (ordinal + quoteDay.year) * (twice ? 2 : 1);
    final evening = twice && (minute >= plan.secondQuoteMinute || morning);
    final quotes = plan.wallpaperQuotes.isEmpty
        ? wallpaperQuotes
        : plan.wallpaperQuotes;
    final quoteIndex = (day + (evening ? 1 : 0)) % quotes.length;
    final next = (showTaskLock ? plan.lockedStep : null) ?? plan.focusStep(now);
    final colors = switch (plan.wallpaperTheme) {
      WallpaperTheme.ember => (
        const Color(0xFF281814),
        const Color(0xFFFFA36E),
      ),
      WallpaperTheme.ice => (const Color(0xFF161F2C), const Color(0xFFAED7FF)),
      WallpaperTheme.lime => (const Color(0xFF171A14), lime),
      WallpaperTheme.violet => (
        const Color(0xFF231B33),
        const Color(0xFFDDC4FF),
      ),
      WallpaperTheme.slate => (
        const Color(0xFF191F21),
        const Color(0xFFB4E6D6),
      ),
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
              quotes[quoteIndex],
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
