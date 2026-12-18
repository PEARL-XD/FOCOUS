import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Step;
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';

import 'plan.dart';

part 'focus_views.dart';
part 'dialogs.dart';
part 'protection_dialogs.dart';
part 'tutorial.dart';
part 'progress_view.dart';
part 'protection_stats_view.dart';

const canvasColor = Color(0xFF101310);
const ink = Color(0xFF141A0E);
const foreground = Color(0xFFF1F4EC);
const muted = Color(0xFFADB8A9);
const line = Color(0xFF333D34);
const lime = Color(0xFFD5F675);
const panel = Color(0xFF191E1A);
const raisedPanel = Color(0xFF222923);
const activePanel = Color(0xFF272F20);
const activeBorder = Color(0xFF879B53);

const systemBars = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarBrightness: Brightness.dark,
  statusBarIconBrightness: Brightness.light,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarDividerColor: Colors.transparent,
  systemNavigationBarIconBrightness: Brightness.light,
  systemNavigationBarContrastEnforced: false,
);

ThemeData buildTheme() {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: lime,
        brightness: Brightness.dark,
      ).copyWith(
        primary: lime,
        onPrimary: ink,
        primaryContainer: activePanel,
        onPrimaryContainer: lime,
        secondary: lime,
        onSecondary: ink,
        secondaryContainer: activePanel,
        onSecondaryContainer: lime,
        surface: canvasColor,
        onSurface: foreground,
        onSurfaceVariant: muted,
        surfaceContainerLowest: canvasColor,
        surfaceContainerLow: panel,
        surfaceContainer: panel,
        surfaceContainerHigh: raisedPanel,
        surfaceContainerHighest: raisedPanel,
        outline: const Color(0xFF727E71),
        outlineVariant: line,
      );
  const modalShape = RoundedRectangleBorder(
    side: BorderSide(color: line),
    borderRadius: BorderRadius.all(Radius.circular(22)),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: canvasColor,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: canvasColor,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: line),
      ),
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: raisedPanel,
      surfaceTintColor: Colors.transparent,
      shape: modalShape,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: panel,
      modalBackgroundColor: panel,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: raisedPanel,
      contentTextStyle: TextStyle(color: foreground),
      actionTextColor: lime,
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 71,
      backgroundColor: panel,
      elevation: 0,
      indicatorColor: activePanel,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected) ? lime : muted,
          size: 24,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          color: states.contains(WidgetState.selected) ? lime : muted,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );
}

class BrandMark extends StatelessWidget {
  const BrandMark({super.key});

  @override
  Widget build(BuildContext context) => Container(
    width: 35,
    height: 35,
    decoration: BoxDecoration(
      color: lime,
      borderRadius: BorderRadius.circular(9),
    ),
    child: const Icon(Icons.center_focus_strong, color: ink, size: 22),
  );
}

class PageList extends StatelessWidget {
  const PageList({
    super.key,
    required this.children,
    this.restorationId,
    this.onRefresh,
    this.showTutorialTarget = false,
  });

  final List<Widget> children;
  final String? restorationId;
  final Future<void> Function()? onRefresh;
  final bool showTutorialTarget;

  @override
  Widget build(BuildContext context) {
    final physics = onRefresh == null
        ? null
        : const AlwaysScrollableScrollPhysics();
    const padding = EdgeInsets.fromLTRB(22, 6, 22, 24);
    // The tour needs to reveal its target even when it is below the viewport.
    final list = showTutorialTarget
        ? SingleChildScrollView(
            physics: physics,
            padding: padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          )
        : ListView(
            restorationId: restorationId,
            physics: physics,
            padding: padding,
            children: children,
          );
    return onRefresh == null
        ? list
        : RefreshIndicator(onRefresh: onRefresh!, child: list);
  }
}

class PageHeading extends StatelessWidget {
  const PageHeading(this.title, {super.key, this.caption, this.action});

  final String title;
  final String? caption;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 11, 0, 21),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 39,
                  height: 1.05,
                  letterSpacing: -2.1,
                  fontWeight: FontWeight.w900,
                ),
              ),
              if (caption != null) ...[
                const SizedBox(height: 7),
                Text(
                  caption!,
                  style: const TextStyle(color: muted, fontSize: 14),
                ),
              ],
            ],
          ),
        ),
        ?action,
      ],
    ),
  );
}

