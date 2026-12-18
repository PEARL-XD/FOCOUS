# Android test run

17–18 December 2026 · FOCOUS Test Pixel 8 · Android API 37 · x86_64 · local debug APK

The [pre-test review](pretest-status.md) predates this run. This report separates what was observed on Android from automated checks. The emulator ran with a disposable copy of the existing virtual phone. Upgrading the old installation retained its two saved steps and two limits. A clean plan was then used for onboarding. No purchase, remote build or store upload was involved.

## Using the app

| Feature | Observation |
| --- | --- |
| First launch | Multiple answers, personalized recap, target, first step, installed app selection and the permission screens worked. The phone already had some permissions. The usage page handled a history without a complete day. |
| Guided practice | Added a one-minute step, started the timer and added a Chrome limit through the actual controls. The timer finished and posted a notification. |
| Opening pause | Chose the two-minute option, left the app, and got a new pause on returning. Starting the unfinished step from the prompt created a 300-second session. |
| Week and check-in | Checked off a step, reviewed unfinished work, shortened a step and moved it to tomorrow. Applied a saved template twice without duplicating steps and returned to today. |
| Goals and habits | Created a second goal, switched goals, added a repeating habit, checked off an occurrence and saw a one-day streak. Editing the series kept the completed entry. Archived and restored the goal. |
| Missed work | Opened an over-limit app with an unfinished step. The quote, custom message, correct step and recovery action appeared. Starting it opened a five-minute timer. Marking it done ended the timer. |
| Earned time | Completing the last step made the one-time break available. Redeeming it opened Clock and the notification showed five minutes of earned time. |

## Timed checks

Some tests loaded a prepared plan into the debug app to place deadlines close together. Android still delivered the alarms, tracked real foreground use and displayed the actual notifications and overlays. A prepared plan verifies device behavior separately from the form used to create it.

- Before and after reminders appeared. Two hard reminders due together were handled one at a time. Both dismissals showed a ten-second quote. A gentle Later action showed a quote without ending an unrelated timer. Starting five minutes from a notification asked before switching timers.
- Two wallpaper updates changed the Android wallpaper ID twice while another app was in front. The weekly check-in appeared, and both check-in times and the next wallpaper refresh were rescheduled. Android can batch these deliveries.
- The first continuous-use test failed. Clock showed the five-minute warning but stayed usable after six minutes. Android reported a brief launcher visit while Clock was still resumed. The tracker now remembers resumed activities, charges only the front one, and returns to the previous visit when the launcher leaves. Reopening Clock after rebuilding immediately enforced its six-minute limit.
- The opening reminder duplicated a time balance that went stale as the live notification advanced. Only the monitor shows the ongoing balance now. A custom time-check message keeps the next step and recovery action visible.
- The weekly card, date navigation and settings selectors could overflow at small widths with larger text. The app now wraps the count and navigation label and gives the selectors the width of the card. Completed steps no longer offer move or shrink actions until reopened. Minute, step and protection counts use singular labels for one.
- The repeat used Calendar from zero with a six-minute daily allowance. The live notification counted from zero used and six left to six used and zero left. The five-minute popup included “Write the opening”, the custom line and “Try 5 more minutes”. The hard shield appeared automatically at the limit. The home wallpaper showed the same step with the second custom quote.

## Protection checks

| Scenario | Android result |
| --- | --- |
| Expired reward | After five minutes, Clock was blocked again on reopening. No second reward was offered. Added a reminder to keep the limit in this state when no custom message is set. |
| Two apps share one budget | Clock use exhausted the shared pool. Chrome showed the shared-budget lock. Clock's per-app Reminder Mode override let it open with a budget warning. |
| Opening pause after the daily limit | The pause still appeared in Reminder Mode. Choosing two minutes let Clock open with a separate message that its daily limit was reached. |
| Two-minute expiry | Left Clock open continuously. The opening pause returned after the allowance ran out. |
| Carry and task lock | An overdue step moved to today on launch. The task lock overrode Reminder Mode and the opening pass. The five-minute action started the correct task. Completing it restored the normal opening pause. |
| Quiet Focus | The operating system entered priority mode during a short focus block and returned to normal at expiry. Chrome became usable without reopening FOCOUS. |
| Scheduled block and delayed pause | Chrome showed the scheduled block even in Reminder Mode. While FOCOUS was in the background the block and quiet mode stayed on during the 15-second pause delay and both ended at expiry. Restart and cancel-pause controls also worked. |
| Protection stats | The screen showed nine blocked visits and no fabricated historical comparison. Separate Flutter checks cover the two complete seven-day periods, sparse records and the current partial day. |

