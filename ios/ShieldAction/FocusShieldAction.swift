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
    guard var state = try? ScreenTimeStorage.read() else { completionHandler(.close); return }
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
    guard let rule = state.rules.first(where: { $0.application == application }),
          let reason = state.shield(for: rule, plan: plan, at: now) else {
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
    if case .openingPause(let step) = reason {
      switch action {
      case .secondaryButtonPressed:
        do {
          completionHandler(try ScreenTimeStorage.allowOpening(for: application) ? .none : .defer)
        } catch {
          logger.error("Could not start the opening pass: \(error.localizedDescription, privacy: .private)")
          completionHandler(.defer)
        }
      case .primaryButtonPressed:
        sendStep(step, opening: true, tappedAt: now,
                 completionHandler: completionHandler)
      default:
        completionHandler(.close)
      }
      return
    }

    ProtectionHistory.recordShieldAction(at: now)
    guard action == .primaryButtonPressed else { completionHandler(.close); return }
    do {
      if try ScreenTimeStorage.redeem(for: application) {
        completionHandler(.none)
        return
      }
    } catch {
      logger.error("Could not start earned time: \(error.localizedDescription, privacy: .private)")
      completionHandler(.defer)
      return
    }

    sendStep(state.nextStep(for: plan, at: now), opening: false, tappedAt: now,
             completionHandler: completionHandler)
  }

  private func sendStep(_ step: RecoveryPlan.Step?, opening: Bool, tappedAt: Date,
                        completionHandler: @escaping (ShieldActionResponse) -> Void) {
    guard let step else {
      completionHandler(.close)
      return
    }
    let action = opening ? "quickStep" : "focusStep"
    let command = "\(action):\(step.id)"
    let identifier = "focous.shield-start"
    let notices = UNUserNotificationCenter.current()
    if #available(iOS 26.5, *), recordAction(command, tappedAt: tappedAt) {
      notices.removePendingNotificationRequests(withIdentifiers: [identifier])
      notices.removeDeliveredNotifications(withIdentifiers: [identifier])
      completionHandler(.openParentalControlsApp)
      return
    }

    let content = UNMutableNotificationContent()
    content.title = opening ? "Start my next step" : "Start 5 minutes"
    content.sound = ReminderTone.reminder.notificationSound
    content.body = step.title
    content.categoryIdentifier = "focous.recovery"
    content.userInfo = ["stepId": step.id, "action": action]
    let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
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
