# FOCOUS

FOCOUS is a Flutter goal planner and distraction limiter. Set a target, plan
weekly steps, and choose how the app should respond to distractions. This is a
development build using the working name.

## Run locally

See [pre-test status](docs/pretest-status.md) for the current checks and device verification plan.

- Open this directory in Android Studio or run `flutter pub get` from the terminal.
- Run `flutter run -d <device-id>` for a connected Android device or emulator.
- Run `flutter analyze` and `flutter test` to check the project.
- Use macOS and Xcode to build the iOS target.

## Try the Android flows

1. Set a target on Today. Add a step and start its timer. Enable timer alerts
   and precise timing in Settings for a notification when the timer finishes
   in the background. Ending a session early cancels the alert.
2. In Week, add a scheduled step. Choose **Start step** for the planned
   duration or **Start 5 min** for a short session from a notification or
   reminder pop-up. The short session preserves the planned duration.
3. In Focus, add an app and choose a daily budget. Grant Usage access. Enable
   notifications for Reminder Mode or Display over apps for Hard Mode, then start
   protection.
4. The ongoing notification shows time used and left in the foreground
   protected app. The app's check-in interval controls reminders and pop-ups.
   The daily limit, shared budget, visit reminders and usage report exclude
   time behind the FOCOUS opening pause or full-screen block. This applies
   from the first version that records those intervals on this device.
   At a Hard Mode limit, an unfinished plan gets a firm message.
   Finish at least one step for today and clear today's and
   overdue steps to claim one five-minute break at a usage limit.
5. In Settings, opt in to a weekly check-in or apply a wallpaper. The Android
   wallpaper can refresh once or twice per day. Android can defer scheduled
   reminders and wallpaper updates when the device is idle.

Targets, tasks, and limits stay on the device. The Android monitor runs as a
user-started foreground service. Android permissions, system settings, and
device-specific background behavior govern whether it can continue running.
FOCOUS tries to resume enabled protection after a restart or app update. If the
device blocks startup, open FOCOUS to resume. Verify the foreground-service
declaration and permission disclosures when preparing a Google Play submission.

## Goals, routines, and progress

- Open **Manage goals** from Today to switch between plans, add a goal, or
  archive and restore a goal. Confirm before switching goals or replacing a
  running timer. FOCOUS records the time spent when you switch. Viewing or
  dismissing another goal's reminder and marking its step done leave the
  running timer alone. The five-minute reward counts unfinished work across
  active goals. If the current goal has no due or started step, the next-step
  prompt looks through the other active goals. Archived goals stay out of the queue.
- Choose a daily, weekday, or weekly schedule with an optional end date.
  Edit one occurrence or change the series from today. Completed, started,
  and moved steps retain their details. Removing an entire series also removes
  its completed entries. Older repeats are linked using their saved dates.
  The planner fills a rolling 180-day window and expands it when you browse
  ahead. Both reminder queues can schedule beyond that window. iOS controls
  when background refresh can run, so open FOCOUS to refill a depleted queue.
  In Week, save the selected week as a
  template or use a template in another week. Settings allows two weekly
  check-ins.
- Open **Progress** in Week for four weeks of task completions, reschedules,
  and recorded focus time. Moves count on the day they were made. A timer
  spanning Monday midnight contributes time to both weeks. Earlier moves
  without dates appear separately. The app starts recording timer history with this
  version. On iPhone, **Usage report** in App limits offers 7- and 28-day
  ranges.
- In Focus, start a focus block immediately by choosing its duration and
  apps. With a Hard Mode delay configured, changing existing rules requires a
  countdown and confirmation. Each limit also has its own reminder wording,
  early nudge, and usage check-in interval.
- **Pause before opening** is optional per app. Start five minutes on the
  next step or use the app for two minutes. If nothing is due yet, the
  opening pause offers the earliest unfinished step scheduled for later
  today. Task locks, focus blocks, and daily limits still
  apply. Android asks again on the next visit. On iPhone, Screen Time keeps the
  pass available until it expires. With no unfinished step today or overdue,
  iPhone skips the opening pause. Use **Advanced protection** from Focus or
  Settings to choose which apps pause before opening. Start or pause app
  protection directly in the Focus tab.