## Follow-up on 18 December

The disposable Pixel session had closed. Testing resumed on a new temporary copy of the same emulator.

- Website protection opened the Android Accessibility disclosure. In signed-out Chrome the selected example domain showed the website shield. Go home removed it and reopening Chrome restored it. The Android window manager and a screenshot confirmed the shield even though the automated text reader saw the page underneath.
- Added Daily Focus from the Pixel widget picker. Start 5 min opened the correct step with a 300-second timer. Mark done ended the timer and refreshed the widget to one done and zero left. Tapping the card opened Today. Week showed one completed step and Progress recorded the short session.
- With notifications denied, the app showed partial protection. A hard reminder fell back to an actionable popup without an uncontrolled ringing service. Start 5 min worked. Restoring notification access brought protection back.
- A hard alarm started while the display was asleep. Removing notification access while ringing stopped its service. The alarm controls did not reappear automatically after waking the display. The service now retries the popup while ringing and the popup waits for unlock.
- Week Progress previously hid the usage section when Android had no complete history. It now explains the empty state, with separate loading, access-error and average states.

## Retests and rule editing

| Feature | Verified result |
| --- | --- |
| Wake and start | With the updated build the hard reminder began during sleep. After wake and unlock, the popup offered Start step, Start 5 min and Dismiss. Start step stopped the alarm service and launched a full 17-minute session. |
| Reboot | The Pixel restarted with a new boot ID. Before opening FOCOUS, the monitor was running, Android had the timer alarm and Chrome showed the correct opening pause. Starting the same step kept its original end time. |
| Usage history | With no complete day, Week now displays an explanation. An automated check verifies the average for a recorded day. |
| Weekly schedule | Enabled carry-forward and both check-ins from Settings. Android scheduled separate Sunday and Wednesday reminders. |
| Wallpaper controls | A manual lock-screen change left the home wallpaper unchanged. Two custom quotes saved. Selecting both screens and twice-daily updates changed the wallpaper. Android recreated the current screen when the system colors changed, initially returning the user to Today. After adding state restoration, two further palette changes kept the wallpaper controls visible in Settings. The setup guide could also be opened and closed without replacing the saved plan. |
| Rule creation | Created a shared budget with separate weekday and weekend allowances. Saved a recurring 9–11 AM block for Chrome on Monday through Saturday. The limit form rejected zero weekend minutes and saved 15 weekday minutes, 35 weekend minutes, Reminder Mode and firm wording for Clock. A manual focus block restricted Clock until End focus block was tapped. |
| Removing a member | Removing Chrome took it out of the schedule and shared budget. The schedule kept its times with no app selected. The shared limit still applied to Clock but its editor initially prevented edits. The fix allows the existing last member to keep its cap and explains why. After reinstalling, changing that budget to 12 minutes updated Clock's notification. New shared budgets still require two apps. |
| Scheduled run | Entered a 30-minute run for the next day at 5 AM with a hard reminder. Android scheduled 4:50, 5:10 and 5:15 AM. Confirming removal of the test step canceled all three pending alarms. Actual delivery was exercised separately with near-term reminders. |

## Final automated checks

- Flutter analysis reported no issues. All 38 Flutter tests and nine native Android tests passed. The Android debug APK built. Android lint reported zero errors and 22 warnings. The warnings concern Kotlin conveniences, dependency versions, SDK checks, attributes and a resource.
- Native checks cover overlapping activity events, a real app switch, screen-off, handoffs, default ten- and twenty-minute checkpoints, time behind a shield, weekend budgets and overnight scheduling. The real continuous session used a five-minute warning and six-minute limit.
- [Repeat the local checks](../tool/check-android.ps1). The build and device captures stay in the ignored build directory.

## Scope

One Android emulator cannot verify a real phone's vibration strength, alarm loudness, manufacturer battery restrictions or every Android version. No week-long observation, full weekend, separate ten-minute physical session, additional browser variants or iPhone run was performed. Some alarm and restriction scenarios used prepared test data. This is a debug build for Android testing.

## Handoff

Closed the disposable session and reopened the normal FOCOUS Test Pixel 8. The final in-place install retained the original goal, both step IDs and titles, both protected apps and their limit values. The Today page showed active protection for two apps. No sample task or QA permission change was applied to the regular Pixel.