class Surface extends StatelessWidget {
  const Surface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Material(
    color: panel,
    shape: RoundedRectangleBorder(
      side: const BorderSide(color: line),
      borderRadius: BorderRadius.circular(18),
    ),
    clipBehavior: Clip.antiAlias,
    child: Padding(padding: padding, child: child),
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key, this.action});

  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          title,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w900,
            letterSpacing: -.5,
          ),
        ),
      ),
      ?action,
    ],
  );
}

class IconTile extends StatelessWidget {
  const IconTile(this.icon, {super.key, this.highlight = false});

  final IconData icon;
  final bool highlight;

  @override
  Widget build(BuildContext context) => Container(
    width: 39,
    height: 39,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: highlight ? activePanel : raisedPanel,
      borderRadius: BorderRadius.circular(11),
    ),
    child: Icon(icon, size: 20, color: highlight ? lime : muted),
  );
}

class TodayView extends StatelessWidget {
  const TodayView({
    super.key,
    required this.plan,
    required this.status,
    required this.now,
    required this.sessionStep,
    this.stepGoal,
    required this.remaining,
    required this.onEditGoal,
    required this.onManageGoals,
    required this.onAddStep,
    required this.onStep,
    required this.onStart,
    required this.onEndSession,
    required this.onMarkSessionDone,
    required this.onFocus,
    required this.onWeek,
    this.tutorialStage,
    this.tutorialStep,
    this.focusStep,
  });

  final Plan plan;
  final DeviceStatus status;
  final DateTime now;
  final TutorialStage? tutorialStage;
  final Step? sessionStep, tutorialStep, focusStep;
  final String? stepGoal;
  final Duration remaining;
  final VoidCallback onEditGoal,
      onManageGoals,
      onAddStep,
      onStart,
      onEndSession,
      onMarkSessionDone,
      onFocus,
      onWeek;
  final ValueChanged<Step> onStep;

