# FOCOUS pre-test status

For the later Android run, see [Android emulator results](android-emulator-results.md). The notes below record the earlier review.

Review date 17 December 2026 · local branch `ios/screen-time-parity`

## Decision

Android has a locally built debug APK. iPhone changes are in source and still need an Xcode build. Neither platform has been exercised on a device during this review. A source change, a passing automated test and a device result are recorded separately below.

## Fixes and evidence

| User experience | Implementation in this checkout | Evidence and remaining verification |
| --- | --- | --- |
| Save a plan when a service fails | Android writes the plan and a retry marker together. Failed alarm, protection, Quiet Focus or widget updates are retried on reload. Flutter shows **Retry sync** while updates are pending. | Flutter tests cover the three retry messages and retaining the plan. Test a service failure and restart on Android. |
| Control a ringing alarm | Android checks the alarm notification category before and during ringing, stops if controls become unavailable, and handles dismissal. Settings links cover step pings, hard alarms, timers, weekly reminders and usage notifications. | Debug compilation and lint passed. Exercise lock screen controls, disabled categories and simultaneous alarms on a phone. |
| Review all active goals | Weekly review, carry-forward and reward requirements use active goals. A task lock takes priority. When the current goal has no due or started work, other active goals supply the next step. | Flutter covers cross-goal starts, archived work, later steps, active timers and widget completion. Android unit tests cover a task lock in another goal. |
| Handle several reminder taps | Android and iOS store queued notification and widget actions. Flutter finishes one prompt before opening the next. A device status error no longer prevents reading the inbox. | Flutter tests cover the hard quote, queued second action and failed status read. A native iOS queue test awaits Xcode. |
| Recover failed iPhone reminders | Timers, weekly check-ins and step notifications reconcile together. Unexpected failures show a retry warning. Retries run after 3, 30 and 120 seconds while the app can run. AlarmKit falls back to notifications when slots are full. | Flutter tests cover the warning and retry UI. Confirm real scheduling, permission changes and background delivery on iPhone. |
| Restore a shield after a bonus | iOS rounds the system deadline up to the next whole second while keeping the logical five-minute deadline. The matching callback ends the break while preserving today's redemption. An old callback cannot end a different break. | Native iOS expiry and eligibility tests are written. Test once-only redemption with FOCOUS closed on iPhone. |
| Keep Android reminder commands private | A non-exported activity receives internal actions. The public launcher ignores command extras. | Checked the merged debug manifest and native entry points. Exercise cold and warm notification launches on Android. |

## Other changes in this review

- Progress uses the day of each move and splits timers at weekly boundaries. Old counts without dates are displayed separately. Flutter tests cover both cases.
- Onboarding keeps a guidance line for follow-up nudges. Custom reminders take precedence. Personal goal reasons are used in the in-app quote dialog. The survey choices themselves are omitted from the saved plan.
- Widgets keep unacknowledged completions for active steps even after a week away. The iPhone widget, Android widget, shield and wallpaper use the same active-goal fallback. The iOS widget merge test awaits Xcode.
- Android excludes time spent behind the website overlay from browser usage. Chrome is the default. Chrome Beta, Brave and Edge require explicit opt-in. Check the visible address bar in each installed browser. Hidden or incompatible address fields cannot be matched.
- Short scheduled blocks on iPhone use a padded monitoring interval and a [Screen Time warning](https://developer.apple.com/documentation/deviceactivity/deviceactivityschedule/warningtime) at the intended start. The saved schedule controls the actual block, including across midnight. The Android boundary test passed. Native iOS timing still requires verification.
- iPhone Reminder Mode checkpoints continue up to eight hours or a longer configured limit. Live tracking still requires manual start or Shortcuts automation. Background reminder refresh requests now account for upcoming gaps in the queue.

## Checks

| Check | Result |
| --- | --- |
| Flutter analysis | No issues |
| Flutter tests | 28 passed, including 12 in [reliability_test.dart](../test/reliability_test.dart) |
| [Android unit tests](../android/app/src/test/kotlin/com/focous/focous/ProtectionRulesTest.kt) | 3 passed, covering daily limits, shared budgets, overnight blocks and task-lock precedence |
| Android debug build | APK built. Android SDK signature verification passed. |
| Android lint | 0 errors and 22 warnings. 17 Kotlin style suggestions, two widget attributes for newer Android versions, a redundant resource qualifier, an unused launcher resource and a newer test-only dependency. |
| Swift source and project | Parsed 14 Swift files with a Swift grammar. Inspected the five embedded extensions, source membership, sound files, app groups and entitlement declarations. This does not check Swift types, signing or runtime behavior. |
| [Native iOS tests](../ios/RunnerTests/RunnerTests.swift) | Eight tests present. Unrun on Windows. |
| Codemagic | YAML and shell syntax checked locally. No build triggered or app uploaded. |

The Android manifest has one targeted lint exception for [usage access](https://developer.android.com/reference/android/Manifest.permission#PACKAGE_USAGE_STATS). Android lets the user grant this through Settings. FOCOUS checks access at runtime.

## Repeat the checks

- On Windows, [check-android.ps1](../tool/check-android.ps1) runs Flutter checks, produces the debug APK and runs Android tests and lint. It normalizes the two generated Windows SDK paths for lint. Build output is under `build/app/outputs/flutter-apk`.
- The new manual [ios-preflight workflow](../codemagic.yaml) compiles the iOS app and extensions without signing, then runs RunnerTests on a simulator. It has no publishing step. A remote builder needs the full working tree, including the new files.
- Test on a signed iPhone next. Check protection after cold launch, alarm permission changes, two-minute openings under active locks, the five-minute reward, delayed pause, short overnight blocks, usage reports and widget completion. Follow the [device setup notes](../README.md#test-on-an-iphone).
- On Android check permission revocation mid-alarm, app and website shields together, boot restoration, exact alarm access, reminders while locked, and usage totals after switching apps.

iPhone widgets and exported wallpaper remain the alternatives to Android automatic wallpaper changes. iPhone Quiet Focus when closed and automatic app-open tracking require user-configured Shortcuts. Screen Time callbacks, background refresh and vibration depend on device settings and OS delivery. AI goal breakdown, purchases, store release signing and publishing are outside this repair pass.
