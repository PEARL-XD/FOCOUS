# FOCOUS

FOCOUS is a Flutter goal planner and distraction limiter. Set a target, plan
weekly steps, and choose how the app should respond to distractions. This is a
development build using the working name.

## Run locally

- Open this directory in Android Studio or run `flutter pub get` from the terminal.
- Run `flutter run -d <device-id>` for a connected Android device or emulator.
- Run `flutter analyze` and `flutter test` to check the project.
- Use macOS and Xcode to build the iOS target.

## Try the Android flows

1. Set a target on Today. Add a small step and try the five-minute timer.
2. In Week, add a scheduled step, mark it complete, or use Check in to make
   a step smaller or move it.
3. In Focus, add an app and choose a daily budget. Grant Usage access. Enable
   notifications for Reminder Mode or Display over apps for Hard Mode, then start
   protection.
4. Reminder Mode sends an opening nudge with a cooldown and another nudge at
   the configured limit. Hard Mode displays a blocking screen when the limit is
   reached. It opens FOCOUS to start a step or manage the rule. Daily budgets
   reset at local midnight.
5. In Settings, opt in to a weekly check-in or apply a wallpaper. The Android
   wallpaper can refresh once or twice per day. Android can defer scheduled
   reminders and wallpaper updates when the device is idle.

Targets, tasks, and limits stay on the device. The Android monitor runs as a
user-started foreground service. Android permissions, system settings, and
device-specific background behavior govern whether it can continue running.
Open FOCOUS after a restart to resume monitoring. Verify the foreground-service
declaration and permission disclosures when preparing a Google Play submission.

## Build the iPhone preview on Codemagic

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
3. In Codemagic, start **FOCOUS iPhone device test** on that branch. Use the
   signed IPA in **Artifacts** with your registered-device install flow.
   Enable Developer Mode on your iPhone if prompted.
   [Codemagic device registration](https://docs.codemagic.io/testing/ios-provisioning/)

For direct development on a Mac, run `flutter pub get`, then
`flutter build ios --debug --config-only --no-codesign`. Open
`ios/Runner.xcworkspace` and select the same development team for Runner and
ScreenTimeMonitor. TestFlight requires App Store signing and Apple's Family
Controls distribution approval for both targets.
[Apple Family Controls setup](https://developer.apple.com/documentation/xcode/configuring-family-controls)

## Test on an iPhone

- Complete the interactive tutorial using Today and the Screen Time picker.
  Check that saving an app limit completes the tutorial.
- Start protection with a one-minute Hard Mode limit. Reach the limit, force
  quit FOCOUS, then open it again. Verify that the app selection, its limit, and
  the active shield are still present. An existing selection that the previous
  build already erased must be picked again once.
- Try a Reminder limit, distinct weekend limits, two apps sharing a budget,
  and a focus block that crosses midnight. Check that a delayed pause clears
  the shield after its countdown while FOCOUS remains open.
- Leave a step unfinished, reach a limit, then use **Start 5 min** from the
  notification. Check that the timer resumes the right step. Try **Later** on a
  scheduled step notification. Listen for the reminder at the scheduled start
  time and feel the haptic when starting the timer. On iOS 26 or later, grant
  alarm access and check the stronger hard alarm 15 minutes after the step's
  scheduled time. iOS controls alert vibration while the app is in the
  background. Check Settings → Sounds & Haptics if those alerts are quiet.

iOS uses Apple's shield and sends recovery nudges when a usage limit is
reached. Android also shows nudges on app opens and can start a step from
the blocking overlay. On iOS, Settings exports the wallpaper for manual
application, and the onboarding usage history remains Android-only.
