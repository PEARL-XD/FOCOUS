import AlarmKit
import AppIntents
import Flutter
import SwiftUI
import UIKit
import UserNotifications
import os

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let planKey = "focous.plan"
  private let notices = UNUserNotificationCenter.current()
  private let checkInDelegate = CheckInDelegate()
  private var pendingAction: String?
  private var channel: FlutterMethodChannel?
  private var sharedPlan: String?
  private var alarmWork: Task<Void, Never>?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    checkInDelegate.onOpen = { [weak self] action in
      self?.pendingAction = action
      self?.channel?.invokeMethod("actionReady", arguments: nil)
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(alarmActionReady), name: .focousAlarmAction, object: nil
    )
    notices.delegate = checkInDelegate
    notices.setNotificationCategories([
      UNNotificationCategory(
        identifier: "focous.step",
        actions: [
          UNNotificationAction(identifier: "startStep", title: "Start step", options: [.foreground]),
          UNNotificationAction(identifier: "quickStep", title: "Start 5 min", options: [.foreground]),
          UNNotificationAction(identifier: "later", title: "Later", options: [.foreground]),
        ],
        intentIdentifiers: []
      ),
      UNNotificationCategory(
        identifier: "focous.recovery",
        actions: [UNNotificationAction(identifier: "focusStep", title: "Start 5 min", options: [.foreground])],
        intentIdentifiers: []
      )
    ])
    let reminderVersion = "focous.step-notifications.version"
    if UserDefaults.standard.integer(forKey: reminderVersion) < 2 {
      updateStepReminders(from: [:], to: currentPlan())
      UserDefaults.standard.set(2, forKey: reminderVersion)
    }
    if #available(iOS 26.0, *), AlarmManager.shared.authorizationState == .authorized {
      reconcileAlarms()
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let device = FlutterMethodChannel(
      name: "com.focous/device",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel = device
    device.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterError(code: "device", message: "The app is closing.", details: nil))
        return
      }
      self.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "load":
      let stored = UserDefaults.standard.string(forKey: planKey)
      if let stored { syncPlan(stored) }
      result(stored)
    case "save":
      guard let encoded = call.arguments as? String, let plan = decode(encoded) else {
        result(FlutterError(code: "save", message: "Invalid plan.", details: nil))
        return
      }
      let previous = currentPlan()
      UserDefaults.standard.set(encoded, forKey: planKey)
      syncPlan(encoded)
      updateStepReminders(from: previous, to: plan)
      let keys = ["checkIn", "checkInDay", "checkInHour", "checkInMinute"]
      if keys.contains(where: { (previous[$0] as? NSNumber) != (plan[$0] as? NSNumber) }) {
        scheduleCheckIn(plan)
      }
      result(nil)
    case "status":
      notices.getNotificationSettings { settings in
        Task { @MainActor in
          var device: [String: Any] = [
            "notifications": settings.authorizationStatus == .authorized ||
              settings.authorizationStatus == .provisional
          ]
          if #available(iOS 16.0, *) {
            do {
              device["screenTime"] = try await ScreenTimeController.shared.restore().platformValues
            } catch {
              device["screenTime"] = ["available": true, "error": error.localizedDescription]
            }
          }
          result(device)
        }
      }
    case "apps":
      result([])
    case "screenTime":
      openScreenTime(result)
    case "permission":
      requestNotifications(result)
    case "takeAction":
      let alarmAction = UserDefaults.standard.string(forKey: "focous.alarm-action")
      UserDefaults.standard.removeObject(forKey: "focous.alarm-action")
      let action = pendingAction ?? alarmAction
      pendingAction = nil
      result(action)
    case "wallpaper":
      shareWallpaper(result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func openScreenTime(_ result: @escaping FlutterResult) {
    guard #available(iOS 16.0, *) else {
      result(FlutterError(code: "screenTime", message: "App limits require iOS 16 or later.", details: nil))
      return
    }
    guard let top = activeController() else {
      result(FlutterError(code: "screenTime", message: "Open FOCOUS to manage app limits.", details: nil))
      return
    }
    let screen = ScreenTimeView(onNotifications: { [weak self] done in
      guard let self else { done(); return }
      self.requestNotifications { _ in done() }
    }) { [weak top] practicedLimit in
      guard let top = top else {
        result(practicedLimit)
        return
      }
      top.dismiss(animated: true) { result(practicedLimit) }
    }
    let host = UIHostingController(rootView: screen)
    host.modalPresentationStyle = .fullScreen
    top.present(host, animated: true)
  }

  private func activeController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    guard let window = scenes.first(where: { $0.activationState == .foregroundActive })?
      .windows.first(where: { $0.isKeyWindow }), var top = window.rootViewController else {
      return nil
    }
    while let presented = top.presentedViewController { top = presented }
    return top
  }

  private func requestNotifications(_ result: @escaping FlutterResult) {
    notices.getNotificationSettings { [weak self] settings in
      DispatchQueue.main.async {
        guard let self = self else {
          result(nil)
          return
        }
        if settings.authorizationStatus == .denied {
          if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
          }
          result(nil)
        } else {
          self.notices.requestAuthorization(options: [.alert, .sound]) { granted, error in
            DispatchQueue.main.async {
              if let error = error {
                result(FlutterError(code: "notifications", message: error.localizedDescription, details: nil))
                return
              }
              if granted {
                let plan = self.currentPlan()
                self.scheduleCheckIn(plan)
                self.updateStepReminders(from: [:], to: plan)
              }
              result(nil)
            }
          }
        }
      }
    }
  }

  private func scheduleCheckIn(_ plan: [String: Any]) {
    let id = "focous.checkin"
    notices.removePendingNotificationRequests(withIdentifiers: [id])
    guard plan["checkIn"] as? Bool == true else { return }
    let day = min(7, max(1, plan["checkInDay"] as? Int ?? 7))
    let hour = min(23, max(0, plan["checkInHour"] as? Int ?? 19))
    let minute = min(59, max(0, plan["checkInMinute"] as? Int ?? 0))
    let content = UNMutableNotificationContent()
    content.title = "Weekly check-in"
    content.body = "Review what got done. Finish a step, make it smaller, or move it."
    content.sound = .default
    let trigger = UNCalendarNotificationTrigger(
      dateMatching: DateComponents(hour: hour, minute: minute, weekday: day % 7 + 1),
      repeats: true
    )
    notices.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
  }

  private struct ScheduledStep: Equatable {
    let id: String
    let title: String
    let time: Date
    let hard: Bool
  }

  private func scheduledSteps(_ plan: [String: Any]) -> [String: ScheduledStep] {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    var result: [String: ScheduledStep] = [:]
    for step in plan["steps"] as? [[String: Any]] ?? [] {
      guard step["done"] as? Bool != true,
            step["started"] as? Bool != true,
            let reminder = step["reminder"] as? String,
            ["reminder", "hard"].contains(reminder),
            let id = step["id"] as? String,
            let day = step["day"] as? String,
            let minute = step["startMinute"] as? Int, (0...1439).contains(minute),
            let time = formatter.date(from: day + " " + String(format: "%02d:%02d", minute / 60, minute % 60))
      else { continue }
      result[id] = ScheduledStep(id: id, title: step["title"] as? String ?? "Your next step",
                                 time: time, hard: reminder == "hard")
    }
    return result
  }

  private func updateStepReminders(from previous: [String: Any], to current: [String: Any]) {
    let old = scheduledSteps(previous)
    let new = scheduledSteps(current)
    let phases = [-10, 10, 15]
    for id in Set(old.keys).union(new.keys) where old[id] != new[id] {
      let identifiers = phases.map { "focous.step.\(id).\($0)" }
      notices.removePendingNotificationRequests(withIdentifiers: identifiers)
      notices.removeDeliveredNotifications(withIdentifiers: identifiers)
      guard let step = new[id] else { continue }
      for (index, phase) in phases.enumerated() {
        let date = step.time.addingTimeInterval(Double(phase * 60))
        guard date > Date() else { continue }
        let content = UNMutableNotificationContent()
        content.categoryIdentifier = "focous.step"
        content.title = phase == -10 ? "Starts in 10 minutes"
          : phase == 10 ? "Ready to start your step?" : "A late start still counts"
        content.body = phase == 15 ? "A late start still moves you forward. \(step.title)" : step.title
        let quoteAction = step.hard && phase == 15 ? "hardQuote" : "promptStep"
        content.userInfo = ["stepId": id, "action": phase == 15 ? quoteAction : "viewStep",
                            "quoteAction": quoteAction]
        content.sound = .default
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        notices.add(UNNotificationRequest(identifier: identifiers[index], content: content, trigger: trigger))
      }
    }
    if old.filter({ $0.value.hard }) != new.filter({ $0.value.hard }) {
      reconcileAlarms()
    }
  }

  @objc private func alarmActionReady() {
    channel?.invokeMethod("actionReady", arguments: nil)
  }

  private func reconcileAlarms() {
    guard #available(iOS 26.0, *) else { return }
    let previous = alarmWork
    alarmWork = Task { @MainActor [weak self] in
      await previous?.value
      await self?.syncHardAlarms()
    }
  }

  @available(iOS 26.0, *)
  @MainActor
  private func syncHardAlarms() async {
    let manager = AlarmManager.shared
    let defaults = UserDefaults.standard
    let key = "focous.scheduled-alarms"
    let now = Date()
    let desired = scheduledSteps(currentPlan()).filter { $0.value.hard }
    var stored = defaults.dictionary(forKey: key) as? [String: [String: String]] ?? [:]
    let ids = Set((try? manager.alarms.map(\.id)) ?? [])
    for (stepID, record) in stored {
      let step = desired[stepID]
      let unchanged = step.map { alarmFingerprint($0) == record["fingerprint"] } ?? false
      if let id = record["id"].flatMap(UUID.init(uuidString:)), ids.contains(id) {
        if unchanged { continue }
        do {
          try manager.cancel(id: id)
        } catch {
          // Keep the record so the next reconciliation can retry cancellation.
          continue
        }
      }
      stored.removeValue(forKey: stepID)
    }
    defaults.set(stored, forKey: key)

    for step in desired.values where stored[step.id] == nil && step.time.addingTimeInterval(15 * 60) > now {
      // The regular final notification stays scheduled unless the alarm is installed.
      let alarmID = UUID()
      let start = AlarmButton(text: "Start step", textColor: .white, systemImageName: "play.fill")
      let stop = AlarmButton(text: "Later", textColor: .white, systemImageName: "xmark")
      let title = LocalizedStringResource(stringLiteral: step.title)
      let alert: AlarmPresentation.Alert
      if #available(iOS 26.1, *) {
        alert = AlarmPresentation.Alert(title: title, secondaryButton: start, secondaryButtonBehavior: .custom)
      } else {
        alert = AlarmPresentation.Alert(title: title, stopButton: stop, secondaryButton: start,
                                        secondaryButtonBehavior: .custom)
      }
      let attributes = AlarmAttributes(presentation: AlarmPresentation(alert: alert),
                                      metadata: StepAlarmMetadata(), tintColor: .green)
      let configuration = AlarmManager.AlarmConfiguration.alarm(
        schedule: .fixed(step.time.addingTimeInterval(15 * 60)), attributes: attributes,
        stopIntent: StepAlarmIntent(stepID: step.id, alarmID: alarmID, start: false),
        secondaryIntent: StepAlarmIntent(stepID: step.id, alarmID: alarmID, start: true)
      )
      do {
        _ = try await manager.schedule(id: alarmID, configuration: configuration)
        stored[step.id] = ["id": alarmID.uuidString, "fingerprint": alarmFingerprint(step)]
        defaults.set(stored, forKey: key)
        if scheduledSteps(currentPlan())[step.id] == step {
          notices.removePendingNotificationRequests(withIdentifiers: ["focous.step.\(step.id).15"])
        } else {
          reconcileAlarms()
        }
      } catch {
        let logger = Logger(subsystem: "com.focous.focous", category: "Reminders")
        logger.error("Could not schedule a hard alarm: \(error.localizedDescription, privacy: .private)")
      }
    }
  }

  private func alarmFingerprint(_ step: ScheduledStep) -> String {
    "\(step.time.timeIntervalSince1970) \(step.title)"
  }

  private func currentPlan() -> [String: Any] {
    guard let text = UserDefaults.standard.string(forKey: planKey) else { return [:] }
    return decode(text) ?? [:]
  }

  private func syncPlan(_ encoded: String) {
    guard #available(iOS 16.0, *), sharedPlan != encoded else { return }
    do {
      try ScreenTimeStorage.savePlan(encoded)
      sharedPlan = encoded
    } catch {
      let logger = Logger(subsystem: "com.focous.focous", category: "Reminders")
      logger.error("Could not share the next step with Screen Time: \(error.localizedDescription, privacy: .private)")
    }
  }

  private func decode(_ text: String) -> [String: Any]? {
    (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
  }

  private func shareWallpaper(_ result: FlutterResult) {
    guard let top = activeController() else {
      result(FlutterError(code: "wallpaper", message: "Open FOCOUS to share the wallpaper.", details: nil))
      return
    }
    let sheet = UIActivityViewController(
      activityItems: [makeWallpaper(currentPlan())], applicationActivities: nil
    )
    if let popover = sheet.popoverPresentationController {
      popover.sourceView = top.view
      popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
    }
    top.present(sheet, animated: true)
    result(nil)
  }

  private func makeWallpaper(_ plan: [String: Any]) -> UIImage {
    let quotes = [
      "There is no tomorrow.", "Give the goal five minutes.", "Keep the promise you made.",
      "Do the next hard thing.", "Make today count.", "Take the next step.",
      "You set the target. Move.", "Give this day a direction."
    ]
    let date = Date()
    let calendar = Calendar.current
    let ordinal = calendar.ordinality(of: .day, in: .year, for: date) ?? 1
    let quote = quotes[(ordinal + calendar.component(.year, from: date)) % quotes.count]
    let palette: (UIColor, UIColor)
    switch plan["wallpaperTheme"] as? String {
    case "ember": palette = (rgb(40, 24, 20), rgb(255, 163, 110))
    case "ice": palette = (rgb(22, 31, 44), rgb(174, 215, 255))
    default: palette = (rgb(23, 26, 20), rgb(213, 246, 117))
    }
    let encoded = try? JSONSerialization.data(withJSONObject: plan)
    let next = encoded.flatMap { try? JSONDecoder().decode(RecoveryPlan.self, from: $0) }
    let step = next?.next(at: date)?.title ?? plan["goal"] as? String ?? ""
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    return UIGraphicsImageRenderer(size: CGSize(width: 1080, height: 2400), format: format).image { context in
      palette.0.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 1080, height: 2400))
      palette.1.setFill()
      context.fill(CGRect(x: 108, y: 895, width: 137, height: 14))
      func draw(_ value: String, _ y: CGFloat, _ size: CGFloat, _ color: UIColor, _ weight: UIFont.Weight) -> CGFloat {
        let attrs: [NSAttributedString.Key: Any] = [
          .font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color
        ]
        let value = value as NSString
        let flags: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let h = ceil(value.boundingRect(with: CGSize(width: 850, height: 700), options: flags,
                                        attributes: attrs, context: nil).height)
        value.draw(with: CGRect(x: 108, y: y, width: 850, height: h), options: flags,
                   attributes: attrs, context: nil)
        return y + h
      }
      _ = draw("FOCOUS", 951, 33, palette.1, .bold)
      let bottom = draw(quote, 1040, 96, .white, .heavy)
      if !step.isEmpty {
        _ = draw("YOUR NEXT STEP", bottom + 87, 30, palette.1, .bold)
        _ = draw(step, bottom + 147, 51, .white, .medium)
      }
    }
  }

  private func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> UIColor {
    UIColor(red: red / 255, green: green / 255, blue: blue / 255, alpha: 1)
  }
}