- Add **Daily Focus** to start a five-minute timer or mark the next step
  done. Android offers a Home Screen widget. iOS 17 or later offers widget
  actions on the Home Screen and Lock Screen. Some iPhone actions open
  FOCOUS to handle an active lock or scheduled reminder.
- **Protection stats** shows recorded days below your budgets and compares
  the last two complete weeks of protected-app use. Android counts blocked
  app visits. iPhone counts actions taken on a locked screen and shows usage
  in Apple's Screen Time report.
- On iPhone, an optional personal automation in Shortcuts can run
  **Remind Me to Focus** when a selected app opens. Reopening it with a started,
  unfinished step offers another five minutes. In **App limits**, expand
  **Remind me when an app opens** for setup. Opening Pause also shows this prompt
  on its shield.
- On iOS 17.4 or later, go to **App limits → Live usage timer → Start an app
  timer** and select a protected app. Stop it there when finished. The elapsed
  clock continues while away. Screen Time updates the measured usage and daily
  budget at checkpoints, every minute for the first 30 minutes of app use and
  every five minutes after that. The check-in interval can be 5, 10, 15, 20 or
  30 minutes, or Off. The first-minute nudge and daily limit are separate.
- For automatic start and stop, give the protected app a name in its daily
  limit settings. In Shortcuts, choose
  **Start Protected App Timer** for that app's **Is Opened** automation and
  **Stop Protected App Timer** for **Is Closed**. Select the same named app and
  **Run Immediately** in both. Both timer types stop at midnight or after
  eight hours, whichever comes first.
- **Finish the task first** in Focus locks selected apps until you mark the
  chosen step done. On iPhone, choose the apps under **App limits** first.
  While the lock is active, Today, the widget, the shield and the wallpaper
  use that step first, including when it belongs to a different active goal.
  Daily limits and scheduled blocks still apply after the task lock ends.
- Add domains in **Block selected websites**. With Accessibility permission,
  Android checks visible Chrome addresses on the device. Chrome Beta, Brave
  and Edge are opt-in and depend on a compatible visible address field. The iPhone
  uses Screen Time's website filter. Safari Private Browsing is unavailable
  while that filter is active.
- The weekly check-in offers a five-minute start, a smaller step, and a
  single action to move unfinished tasks to tomorrow. You can also enable
  automatic carry-forward for overdue tasks across active goals. Create a
  repeating step with **Track as a habit** to see your current and best
  streaks in **Progress**. A habit counts toward the streak only when completed
  on its original scheduled day. Late completions remain in progress history.
- **Quiet notifications during focus** covers timers, immediate blocks and
  scheduled blocks, including overlapping sessions and overnight schedules.
  Blocks follow the protection switch and its pause deadline. On Android 10
  or later, allow Do Not Disturb access for the FOCOUS rule. Android may
  delay the change when precise timing is unavailable.

### Set up Quiet Focus on iPhone

1. Create a Focus called **FOCOUS** in iPhone Settings. Choose who can
   reach you. Create a shortcut named **FOCOUS Quiet** that accepts text.
2. When the input is `end`, turn off the FOCOUS Focus if active. Otherwise
   get the date from the input and set FOCOUS Focus to On until that date.