  String get _timerText {
    final seconds = (remaining.inMilliseconds / 1000).ceil();
    return '${(seconds ~/ 60).toString().padLeft(2, '0')}:'
        '${(seconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final thisWeek = plan.stepsForWeek(now);
    final done = thisWeek.where((step) => step.done).length;
    final next = tutorialStep ?? focusStep ?? plan.nextStep(now);
    final addStep = tutorialStage == TutorialStage.addStep;
    final startTimer = tutorialStage == TutorialStage.startTimer;
    final screenTime = status.screenTime;
    final protection = status.protectionFor(plan, now);
    final protectionRunning = screenTime.available
        ? screenTime.running
        : protection == AndroidProtection.active;
    final needsAccess =
        !screenTime.available &&
        (protection == AndroidProtection.partial ||
            protection == AndroidProtection.needsAccess);
    final limitCount = screenTime.available
        ? screenTime.limitCount
        : plan.limits.length;
    return PageList(
      showTutorialTarget: addStep || startTimer,
      children: [
        PageHeading(
          'Today',
          caption: MaterialLocalizations.of(context).formatFullDate(now),
        ),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF25301F), panel],
            ),
            border: Border.all(color: const Color(0xFF46523B)),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.track_changes, size: 19, color: lime),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'YOUR TARGET',
                      style: TextStyle(
                        color: lime,
                        letterSpacing: 1.5,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (plan.goal.isNotEmpty)
                    IconButton(
                      onPressed: onEditGoal,
                      tooltip: 'Edit target',
                      icon: const Icon(
                        Icons.edit_outlined,
                        color: lime,
                        size: 19,
                      ),
                    ),
                  IconButton(
                    onPressed: onManageGoals,
                    tooltip: 'Manage goals',
                    icon: const Icon(Icons.layers_outlined, size: 21),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                plan.goal.isEmpty ? 'Choose your target.' : plan.goal,
                style: const TextStyle(
                  color: foreground,
                  fontWeight: FontWeight.w900,
                  fontSize: 31,
                  height: 1.12,
                  letterSpacing: -.8,
                ),
              ),
              const SizedBox(height: 9),
              if (plan.goal.isEmpty) ...[
                const Text(
                  'Give your time a purpose. Start with one goal you want to follow through on.',
                  style: TextStyle(color: muted, height: 1.45),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: onEditGoal,
                  icon: const Icon(Icons.add),
                  label: const Text('Set a target'),
                ),
              ] else ...[
                if (plan.reason.isNotEmpty)
                  Text(
                    plan.reason,
                    style: const TextStyle(color: muted, height: 1.4),
                  ),
                const SizedBox(height: 15),
                LayoutBuilder(
                  builder: (context, bounds) => Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: LinearProgressIndicator(
                            value: thisWeek.isEmpty
                                ? 0
                                : done / thisWeek.length,
                            minHeight: 6,
                            backgroundColor: const Color(0xFF3F4733),
                            valueColor: const AlwaysStoppedAnimation(lime),
                            semanticsLabel: 'Weekly progress',
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: bounds.maxWidth * .62,
                        ),
                        child: Text(
                          '$done / ${thisWeek.length} this week',
                          textAlign: TextAlign.end,
                          style: const TextStyle(
                            color: foreground,
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),
        SectionTitle(
          'Next step',
          action: TutorialTarget(
            highlighted: addStep,
            child: TextButton.icon(
              onPressed: onAddStep,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add step'),
            ),
          ),
        ),
        const SizedBox(height: 4),
        if (sessionStep case final step? when !startTimer)
          Surface(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  remaining == Duration.zero ? 'Time is up' : _timerText,
                  style: const TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                Text(step.title),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: onMarkSessionDone,
                      child: const Text('Mark step done'),
                    ),
                    OutlinedButton(
                      onPressed: onEndSession,
                      child: const Text('End session'),
                    ),
                  ],
                ),
              ],
            ),
          )
        else if (next != null)
          Surface(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  onTap: () => onStep(next),
                  leading: const IconTile(Icons.arrow_outward, highlight: true),
                  title: Text(
                    next.title,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  subtitle: Text(
                    stepGoal != null
                        ? 'From $stepGoal'
                        : next.startMinute == null
                        ? (next.day == dayKey(now)
                              ? 'Scheduled for today'
                              : 'Ready to pick back up')
                        : '${next.day == dayKey(now) ? 'Today' : 'Scheduled'} at ${stepTime(context, next)} · ${next.durationMinutes} min',
                  ),
                  trailing: const Icon(Icons.more_horiz),
                ),
                const SizedBox(height: 8),
                TutorialTarget(
                  highlighted: startTimer,
                  child: FilledButton.icon(
                    onPressed: onStart,
                    icon: const Icon(Icons.play_arrow),
                    label: Text('Start ${minuteLabel(next.durationMinutes)}'),
                  ),
                ),
              ],
            ),
          )
        else
          Surface(
            child: Row(
              children: [
                const IconTile(Icons.playlist_add),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    thisWeek.any(
                          (s) => !s.done && s.day.compareTo(dayKey(now)) > 0,
                        )
                        ? 'Your next steps are scheduled later this week.'
                        : 'Add a small action you can do today.',
                    style: const TextStyle(color: muted, fontSize: 14),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 20),
        const SectionTitle('Distraction limits'),
        const SizedBox(height: 10),
        Surface(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: IconTile(
              protectionRunning ? Icons.shield : Icons.shield_outlined,
              highlight: protectionRunning,
            ),
            title: Text(
              protectionRunning
                  ? 'Protection is active'
                  : needsAccess
                  ? protection.label
                  : 'Set an app limit',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text(
              protectionRunning
                  ? '$limitCount app${limitCount == 1 ? '' : 's'} monitored'
                  : needsAccess
                  ? 'Open Focus to restore missing permissions.'
                  : 'Choose which apps get in your way.',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: onFocus,
          ),
        ),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: onWeek,
            icon: const Icon(Icons.calendar_today_outlined),
            label: const Text('Open weekly plan'),
          ),
        ),
      ],
    );
  }
}

String stepTime(BuildContext context, Step step) {
  final minute = step.startMinute;
  if (minute == null) return 'Any time';
  return TimeOfDay(hour: minute ~/ 60, minute: minute % 60).format(context);
}

const dayNames = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

class WeekView extends StatelessWidget {
  const WeekView({
    super.key,
    required this.plan,
    required this.selectedDay,
    required this.onSelectDay,
    required this.onAddStep,
    required this.onToggle,
    required this.onStep,
    required this.onReview,
    required this.onTemplates,
    required this.onProgress,
  });

