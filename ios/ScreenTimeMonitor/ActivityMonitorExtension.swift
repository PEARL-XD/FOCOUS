import DeviceActivity
import Foundation
import UserNotifications
import os

final class ActivityMonitorExtension: DeviceActivityMonitor {
  private let logger = Logger(subsystem: "com.focous.focous", category: "ScreenTimeMonitor")

  override func intervalDidStart(for activity: DeviceActivityName) {
    super.intervalDidStart(for: activity)
    if activity == ScreenTimeStorage.openingDeadlineActivity {
      _ = update { _ in }
      return
    }
    guard ScreenTimeStorage.owns(activity) || ScreenTimeStorage.isEarnedTimer(activity) ||
      ScreenTimeStorage.isOpeningTimer(activity) else { return }
    var observingBudget = false
    let saved = update { state in
      observingBudget = ScreenTimeStorage.isDailyActivity(activity) &&
        state.enabled && !state.rules.isEmpty
    }
    if saved, observingBudget { ProtectionHistory.recordBudgetDay(at: Date(), hit: false) }
  }

  override func intervalWillEndWarning(for activity: DeviceActivityName) {
    super.intervalWillEndWarning(for: activity)
    guard activity.rawValue.hasPrefix("focous.block.") else { return }
    _ = update { _ in }
  }

  override func intervalDidEnd(for activity: DeviceActivityName) {
    super.intervalDidEnd(for: activity)
    if activity == ScreenTimeStorage.openingDeadlineActivity {
      _ = update { _ in }
      return
    }
    let isOpeningTimer = ScreenTimeStorage.isOpeningTimer(activity)
    let isPauseTimer = ScreenTimeStorage.isPauseTimer(activity)
    let isUsageVisit = ScreenTimeStorage.isUsageVisit(activity)
    guard ScreenTimeStorage.owns(activity) || ScreenTimeStorage.isEarnedTimer(activity) ||
      isOpeningTimer else { return }
    var pauseStillPending = false
    let saved = update { state in
      if ScreenTimeStorage.isEarnedTimer(activity) { state.finishEarnedBreak(for: activity) }
      if isOpeningTimer, state.openingPass?.activity == activity { state.openingPass = nil }
      if isUsageVisit, state.usageVisit?.activity == activity { state.usageVisit = nil }
      if isPauseTimer, let deadline = state.pauseAt {
        pauseStillPending = ScreenTimeStorage.pauseActivity(endingAt: deadline) == activity
      }
    }
    let finished = ScreenTimeStorage.isEarnedTimer(activity) || ScreenTimeStorage.isQuickFocusTimer(activity) ||
      isOpeningTimer || isUsageVisit || (isPauseTimer && !pauseStillPending)
    if saved, finished {
      let center = DeviceActivityCenter()
      if center.activities.contains(activity) { center.stopMonitoring([activity]) }
    }
    if saved, isUsageVisit || isPauseTimer { refreshUsageActivity() }
  }

  override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
    super.eventDidReachThreshold(event, activity: activity)
    guard ScreenTimeStorage.owns(activity) else { return }
    var nudge: ScreenTimeNudge?
    let saved = update { state in
      if #available(iOS 17.4, *), ScreenTimeStorage.isUsageVisit(activity) {
        nudge = state.recordVisit(event, activity: activity)
      } else if ScreenTimeStorage.isDailyActivity(activity) {
        nudge = state.record(event)
      }
    }
    if saved { refreshUsageActivity() }
    if saved, let nudge {
      if nudge.hitBudget { ProtectionHistory.recordBudgetDay(at: Date(), hit: true) }
      let notice = ScreenTimeStorage.isUsageVisit(activity) ? activity.rawValue : event.rawValue
      notify(nudge, identifier: notice)
    }
  }

  private func refreshUsageActivity() {
    if #available(iOS 16.2, *) { Task { await ScreenTimeStorage.syncUsageActivity() } }
  }

  private func notify(_ nudge: ScreenTimeNudge, identifier: String) {
    let content = UNMutableNotificationContent()
    content.title = nudge.title
    let tone: ReminderTone = nudge.hard ? .urgent : .reminder
    content.sound = tone.notificationSound
    let message = nudge.prompt ?? ScreenTimeStorage.plan()?.motivationPrompt
    let now = Date()
    if let step = ScreenTimeStorage.recoveryStep(at: now), step.day <= RecoveryPlan.dayKey(now) {
      content.categoryIdentifier = "focous.recovery"
      let prompt = step.started == true
        ? "Try 5 more minutes on \(step.title)." : "Give \(step.title) just 5 minutes."
      content.body = [nudge.usage, prompt, message].compactMap { $0 }.joined(separator: "\n")
      content.userInfo = ["stepId": step.id, "action": "focusStep"]
    } else {
      content.body = nudge.usage
      content.userInfo = ["action": "focus"]
    }
    content.userInfo["urgentCue"] = nudge.hard
    let request = UNNotificationRequest(identifier: "focous.limit.\(identifier)",
                                        content: content, trigger: nil)
    UNUserNotificationCenter.current().add(request) { [logger] error in
      if let error {
        logger.error("Could not send a limit reminder: \(error.localizedDescription, privacy: .private)")
      }
    }
  }

  @discardableResult
  private func update(_ mutate: (inout ScreenTimeState) -> Void) -> Bool {
    do {
      _ = try ScreenTimeStorage.update(mutate)
      return true
    } catch {
      logger.error("Could not update daily shields: \(error.localizedDescription, privacy: .private)")
      return false
    }
  }
}