3. For scheduled starts while FOCOUS is closed, create a
   [Time of Day automation](https://support.apple.com/guide/shortcuts/add-automations-apdfbdbd7123/ios)
   for each start time and its weekdays. Choose **Run Immediately**. Add
   **Get FOCOUS Quiet End**, then **Run Shortcut** with **FOCOUS Quiet**,
   passing the result of the first action as input. Update the automations
   if the start times or weekdays change.
4. Enable **Quiet notifications during focus** in FOCOUS Settings.
   Shortcuts may open when starting or ending a session from the app.

## Build the iPhone preview on Codemagic

The optional **FOCOUS iPhone compile and regression checks** workflow compiles
the app and extensions without signing, then runs RunnerTests on a simulator.
It has no automatic trigger or publishing step. It leaves the existing signed
workflow unchanged. Screen Time enforcement still requires a real iPhone.

The `ios-device-test` workflow produces a development-signed IPA for a registered
iPhone. Codemagic reads `codemagic.yaml` from the root of the connected Git
repository. Use the branch that contains this project.

1. In Apple Developer, register your iPhone under Devices. Provision the app
   `com.focous.focous` and extension `com.focous.focous.ScreenTimeMonitor` on the
   same team. Enable Family Controls (Development) and assign the shared App
   Group `group.com.focous.focous` to both identifiers.
2. In Codemagic Team settings, add the matching Apple Development certificate
   and both iOS development provisioning profiles. Both profiles must include
   the iPhone. Codemagic can generate or fetch signing identities through an
   App Store Connect integration. [Codemagic signing setup](https://docs.codemagic.io/yaml-code-signing/signing-ios/)
3. Provision the additional bundle IDs under the same team.
   - `com.focous.focous.ShieldConfiguration` and `com.focous.focous.ShieldAction`
     use Family Controls and the `group.com.focous.focous` App Group.
   - `com.focous.focous.UsageReport` uses Family Controls.
   - `com.focous.focous.FocusWidget` uses the shared App Group.
   Add matching profiles for the four extension targets.
4. In Codemagic, start **FOCOUS iPhone device test** on that branch. Use the
   signed IPA in **Artifacts** with your registered-device install flow.
   Enable Developer Mode on your iPhone if prompted.
   [Codemagic device registration](https://docs.codemagic.io/testing/ios-provisioning/)

For direct development on a Mac, use Xcode 26.5 or later for Apple's shield
action API. Run `flutter pub get`, then
`flutter build ios --debug --config-only --no-codesign`. Open
`ios/Runner.xcworkspace` and select the same development team for Runner and
the extensions. TestFlight requires App Store signing for the app and all
extensions, and Apple's Family Controls distribution approval for each
target that uses that entitlement.
[Apple Family Controls setup](https://developer.apple.com/documentation/xcode/configuring-family-controls)

## Test on an iPhone

- Choose apps and start protection during onboarding. Open the usage
  report to compare today's totals and the previous seven days. Complete
  the interactive tutorial using Today and the Screen Time picker.
  Check that saving an app limit completes the tutorial.
- Start protection with a one-minute Hard Mode limit. Reach the limit, force
  quit FOCOUS, then open it again. Verify that the app selection, its limit, and
  the active shield are still present. An existing selection that the previous
  build already erased must be picked again once.
- If FOCOUS shows **Retry sync**, the latest plan is saved on the iPhone.
  Screen Time and widgets may still use an earlier plan. Retry from the
  banner or reopen FOCOUS to resync.
- Try a Reminder limit, distinct weekend limits, two apps sharing a budget,
  and a focus block that crosses midnight. Check that a delayed pause clears
  the shield after its countdown while FOCOUS remains open.
- Change the default mode and check that apps set to Default follow it.
  Reach a Hard Mode limit with unfinished work and check the FOCOUS shield.
  Complete today's and overdue steps, use the one-time five-minute break,
  and verify the app shields again and the reward cannot be claimed again.
- Leave a step unfinished, reach a limit, then use **Start 5 min** from the
  notification. Check that the timer resumes the right step. Schedule a timed
  step more than 15 minutes ahead. Expect a notification 15 minutes before,
  another at the start, and a final notification 15 minutes after if the step
  is still unfinished. Try **Later** on a notification and check the haptic
  when starting the timer. For **Hard reminder** on iOS 26 or later, allow
  alarms to replace the final notification with a ringing alarm.
  When the alarm queue fills, earlier steps take priority over later FOCOUS
  alarms. The app reserves space for urgent fallback notifications and
  requests background refresh to refill the queues. Enable notifications
  for those fallbacks. iOS controls delivery, refresh timing and vibration
  while the app is in the background.

Add **Daily Focus** to the iPhone Home Screen or Lock Screen to see a quote,
today's progress, and the next step. Settings controls the custom quotes,
palette, and refresh times used by the widget and wallpaper preview.
WidgetKit manages the widget's refresh timing.

iOS Screen Time can notify at the first minute of the day's app use and at
the configured usage milestones. These milestones track total
usage, so they can span multiple visits. A shield's start action opens
FOCOUS directly on iOS 26.5 or later. On older versions, tap the start
notification or open FOCOUS within two minutes when notifications are off.
Android can also observe
app opens and show nudges during a continuous visit. The earned break runs
for five minutes from the tap and leaves scheduled focus blocks in effect.