  final Plan plan;
  final DateTime selectedDay;
  final ValueChanged<DateTime> onSelectDay;
  final VoidCallback onAddStep, onReview, onTemplates, onProgress;
  final ValueChanged<Step> onToggle, onStep;

  @override
  Widget build(BuildContext context) {
    final monday = mondayOf(selectedDay);
    final week = plan.stepsForWeek(selectedDay);
    final day = week.where((s) => s.day == dayKey(selectedDay)).toList();
    final format = MaterialLocalizations.of(context);
    final complete = week.where((s) => s.done).length;
    return PageList(
      children: [
        PageHeading(
          'Week plan',
          caption:
              '${format.formatShortMonthDay(monday)} – ${format.formatShortMonthDay(calendarDay(monday, 6))}',
          action: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Week templates',
                onPressed: onTemplates,
                icon: const Icon(Icons.copy_all_outlined),
              ),
              IconButton(
                tooltip: 'Progress',
                onPressed: onProgress,
                icon: const Icon(Icons.insights_outlined),
              ),
              IconButton(
                tooltip: 'Add a step',
                icon: const Icon(Icons.add_circle, size: 35),
                onPressed: onAddStep,
              ),
            ],
          ),
        ),
        Surface(
          child: Row(
            children: [
              const IconTile(Icons.checklist, highlight: true),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '$complete of ${week.length} ${week.length == 1 ? 'step' : 'steps'} done',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              TextButton(onPressed: onReview, child: const Text('Check in')),
            ],
          ),
        ),
        const SizedBox(height: 17),
        Row(
          children: [
            IconButton(
              tooltip: 'Previous week',
              onPressed: () => onSelectDay(calendarDay(selectedDay, -7)),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: TextButton(
                onPressed: () => onSelectDay(calendarDay(DateTime.now())),
                child: const Text('Back to today', textAlign: TextAlign.center),
              ),
            ),
            IconButton(
              tooltip: 'Next week',
              onPressed: () => onSelectDay(calendarDay(selectedDay, 7)),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: List.generate(7, (index) {
            final date = calendarDay(monday, index);
            final selected = dayKey(date) == dayKey(selectedDay);
            final hasSteps = week.any((s) => s.day == dayKey(date));
            return Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Semantics(
                  selected: selected,
                  button: true,
                  label: format.formatFullDate(date),
                  child: InkWell(
                    onTap: () => onSelectDay(date),
                    borderRadius: BorderRadius.circular(12),
                    child: Ink(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: selected ? lime : panel,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: selected ? lime : line),
                      ),
                      child: Column(
                        children: [
                          Text(
                            dayNames[index].substring(0, 2),
                            style: TextStyle(
                              fontSize: 11,
                              color: selected ? ink : muted,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            '${date.day}',
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 17,
                              color: selected ? ink : foreground,
                            ),
                          ),
                          Icon(
                            Icons.circle,
                            size: 5,
                            color: hasSteps
                                ? (selected ? ink : lime)
                                : Colors.transparent,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
        const SizedBox(height: 22),
        SectionTitle(
          dayNames[selectedDay.weekday - 1],
          action: TextButton(
            onPressed: onAddStep,
            child: const Text('Add step'),
          ),
        ),
        const SizedBox(height: 4),
        if (day.isEmpty)
          const Surface(
            child: Text(
              'No steps planned for this day.',
              style: TextStyle(color: muted),
            ),
          )
        else
          Surface(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Column(
              children: day
                  .map(
                    (step) => ListTile(
                      leading: Checkbox(
                        value: step.done,
                        onChanged: (_) => onToggle(step),
                        semanticLabel: step.done
                            ? 'Mark step incomplete'
                            : 'Mark step done',
                      ),
                      title: Text(
                        step.title,
                        style: TextStyle(
                          decoration: step.done
                              ? TextDecoration.lineThrough
                              : null,
                          color: step.done ? muted : foreground,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        '${stepTime(context, step)} · ${step.durationMinutes} min',
                      ),
                      trailing: IconButton(
                        tooltip: 'Step options',
                        onPressed: () => onStep(step),
                        icon: const Icon(Icons.more_horiz),
                      ),
                      onTap: () => onStep(step),
                    ),
                  )
                  .toList(),
            ),
          ),
      ],
    );
  }
}