private extension Notification.Name {
  static let focousAlarmAction = Notification.Name("focous.alarm-action-ready")
}

@available(iOS 26.0, *)
private struct StepAlarmMetadata: AlarmMetadata {}

@available(iOS 26.0, *)
struct StepAlarmIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Open a FOCOUS step"
  static let openAppWhenRun = true
  static let isDiscoverable = false

  @Parameter(title: "Step ID") var stepID: String
  @Parameter(title: "Alarm ID") var alarmID: String
  @Parameter(title: "Start step") var start: Bool

  init() {}

  init(stepID: String, alarmID: UUID, start: Bool) {
    self.stepID = stepID
    self.alarmID = alarmID.uuidString
    self.start = start
  }

  @MainActor
  func perform() async throws -> some IntentResult {
    if start, let id = UUID(uuidString: alarmID) { try? AlarmManager.shared.stop(id: id) }
    UserDefaults.standard.set("\(start ? "startStep" : "hardQuote"):\(stepID)", forKey: "focous.alarm-action")
    NotificationCenter.default.post(name: .focousAlarmAction, object: nil)
    return .result()
  }
}

private final class CheckInDelegate: NSObject, UNUserNotificationCenterDelegate {
  var onOpen: ((String) -> Void)?

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if #available(iOS 14.0, *) {
      completionHandler([.banner, .sound])
    } else {
      completionHandler([.alert, .sound])
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let request = response.notification.request
    if request.identifier == "focous.checkin" &&
       response.actionIdentifier == UNNotificationDefaultActionIdentifier {
      DispatchQueue.main.async { self.onOpen?("week") }
    } else if let id = request.content.userInfo["stepId"] as? String {
      let action: String?
      switch response.actionIdentifier {
      case "startStep", "quickStep", "focusStep": action = response.actionIdentifier
      case "later": action = request.content.userInfo["quoteAction"] as? String
      default: action = request.content.userInfo["action"] as? String
      }
      if let action = action {
        DispatchQueue.main.async { self.onOpen?("\(action):\(id)") }
      }
    } else if request.content.userInfo["action"] as? String == "focus" {
      DispatchQueue.main.async { self.onOpen?("focus") }
    }
    completionHandler()
  }
}

