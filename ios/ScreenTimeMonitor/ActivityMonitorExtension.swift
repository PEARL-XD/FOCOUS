import DeviceActivity
import Foundation
import UserNotifications
import os

final class ActivityMonitorExtension: DeviceActivityMonitor {
  private let logger = Logger(subsystem: "com.focous.focous", category: "ScreenTimeMonitor")

  override func intervalDidStart(for activity: DeviceActivityName) {
    super.intervalDidStart(for: activity)
    guard ScreenTimeStorage.owns(activity) else { return }
    update { _ in }
  }

  override func intervalDidEnd(for activity: DeviceActivityName) {
    super.intervalDidEnd(for: activity)
    guard ScreenTimeStorage.owns(activity) else { return }
    update { _ in }
  }

  override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
    super.eventDidReachThreshold(event, activity: activity)
    guard ScreenTimeStorage.owns(activity) else { return }
    var nudge: ScreenTimeNudge?
    let saved = update { state in
      nudge = state.record(event)
    }
    if saved, let nudge { notify(nudge, event: event) }
  }

  private func notify(_ nudge: ScreenTimeNudge, event: DeviceActivityEvent.Name) {
    let content = UNMutableNotificationContent()
    content.title = nudge.title
    let tone: ReminderTone = nudge.hard ? .urgent : .reminder
    content.sound = tone.notificationSound
    if let step = ScreenTimeStorage.recoveryStep(at: Date()) {
      content.categoryIdentifier = "focous.recovery"
      content.body = step.started == true
        ? "Try 5 more minutes on \(step.title)." : "Give \(step.title) just 5 minutes."
      content.userInfo = ["stepId": step.id, "action": "focusStep"]
    } else {
      guard !nudge.hard else { return }
      content.body = "Take a moment to decide where you want your time to go."
      content.userInfo = ["action": "focus"]
    }
    content.userInfo["urgentCue"] = nudge.hard
    let request = UNNotificationRequest(identifier: "focous.limit.\(event.rawValue)",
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
