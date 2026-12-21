import ManagedSettings
import UserNotifications
import os

final class FocusShieldAction: ShieldActionDelegate {
  private let logger = Logger(subsystem: "com.focous.focous", category: "ShieldAction")

  override func handle(
    action: ShieldAction, for application: ApplicationToken,
    completionHandler: @escaping (ShieldActionResponse) -> Void
  ) {
    let now = Date()
    guard var state = try? ScreenTimeStorage.read() else {
      if action == .primaryButtonPressed {
        openFocous(tappedAt: now, completionHandler: completionHandler)
      } else {
        completionHandler(.close)
      }
      return
    }
    if let deadline = state.pauseAt, deadline <= now {
      // Reconcile the shield if a tap reaches us before the monitor's end callback.
      do {
        state = try ScreenTimeStorage.update()
      } catch {
        logger.error("Could not apply the scheduled pause: \(error.localizedDescription, privacy: .private)")
      }
    }
    state.advance(to: now)
    let plan = ScreenTimeStorage.plan()
    guard let rule = state.rules.first(where: { $0.application == application }) else {
      if action == .primaryButtonPressed {
        openFocous(tappedAt: now, completionHandler: completionHandler)
      } else {
        completionHandler(.close)
      }
      return
    }
    guard let reason = state.shield(for: rule, plan: plan, at: now) else {
      // A stale sheet can outlive a completed step or an edited rule.
      do {
        let refreshed = try ScreenTimeStorage.update()
        let stillBlocked = refreshed.shieldedApps(at: Date()).contains(application)
        completionHandler(stillBlocked ? .defer : .none)
      } catch {
        logger.error("Could not refresh a stale shield: \(error.localizedDescription, privacy: .private)")
        completionHandler(.close)
      }
      return
    }
    switch reason {
    case .openingPause: break
    default:
      ProtectionHistory.recordShieldAction(at: now)
    }
    switch action {
    case .secondaryButtonPressed:
      do {
        let granted: Bool
        switch reason {
        case .openingPause: granted = try ScreenTimeStorage.allowOpening(for: application)
        case .dailyLimit, .sharedBudget: granted = try ScreenTimeStorage.redeem(for: application)
        default: granted = false
        }
        completionHandler(granted ? .none : .defer)
      } catch {
        logger.error("Could not grant time: \(error.localizedDescription, privacy: .private)")
        completionHandler(.defer)
      }
    case .primaryButtonPressed:
      if let step = reason.recoveryStep(in: plan, at: now) {
        reviewStep(step, tappedAt: now, completionHandler: completionHandler)
      } else {
        openFocous(tappedAt: now, completionHandler: completionHandler)
      }
    default:
      completionHandler(.close)
    }
  }

  private func openFocous(tappedAt: Date, completionHandler: (ShieldActionResponse) -> Void) {
    clearStepNotification()
    _ = recordAction("focus", tappedAt: tappedAt)
    if #available(iOS 26.5, *) {
      completionHandler(.openParentalControlsApp)
    } else {
      completionHandler(.close)
    }
  }

  private let stepNotification = "focous.shield-start"

  private func clearStepNotification() {
    let notices = UNUserNotificationCenter.current()
    notices.removePendingNotificationRequests(withIdentifiers: [stepNotification])
    notices.removeDeliveredNotifications(withIdentifiers: [stepNotification])
  }

  private func reviewStep(_ step: RecoveryPlan.Step, tappedAt: Date,
                          completionHandler: @escaping (ShieldActionResponse) -> Void) {
    let action = "reviewShieldStep"
    let command = "\(action):\(step.id)"
    let notices = UNUserNotificationCenter.current()
    if #available(iOS 26.5, *), recordAction(command, tappedAt: tappedAt) {
      clearStepNotification()
      completionHandler(.openParentalControlsApp)
      return
    }

    let content = UNMutableNotificationContent()
    content.title = "Review your next step"
    content.sound = ReminderTone.reminder.notificationSound
    content.body = step.title
    content.userInfo = ["stepId": step.id, "action": action]
    let request = UNNotificationRequest(identifier: stepNotification, content: content, trigger: nil)
    notices.getNotificationSettings { settings in
      let allowed = [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus)
      let visible = [settings.alertSetting, settings.notificationCenterSetting, settings.lockScreenSetting].contains(.enabled)
      guard allowed && visible else {
        _ = self.recordAction(command, tappedAt: tappedAt)
        completionHandler(.close)
        return
      }
      notices.add(request) { error in
        _ = self.recordAction(error == nil ? nil : command, tappedAt: tappedAt)
        completionHandler(.close)
      }
    }
  }

  private func recordAction(_ pending: String?, tappedAt: Date) -> Bool {
    do {
      try ScreenTimeStorage.recordPendingShieldAction(pending, tappedAt: tappedAt)
      return true
    } catch {
      logger.error("Could not save the shield action: \(error.localizedDescription, privacy: .private)")
      return false
    }
  }
}
