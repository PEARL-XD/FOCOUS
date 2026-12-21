import AlarmKit
import ActivityKit
import AppIntents
import BackgroundTasks
import Flutter
import SwiftUI
import UIKit
import UserNotifications
import WidgetKit
import os

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private static let stepRefreshID = "com.focous.focous.step-reminders-refresh"
  private let planKey = "focous.plan"
  private let notices = UNUserNotificationCenter.current()
  private let checkInDelegate = CheckInDelegate()
  private var reminderSyncPending = UserDefaults.standard.bool(forKey: "focous.reminderSyncPending")
  private var reminderRetry: Task<Void, Never>?
  private var retryCount = 0
  private var channel: FlutterMethodChannel?
  private var sharedPlan: String?
  private var planSyncPending = false
  private let alarmRecordsKey = "focous.scheduled-alarms"
  private var stepNoticeWork: Task<Bool, Never>?
  private var reminderBackgroundTask: UIBackgroundTaskIdentifier = .invalid
  private var requestedRefresh: Date?
  private var lastNotificationAccess: Bool?
  private var lastNoticeRefresh = Date.distantPast
  private var lastAlarmAuthorization: Bool?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    _ = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.stepRefreshID, using: nil) { [weak self] task in
      Task { @MainActor in
        guard let self else { task.setTaskCompleted(success: false); return }
        self.refreshStepReminders(task)
      }
    }
    checkInDelegate.onOpen = { action in
      Task { @MainActor in WidgetPlanStore.enqueue(action) }
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(alarmActionReady), name: WidgetPlanStore.actionReady, object: nil
    )
    NotificationCenter.default.addObserver(self, selector: #selector(refreshQuietFocus),
                                           name: UIApplication.didBecomeActiveNotification, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(refreshQuietFocus),
                                           name: UIApplication.significantTimeChangeNotification, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(rescheduleAfterTimeChange),
                                           name: UIApplication.significantTimeChangeNotification, object: nil)
    let launched = super.application(application, didFinishLaunchingWithOptions: launchOptions)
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
    let plan = currentPlan()
    if #available(iOS 26.0, *) {
      lastAlarmAuthorization = AlarmManager.shared.authorizationState == .authorized
    }
    updateStepReminders(from: plan, to: plan)
    return launched
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if #available(iOS 16.0, *),
       let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "FOCOUSProtectedUsage") {
      registrar.register(ProtectedUsageSummaryFactory(), withId: "com.focous/protected-usage")
    }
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
      guard let stored = UserDefaults.standard.string(forKey: planKey) else { result(nil); return }
      let merged = syncPlan(stored)
      if merged != stored { persistPlan(merged) }
      else if reminderSyncPending { retryCurrentReminders() }
      result(merged)
    case "save":
      guard let encoded = call.arguments as? String, decode(encoded) != nil else {
        result(FlutterError(code: "save", message: "Invalid plan.", details: nil))
        return
      }
      let merged = syncPlan(encoded)
      persistPlan(merged)
      result(merged == encoded ? nil : merged)
    case "acknowledgeWidget":
      if !planSyncPending, let applied = call.arguments as? String {
        try? WidgetPlanStore.acknowledge(applied)
      }
      result(nil)
    case "protectionStats":
      result(ProtectionHistory.snapshot())
    case "status":
      if Date().timeIntervalSince(lastNoticeRefresh) >= 3600 {
        let plan = currentPlan()
        updateStepReminders(from: plan, to: plan)
      }
      notices.getNotificationSettings { settings in
        Task { @MainActor in
          let allowed = self.canPresentReminders(settings)
          if self.lastNotificationAccess == false && allowed {
            let plan = self.currentPlan()
            self.updateStepReminders(from: plan, to: plan)
          }
          self.lastNotificationAccess = allowed
          var device: [String: Any] = [
            "reminderSyncPending": self.reminderSyncPending,
            "notifications": allowed
          ]
          if #available(iOS 15.0, *) {
            device["notificationsInSummary"] = settings.scheduledDeliverySetting == .enabled
          }
          if #available(iOS 26.0, *) {
            device["systemAlarmsAvailable"] = true
            device["systemAlarmsAuthorized"] = self.refreshAlarmAuthorization()
          }
          if #available(iOS 16.0, *) {
            device["quietAvailable"] = true
            do {
              var values = try await ScreenTimeController.shared.restore().platformValues
              if self.planSyncPending {
                values["error"] = "The protection screen needs to sync with your saved steps."
              } else {
                QuietFocusShortcut.sync()
              }
              device["screenTime"] = values
            } catch {
              device["screenTime"] = ["available": true, "error": error.localizedDescription]
            }
            device["protectionSyncPending"] = self.planSyncPending
          }
          result(device)
        }
      }
    case "apps":
      result([])
    case "screenTime":
      openScreenTime(result, showUsage: call.arguments as? Bool == true,
                     showAdvanced: call.arguments as? String == "advanced")
    case "recentScreenTimeUsage":
      openRecentScreenTimeUsage(result)
    case "enableScreenTime":
      if #available(iOS 16.0, *) {
        guard !planSyncPending else {
          result(FlutterError(code: "sync", message: "Retry protection sync before starting this lock.", details: nil))
          return
        }
        do {
          _ = try ScreenTimeController.shared.enableProtection()
          result(nil)
        } catch {
          result(FlutterError(code: "screenTime", message: error.localizedDescription, details: nil))
        }
      } else {
        result(FlutterError(code: "screenTime", message: "App limits require iOS 16 or later.", details: nil))
      }
    case "toggleScreenTimeProtection":
      guard #available(iOS 16.0, *) else {
        result(FlutterError(code: "screenTime", message: "App limits require iOS 16 or later.", details: nil))
        return
      }
      do {
        if planSyncPending {
          let current = try ScreenTimeController.shared.snapshot()
          if !current.running || current.state.pauseAt != nil {
            result(FlutterError(code: "sync", message: "Retry protection sync before starting protection.", details: nil))
            return
          }
        }
        _ = try ScreenTimeController.shared.toggleProtection()
        QuietFocusShortcut.sync()
        result(nil)
      } catch {
        result(FlutterError(code: "screenTime", message: error.localizedDescription, details: nil))
      }
    case "widgetFocusBlock":
      guard #available(iOS 16.0, *), let id = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      Task { @MainActor in
        do {
          let controller = ScreenTimeController.shared
          let current = try await controller.restore()
          guard current.authorized, !current.state.rules.isEmpty, !self.planSyncPending else {
            result("manage")
            return
          }
          let outcome: String
          if id.isEmpty, current.state.quickFocus == nil, current.state.pauseAt == nil {
            _ = try controller.startQuickFocus(minutes: 25, apps: Set(current.state.rules.map(\.id)))
            outcome = "started"
          } else if id == current.state.quickFocus?.id.uuidString, current.state.settings.pauseDelay == 0 {
            _ = try controller.endQuickFocus()
            outcome = "ended"
          } else {
            outcome = current.state.pauseAt != nil || !id.isEmpty ? "manage" : "unchanged"
          }
          QuietFocusShortcut.sync()
          result(outcome)
        } catch {
          result(FlutterError(code: "screenTime", message: error.localizedDescription, details: nil))
        }
      }
    case "permission":
      switch call.arguments as? String {
      case "systemAlarms": requestAlarmPermission(result)
      case "notificationSettings":
        if #available(iOS 16.0, *) {
          openSettings(UIApplication.openNotificationSettingsURLString, result: result)
        } else {
          openSettings(UIApplication.openSettingsURLString, result: result)
        }
      case "appSettings": openSettings(UIApplication.openSettingsURLString, result: result)
      case "prepareStepReminder": prepareStepReminder(hard: false, result: result)
      case "prepareHardReminder": prepareStepReminder(hard: true, result: result)
      default: requestNotifications(result)
      }
    case "takeAction":
      var action = WidgetPlanStore.takeAction()
      if action == nil, !planSyncPending, #available(iOS 16.0, *) {
        action = ScreenTimeStorage.takePendingShieldAction()
      }
      result(action)
    case "wallpaper":
      shareWallpaper(result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func openScreenTime(_ result: @escaping FlutterResult, showUsage: Bool, showAdvanced: Bool) {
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
    }, showsUsageOnOpen: showUsage, showsAdvancedOnOpen: showAdvanced) { [weak top] practicedLimit in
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

  private func openRecentScreenTimeUsage(_ result: @escaping FlutterResult) {
    guard #available(iOS 16.0, *), let top = activeController() else {
      result(FlutterError(code: "screenTime", message: "Open FOCOUS to view recent usage.", details: nil))
      return
    }
    do {
      let snapshot = try ScreenTimeController.shared.snapshot()
      guard snapshot.authorized, !snapshot.state.rules.isEmpty else {
        result(FlutterError(code: "screenTime", message: "Choose apps in Screen Time to see recent usage.", details: nil))
        return
      }
      let report = ProtectedUsageView(applications: Set(snapshot.state.rules.map(\.application)),
                                      initialDays: 7) { [weak top] in
        guard let top else { result(nil); return }
        top.dismiss(animated: true) { result(nil) }
      }
      let host = UIHostingController(rootView: report)
      host.modalPresentationStyle = .fullScreen
      top.present(host, animated: true)
    } catch {
      result(FlutterError(code: "screenTime", message: error.localizedDescription, details: nil))
    }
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

  private func canPresentReminders(_ settings: UNNotificationSettings) -> Bool {
    let status = settings.authorizationStatus
    return (status == .authorized || status == .provisional) &&
      [settings.alertSetting, settings.lockScreenSetting, settings.notificationCenterSetting]
        .contains(.enabled)
  }

  private func openSettings(_ address: String, result: @escaping FlutterResult) {
    guard let url = URL(string: address) else {
      result(FlutterError(code: "settings", message: "Could not open iPhone Settings.", details: nil))
      return
    }
    UIApplication.shared.open(url, options: [:]) { opened in
      if opened { result(nil) }
      else { result(FlutterError(code: "settings", message: "Could not open iPhone Settings.", details: nil)) }
    }
  }

  private func prepareStepReminder(hard: Bool, result: @escaping FlutterResult) {
    Task { @MainActor in
      let settings = await self.notices.notificationSettings()
      if settings.authorizationStatus == .notDetermined || settings.authorizationStatus == .provisional {
        do {
          _ = try await self.notices.requestAuthorization(options: [.alert, .sound])
        } catch {
          Logger(subsystem: "com.focous.focous", category: "Reminders")
            .error("Could not request notification access: \(error.localizedDescription, privacy: .private)")
        }
      }
      if hard, #available(iOS 26.0, *), AlarmManager.shared.authorizationState == .notDetermined {
        do {
          _ = try await AlarmManager.shared.requestAuthorization()
        } catch {
          Logger(subsystem: "com.focous.focous", category: "Reminders")
            .error("Could not request alarm access: \(error.localizedDescription, privacy: .private)")
        }
      }
      // Saving the step will reconcile reminders even if access was declined.
      result(nil)
    }
  }

  private func requestNotifications(_ result: @escaping FlutterResult) {
    notices.getNotificationSettings { [weak self] settings in
      DispatchQueue.main.async {
        guard let self = self else {
          result(nil)
          return
        }
        if settings.authorizationStatus == .denied ||
           (settings.authorizationStatus == .authorized && !self.canPresentReminders(settings)) {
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
                self.updateStepReminders(from: [:], to: plan)
              }
              result(nil)
            }
          }
        }
      }
    }
  }

  private func requestAlarmPermission(_ result: @escaping FlutterResult) {
    guard #available(iOS 26.0, *) else { result(nil); return }
    Task { @MainActor in
      let manager = AlarmManager.shared
      if manager.authorizationState == .denied {
        if let url = URL(string: UIApplication.openSettingsURLString) {
          _ = await UIApplication.shared.open(url)
        }
        result(nil)
        return
      }
      do {
        _ = try await manager.requestAuthorization()
        _ = refreshAlarmAuthorization()
        result(nil)
      } catch {
        result(FlutterError(code: "alarms", message: error.localizedDescription, details: nil))
      }
    }
  }

  @available(iOS 26.0, *)
  @MainActor
  private func refreshAlarmAuthorization() -> Bool {
    let authorized = AlarmManager.shared.authorizationState == .authorized
    if lastAlarmAuthorization != authorized {
      lastAlarmAuthorization = authorized
      let plan = currentPlan()
      updateStepReminders(from: plan, to: plan)
    }
    return authorized
  }

  private func checkIns(_ plan: [String: Any]) -> [UNNotificationRequest] {
    let id = "focous.checkin"
    let secondID = "focous.checkin.second"
    guard plan["checkIn"] as? Bool == true else { return [] }
    let day = min(7, max(1, plan["checkInDay"] as? Int ?? 7))
    let hour = min(23, max(0, plan["checkInHour"] as? Int ?? 19))
    let minute = min(59, max(0, plan["checkInMinute"] as? Int ?? 0))
    let content = UNMutableNotificationContent()
    content.title = "Weekly check-in"
    content.body = "Review what got done. Finish a step, make it smaller, or move it."
    content.sound = ReminderTone.reminder.notificationSound
    let trigger = UNCalendarNotificationTrigger(
      dateMatching: DateComponents(hour: hour, minute: minute, weekday: day % 7 + 1),
      repeats: true
    )
    var requests = [UNNotificationRequest(identifier: id, content: content, trigger: trigger)]
    if let second = plan["secondCheckIn"] as? [String: Int] {
      let secondDate = DateComponents(hour: second["hour"] ?? 19, minute: second["minute"] ?? 0,
                                     weekday: (second["day"] ?? 3) % 7 + 1)
      if secondDate != trigger.dateComponents {
        requests.append(UNNotificationRequest(identifier: secondID, content: content,
          trigger: UNCalendarNotificationTrigger(dateMatching: secondDate, repeats: true)))
      }
    }
    return requests
  }

  private struct ScheduledStep: Equatable {
    let id: String
    let title: String
    let time: Date
    let hard: Bool
  }
  private static let stepNoticeCapacity = 56
  static let stepReminderPhases = [-15, 0, 15]

  private struct TimerReminder: Equatable {
    let title: String
    let end: Date

    init?(_ plan: [String: Any]) {
      guard let session = plan["session"] as? [String: Any],
            let id = session["stepId"] as? String,
            let endMillis = session["endMillis"] as? NSNumber,
            let steps = plan["steps"] as? [[String: Any]],
            let step = steps.first(where: { $0["id"] as? String == id && $0["done"] as? Bool != true })
      else { return nil }
      title = step["title"] as? String ?? "Your step"
      end = Date(timeIntervalSince1970: endMillis.doubleValue / 1000)
    }
  }

  private func timerNotice(_ plan: [String: Any]) -> UNNotificationRequest? {
    let id = "focous.timer-ended"
    guard let next = TimerReminder(plan), next.end > Date() else { return nil }
    let content = UNMutableNotificationContent()
    content.title = "Focus timer finished"
    content.body = "Check in on \(next.title). Mark it done or keep going."
    content.sound = ReminderTone.reminder.notificationSound
    content.userInfo = ["action": "today", "successCue": true, "end": next.end.timeIntervalSince1970]
    let trigger = UNTimeIntervalNotificationTrigger(
      timeInterval: max(1, next.end.timeIntervalSinceNow), repeats: false
    )
    return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
  }

  private func scheduledSteps(_ plan: [String: Any]) -> [String: ScheduledStep] {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    var result: [String: ScheduledStep] = [:]
    let active = (plan["steps"] as? [[String: Any]] ?? []) + (plan["otherGoalSteps"] as? [[String: Any]] ?? [])
    for step in active {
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
    appendRepeats(plan, to: &result, formatter: formatter)
    return result
  }

  // A background refresh can outlive the saved calendar window. Project only
  // alert dates beyond that window using the same stable IDs as Flutter.
  private func appendRepeats(_ plan: [String: Any], to result: inout [String: ScheduledStep],
                             formatter: DateFormatter) {
    guard let rules = plan["series"] as? [[String: Any]],
          rules.contains(where: { $0["alertWeekdays"] != nil }) else { return }
    let calendar = Calendar(identifier: .gregorian)
    let now = Date()
    let today = calendar.startOfDay(for: now)
    let pending = result.values.map(\.time).filter { $0 > now }.sorted()
    let filledThrough = pending.count >= Self.stepNoticeCapacity
      ? RecoveryPlan.dayKey(pending[Self.stepNoticeCapacity - 1]) : nil
    guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return }
    for series in rules {
      guard let days = series["alertWeekdays"] as? [Int], days.contains(where: { (1...7).contains($0) }),
            let through = series["through"] as? String, filledThrough.map({ through < $0 }) ?? true,
            let last = formatter.date(from: through + " 12:00"),
            let first = calendar.date(byAdding: .day, value: 1, to: last),
            let step = series["template"] as? [String: Any], let prefix = step["id"] as? String,
            let minute = step["startMinute"] as? Int, (0...1439).contains(minute) else { continue }
      let until = series["until"] as? String
      let skipped = Set(series["skipped"] as? [String] ?? [])
      let clock = String(format: " %02d:%02d", minute / 60, minute % 60)
      var cursor = max(yesterday, first)
      var added = 0
      while added < Self.stepNoticeCapacity + 2 {
        let day = RecoveryPlan.dayKey(cursor)
        if let until, day > until { break }
        let weekday = (calendar.component(.weekday, from: cursor) + 5) % 7 + 1
        guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
        cursor = next
        guard days.contains(weekday), !skipped.contains(day), let date = formatter.date(from: day + clock) else { continue }
        let id = prefix + "-" + day
        result[id] = ScheduledStep(id: id, title: step["title"] as? String ?? "Your next step",
                                   time: date, hard: step["reminder"] as? String == "hard")
        added += 1
      }
    }
  }

  @discardableResult
  private func updateStepReminders(
    from previous: [String: Any], to current: [String: Any], retry: Bool = false
  ) -> Task<Bool, Never> {
    reminderRetry?.cancel()
    if !retry { retryCount = 0 }
    if TimerReminder(previous) != TimerReminder(current) {
      notices.removeDeliveredNotifications(withIdentifiers: ["focous.timer-ended"])
    }
    let old = scheduledSteps(previous)
    let new = scheduledSteps(current)
    let now = Date()
    lastNoticeRefresh = now
    let phases = Self.stepReminderPhases
    let changed = Set(old.keys).union(new.keys).filter { old[$0] != new[$0] }
    let changedIDs = changed.flatMap { id in
      (phases + [-10, 10]).map { "focous.step.\(id).\($0)" }
    }
    notices.removeDeliveredNotifications(withIdentifiers: changedIDs)
    let previousWork = stepNoticeWork
    previousWork?.cancel()
    beginReminderBackgroundTask()
    let work = Task { @MainActor [weak self] in
      // Let in-flight system writes finish before reconciling the next plan.
      _ = await previousWork?.value
      guard let self, !Task.isCancelled else { return false }
      var covered: [String: String] = [:]
      if #available(iOS 26.0, *) { covered = self.confirmedAlarmCoverage() }
      // Give new steps a fallback before requesting space in AlarmKit.
      var saved = await self.syncStepNotifications(new, plan: current, phases: phases, covered: covered)
      guard !Task.isCancelled else { return false }
      if #available(iOS 26.0, *), AlarmManager.shared.authorizationState == .authorized {
        let (installed, alarmsSaved) = await self.syncHardAlarms(new)
        guard !Task.isCancelled else { return false }
        if installed != covered {
          saved = await self.syncStepNotifications(new, plan: current, phases: phases, covered: installed)
        }
        saved = saved && alarmsSaved
      }
      guard !Task.isCancelled else { return false }
      self.endReminderBackgroundTask()
      self.finishReminderSync(success: saved)
      return saved
    }
    stepNoticeWork = work
    return work
  }

  private func beginReminderBackgroundTask() {
    guard reminderBackgroundTask == .invalid, UIApplication.shared.applicationState != .background else { return }
    reminderBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Schedule FOCOUS reminders") { [weak self] in
      Task { @MainActor in
        guard let self, self.reminderBackgroundTask != .invalid else { return }
        self.stepNoticeWork?.cancel()
        self.endReminderBackgroundTask()
        self.finishReminderSync(success: false)
      }
    }
  }

  private func endReminderBackgroundTask() {
    guard reminderBackgroundTask != .invalid else { return }
    UIApplication.shared.endBackgroundTask(reminderBackgroundTask)
    reminderBackgroundTask = .invalid
  }

  private func retryCurrentReminders() {
    let current = currentPlan()
    updateStepReminders(from: current, to: current, retry: true)
  }

  @objc private func rescheduleAfterTimeChange() {
    let current = currentPlan()
    updateStepReminders(from: current, to: current)
  }

  private func finishReminderSync(success: Bool) {
    let pending = !success
    if reminderSyncPending != pending {
      reminderSyncPending = pending
      UserDefaults.standard.set(reminderSyncPending, forKey: "focous.reminderSyncPending")
      channel?.invokeMethod("syncStatusChanged", arguments: nil)
    }
    guard !success else { retryCount = 0; return }
    scheduleStepReminderRefresh(needed: true, target: Date(timeIntervalSinceNow: 15 * 60))
    let delays: [UInt64] = [3, 30, 120]
    guard retryCount < delays.count else { return }
    let delay = delays[retryCount]
    retryCount += 1
    reminderRetry = Task { @MainActor [weak self] in
      do { try await Task.sleep(nanoseconds: delay * 1_000_000_000) } catch { return }
      guard let self, !Task.isCancelled, self.reminderSyncPending else { return }
      self.retryCurrentReminders()
    }
  }

  private func syncStepNotifications(
    _ steps: [String: ScheduledStep], plan: [String: Any], phases: [Int], covered: [String: String]
  ) async -> Bool {
    let now = Date()
    var upcoming: [(step: ScheduledStep, phase: Int, date: Date)] = []
    for step in steps.values {
      for phase in phases {
        let date = step.time.addingTimeInterval(Double(phase * 60))
        guard date > now else { continue }
        if phase == 15, step.hard, covered[step.id] == alarmFingerprint(step) { continue }
        upcoming.append((step: step, phase: phase, date: date))
      }
    }
    upcoming.sort { first, second in
      if first.date == second.date { return first.step.id < second.step.id }
      return first.date < second.date
    }
    // Keep slots free for the timer and weekly check-ins.
    let capacity = Self.stepNoticeCapacity
    let needsAlarm = lastAlarmAuthorization == true && upcoming.contains { $0.step.hard && $0.phase == 15 }
    var primaryPhase: [String: Int] = [:]
    for entry in upcoming where entry.phase == 0 || primaryPhase[entry.step.id] == nil {
      primaryPhase[entry.step.id] = entry.phase
    }
    // Reserve urgent fallbacks first, including alarms displaced by earlier steps.
    // Keep most slots for each step's on-time notification.
    let nearBoundary = now.addingTimeInterval(24 * 60 * 60)
    let urgent = upcoming.filter { $0.step.hard && $0.phase == 15 }
    let urgentIDs = Set(urgent.prefix(capacity / 8).map { $0.step.id })
    let rest = upcoming.filter { $0.phase != 15 || !urgentIDs.contains($0.step.id) }
    let primary = rest.filter { primaryPhase[$0.step.id] == $0.phase }
    let extra = rest.filter { primaryPhase[$0.step.id] != $0.phase }
    let near = extra.prefix(while: { $0.date <= nearBoundary }).prefix(capacity / 4)
    var queued = Array(urgent.prefix(urgentIDs.count))
    queued += near
    queued += primary.prefix(capacity - queued.count)
    queued += extra.dropFirst(near.count).prefix(capacity - queued.count)
    queued.sort { $0.date < $1.date }
    // For a busy calendar, ask for a refill as soon as slots will be free,
    // before the first omitted reminder. iOS controls actual delivery time.
    let queuedIDs = Set(queued.map { "focous.step.\($0.step.id).\($0.phase)" })
    let omitted = upcoming.first { !queuedIDs.contains("focous.step.\($0.step.id).\($0.phase)") }
    var target = now.addingTimeInterval(12 * 3600)
    if let omitted, let first = queued.first {
      target = min(target, max(first.date.addingTimeInterval(1), omitted.date.addingTimeInterval(-1800)))
    }
    scheduleStepReminderRefresh(needed: omitted != nil || needsAlarm, target: target)
    let desired = queued.map { entry -> UNNotificationRequest in
      let (step, phase, date) = entry
      let content = UNMutableNotificationContent()
      content.categoryIdentifier = "focous.step"
      switch phase {
      case -15: content.title = "Starts in 15 minutes"
      case 0: content.title = "Time to start"
      default: content.title = "A late start still counts"
      }
      content.body = phase == 15 ? "A late start still moves you forward. \(step.title)" : step.title
      let quoteAction = step.hard && phase == 15 ? "hardQuote" : "promptStep"
      let urgent = step.hard && phase == 15
      content.userInfo = ["stepId": step.id, "action": phase == 15 ? quoteAction : "viewStep",
                          "quoteAction": quoteAction, "urgentCue": urgent, "successCue": phase == 0]
      content.sound = (urgent ? ReminderTone.urgent : .reminder).notificationSound
      let calendar = Calendar(identifier: .gregorian)
      let parts = calendar.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second], from: date)
      let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
      return UNNotificationRequest(identifier: "focous.step.\(step.id).\(phase)", content: content, trigger: trigger)
    }
    let existing = await notices.pendingNotificationRequests()
    guard !Task.isCancelled else { return false }
    var requests = checkIns(plan)
    if let timer = timerNotice(plan) { requests.append(timer) }
    requests += desired
    let pending = Dictionary(uniqueKeysWithValues: existing.filter {
      $0.identifier.hasPrefix("focous.step.") ||
        ["focous.timer-ended", "focous.checkin", "focous.checkin.second"].contains($0.identifier)
    }.map { ($0.identifier, $0) })
    let nextIDs = Set(requests.map(\.identifier))
    notices.removePendingNotificationRequests(
      withIdentifiers: Array(Set(pending.keys).subtracting(nextIDs)))
    var savedAll = true
    for request in requests {
      guard !Task.isCancelled else { return false }
      let saved = pending[request.identifier]
      if saved?.content.title != request.content.title || saved?.content.body != request.content.body ||
         ((saved?.content.userInfo ?? [:]) as NSDictionary) != (request.content.userInfo as NSDictionary) ||
         (saved?.trigger as? UNCalendarNotificationTrigger)?.dateComponents !=
            (request.trigger as? UNCalendarNotificationTrigger)?.dateComponents {
        do {
          try await notices.add(request)
        } catch {
          savedAll = false
          Logger(subsystem: "com.focous.focous", category: "Reminders")
            .error("Could not install a reminder: \(error.localizedDescription, privacy: .private)")
        }
      }
    }
    return savedAll
  }

  private func scheduleStepReminderRefresh(needed: Bool, target: Date) {
    let scheduler = BGTaskScheduler.shared
    guard needed else {
      scheduler.cancel(taskRequestWithIdentifier: Self.stepRefreshID)
      requestedRefresh = nil
      return
    }
    let next = max(Date(timeIntervalSinceNow: 15 * 60), target)
    if let requestedRefresh, requestedRefresh <= next { return }
    let request = BGAppRefreshTaskRequest(identifier: Self.stepRefreshID)
    request.earliestBeginDate = next
    do {
      try scheduler.submit(request)
      requestedRefresh = next
    } catch {
      let logger = Logger(subsystem: "com.focous.focous", category: "Reminders")
      logger.debug("Could not request background reminder refresh: \(error.localizedDescription, privacy: .private)")
    }
  }

  private func refreshStepReminders(_ task: BGTask) {
    requestedRefresh = nil
    let plan = currentPlan()
    let work = updateStepReminders(from: plan, to: plan)
    var completed = false
    let finish: @MainActor (Bool) -> Void = { success in
      guard !completed else { return }
      completed = true
      task.expirationHandler = nil
      task.setTaskCompleted(success: success)
    }
    task.expirationHandler = {
      work.cancel()
      Task { @MainActor in finish(false) }
    }
    Task { @MainActor in
      let success = await work.value
      finish(success && !work.isCancelled)
    }
  }

  @objc private func alarmActionReady() {
    channel?.invokeMethod("actionReady", arguments: nil)
  }

  @objc private func refreshQuietFocus() {
    if #available(iOS 16.0, *) { QuietFocusShortcut.sync() }
  }

  private var alarmRecords: [String: [String: String]] {
    UserDefaults.standard.dictionary(forKey: alarmRecordsKey) as? [String: [String: String]] ?? [:]
  }

  @available(iOS 26.0, *)
  private func confirmedAlarmCoverage() -> [String: String] {
    let manager = AlarmManager.shared
    guard manager.authorizationState == .authorized, let alarms = try? manager.alarms else { return [:] }
    let existingIDs = Set(alarms.map { $0.id.uuidString })
    var coverage: [String: String] = [:]
    for (step, record) in alarmRecords {
      if let id = record["id"], existingIDs.contains(id) {
        coverage[step] = record["fingerprint"]
      }
    }
    return coverage
  }

  @available(iOS 26.0, *)
  @MainActor
  private func syncHardAlarms(_ steps: [String: ScheduledStep]) async -> ([String: String], Bool) {
    let manager = AlarmManager.shared
    guard manager.authorizationState == .authorized else { return ([:], true) }
    var healthy = true
    let defaults = UserDefaults.standard
    let key = alarmRecordsKey
    let now = Date()
    let desired = steps.filter { $0.value.hard }
    var stored = alarmRecords
    let ids: Set<UUID>
    do {
      ids = Set(try manager.alarms.map(\.id))
    } catch {
      guard stored.isEmpty else { return ([:], false) }
      healthy = desired.isEmpty
      ids = []
    }
    for (stepID, record) in stored {
      let step = desired[stepID]
      let unchanged = step.map { alarmFingerprint($0) == record["fingerprint"] } ?? false
      if let id = record["id"].flatMap(UUID.init(uuidString:)), ids.contains(id) {
        if unchanged { continue }
        do {
          try manager.cancel(id: id)
        } catch {
          // Keep the record so the next reconciliation can retry cancellation.
          healthy = false
          continue
        }
      }
      stored.removeValue(forKey: stepID)
    }
    defaults.set(stored, forKey: key)

    let upcoming = desired.values.filter { $0.time.addingTimeInterval(15 * 60) > now }.sorted {
      $0.time == $1.time ? $0.id < $1.id : $0.time < $1.time
    }
    for step in upcoming where stored[step.id] == nil {
      guard !Task.isCancelled else { break }
      guard step.time.addingTimeInterval(15 * 60) > Date() else { continue }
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
        secondaryIntent: StepAlarmIntent(stepID: step.id, alarmID: alarmID, start: true),
        sound: .named(ReminderTone.urgent.rawValue)
      )
      do {
        do {
          _ = try await manager.schedule(id: alarmID, configuration: configuration)
        } catch AlarmManager.AlarmError.maximumLimitReached {
          // Only displace a known, later FOCOUS alarm. Never cancel a ringing
          // alarm or evict a second slot if the replacement fails.
          guard !Task.isCancelled, step.time.addingTimeInterval(15 * 60) > Date(),
                let later = upcoming.last(where: {
                  $0.time > step.time && stored[$0.id]?["fingerprint"] == alarmFingerprint($0)
                }),
                let rawID = stored[later.id]?["id"], let id = UUID(uuidString: rawID) else { break }
          try manager.cancel(id: id)
          stored.removeValue(forKey: later.id)
          defaults.set(stored, forKey: key)
          _ = try await manager.schedule(id: alarmID, configuration: configuration)
        }
        // Persist even if another save cancelled our task during schedule().
        stored[step.id] = ["id": alarmID.uuidString, "fingerprint": alarmFingerprint(step)]
        defaults.set(stored, forKey: key)
        notices.removePendingNotificationRequests(withIdentifiers: ["focous.step.\(step.id).15"])
      } catch AlarmManager.AlarmError.maximumLimitReached {
        break
      } catch {
        let logger = Logger(subsystem: "com.focous.focous", category: "Reminders")
        healthy = false
        logger.error("Could not schedule a hard alarm: \(error.localizedDescription, privacy: .private)")
      }
    }
    return (stored.compactMapValues { $0["fingerprint"] }, healthy)
  }

  private func alarmFingerprint(_ step: ScheduledStep) -> String {
    "\(step.time.timeIntervalSince1970) \(ReminderTone.urgent.rawValue) \(step.title)"
  }

  private func currentPlan() -> [String: Any] {
    guard let text = UserDefaults.standard.string(forKey: planKey) else { return [:] }
    return decode(text) ?? [:]
  }

  private func persistPlan(_ encoded: String) {
    guard let plan = decode(encoded) else { return }
    let previous = currentPlan()
    UserDefaults.standard.set(encoded, forKey: planKey)
    updateStepReminders(from: previous, to: plan)
  }

  private func syncPlan(_ encoded: String) -> String {
    guard #available(iOS 16.0, *) else { return encoded }
    // The private plan remains durable even if the app group is temporarily
    // unavailable. Retry on load, resume, an explicit retry, or the next save.
    var merged = encoded
    do {
      merged = try WidgetPlanStore.save(encoded)
      if sharedPlan != merged || planSyncPending {
        guard ScreenTimeStorage.plan() != nil else { throw CocoaError(.fileReadCorruptFile) }
        _ = try ScreenTimeStorage.update()
        ScreenTimeStorage.updateWebsites()
        sharedPlan = merged
        planSyncPending = false
        WidgetCenter.shared.reloadTimelines(ofKind: RecoveryPlan.widgetKind)
        QuietFocusShortcut.sync()
      }
    } catch {
      planSyncPending = true
      sharedPlan = nil
      let logger = Logger(subsystem: "com.focous.focous", category: "Protection")
      logger.error("Could not share the next step with Screen Time: \(error.localizedDescription, privacy: .private)")
    }
    return merged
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
    let encoded = try? JSONSerialization.data(withJSONObject: plan)
    let local = encoded.flatMap { try? JSONDecoder().decode(RecoveryPlan.self, from: $0) }
    let decoded: RecoveryPlan?
    if #available(iOS 16.0, *) {
      decoded = ScreenTimeStorage.plan() ?? local
    } else {
      decoded = local
    }
    let quote = (decoded ?? RecoveryPlan()).wallpaperQuote(at: date, fallback: quotes)
    let palette: (UIColor, UIColor)
    switch plan["wallpaperTheme"] as? String {
    case "ember": palette = (rgb(40, 24, 20), rgb(255, 163, 110))
    case "ice": palette = (rgb(22, 31, 44), rgb(174, 215, 255))
    case "violet": palette = (rgb(35, 27, 51), rgb(221, 196, 255))
    case "slate": palette = (rgb(25, 31, 33), rgb(180, 230, 214))
    default: palette = (rgb(23, 26, 20), rgb(213, 246, 117))
    }
    let step: RecoveryPlan.Step?
    if #available(iOS 16.0, *), let state = try? ScreenTimeStorage.read() {
      step = state.nextStep(for: decoded, at: date)
    } else {
      step = decoded?.next(at: date)
    }
    let caption = step?.title ?? plan["goal"] as? String ?? ""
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
      if !caption.isEmpty {
        _ = draw(step == nil ? "YOUR TARGET" : "YOUR NEXT STEP", bottom + 87, 30, palette.1, .bold)
        _ = draw(caption, bottom + 147, 51, .white, .medium)
      }
    }
  }

  private func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> UIColor {
    UIColor(red: red / 255, green: green / 255, blue: blue / 255, alpha: 1)
  }
}

@available(iOS 16.0, *)
@MainActor
enum QuietFocusShortcut {
  private static let key = "focous.quiet-shortcut.deadline"
  private static var wake: Task<Void, Never>?

  // Build local calendar intervals, including overnight blocks started yesterday.
  // Merge touching sessions so a shorter block never turns off a longer one.
  private static func schedule(at now: Date) throws -> (until: Date?, next: Date?) {
    guard let plan = ScreenTimeStorage.plan(), plan.quietFocus == true else { return (nil, nil) }
    var windows: [(start: Date, end: Date)] = []
    if let milliseconds = plan.session?.endMillis {
      let end = Date(timeIntervalSince1970: Double(milliseconds) / 1000)
      if end > now { windows.append((now, end)) }
    }
    var state = try ScreenTimeStorage.read()
    state.advance(to: now)
    if state.enabled {
      let cutoff = state.pauseAt ?? .distantFuture
      if let quick = state.quickFocus { windows.append((quick.start, min(cutoff, quick.until))) }
      let calendar = Calendar.current
      let today = calendar.startOfDay(for: now)
      for offset in -1...7 {
        guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
        let weekday = calendar.component(.weekday, from: day)
        for block in state.settings.blocks where !block.apps.isEmpty && block.days.contains(weekday) {
          guard let endDay = calendar.date(byAdding: .day, value: block.end < block.start ? 1 : 0, to: day),
                let start = calendar.date(bySettingHour: block.start / 60, minute: block.start % 60, second: 0, of: day),
                let end = calendar.date(bySettingHour: block.end / 60, minute: block.end % 60, second: 0, of: endDay),
                start < cutoff, end > now else { continue }
          windows.append((start, min(end, cutoff)))
        }
      }
    }
    var through = now
    for window in windows.sorted(by: { $0.start < $1.start }) {
      if window.start > through {
        return through > now ? (through, through) : (nil, window.start)
      }
      through = max(through, window.end)
    }
    return through > now ? (through, through) : (nil, nil)
  }

  static func automationInput() throws -> String {
    let deadline = try schedule(at: Date()).until
    UserDefaults.standard.set(deadline, forKey: key)
    return deadline.map { ISO8601DateFormatter().string(from: $0) } ?? "end"
  }

  static func sync() {
    wake?.cancel()
    wake = nil
    guard UIApplication.shared.applicationState == .active else { return }
    let now = Date()
    guard let timing = try? schedule(at: now) else { return }
    let deadline = timing.until
    if let next = timing.next {
      wake = Task { @MainActor in
        do {
          try await Task.sleep(nanoseconds: UInt64(max(0, next.timeIntervalSinceNow) * 1_000_000_000))
        } catch { return }
        guard !Task.isCancelled else { return }
        sync()
      }
    }
    let defaults = UserDefaults.standard
    let previous = defaults.object(forKey: key) as? Date
    guard deadline != previous else { return }
    guard let deadline else {
      defaults.removeObject(forKey: key)
      if let previous, previous > now { run(input: "end") }
      return
    }
    defaults.set(deadline, forKey: key)
    run(input: ISO8601DateFormatter().string(from: deadline)) {
      if (defaults.object(forKey: key) as? Date) == deadline { defaults.removeObject(forKey: key) }
    }
  }

  private static func run(input: String, onFailure: (() -> Void)? = nil) {
    var address = URLComponents()
    address.scheme = "shortcuts"
    address.host = "run-shortcut"
    address.queryItems = [
      URLQueryItem(name: "name", value: "FOCOUS Quiet"),
      URLQueryItem(name: "input", value: "text"),
      URLQueryItem(name: "text", value: input),
    ]
    guard let url = address.url else { return }
    UIApplication.shared.open(url) { opened in if !opened { onFailure?() } }
  }
}

// A Time of Day personal automation can query the current schedule while the
// app is closed and pass the result directly into the user's FOCOUS Quiet shortcut.
@available(iOS 16.0, *)
struct GetQuietFocusEnd: AppIntent {
  static let title: LocalizedStringResource = "Get FOCOUS Quiet End"
  static let description = IntentDescription("Returns the end time of your active focus sessions or the word end. Pass this to FOCOUS Quiet.")
  static let openAppWhenRun = false

  @MainActor
  func perform() async throws -> some IntentResult & ReturnsValue<String> {
    let input = try QuietFocusShortcut.automationInput()
    return .result(value: input)
  }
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
    WidgetPlanStore.enqueue("\(start ? "startStep" : "hardQuote"):\(stepID)")
    return .result()
  }
}

@available(iOS 16.0, *)
struct FocousAppOpeningReminder: AppIntent {
  static let title: LocalizedStringResource = "Remind Me to Focus"
  static let description = IntentDescription("Show your next FOCOUS step when a Shortcuts automation detects an app opening.")

  @Parameter(title: "Personal reminder")
  var personalReminder: String?

  @MainActor
  func perform() async throws -> some IntentResult {
    let center = UNUserNotificationCenter.current()
    let permission = await center.notificationSettings().authorizationStatus
    guard permission == .authorized || permission == .provisional,
          let state = try? ScreenTimeStorage.read(), state.enabled, !state.rules.isEmpty
    else { return .result() }
    let now = Date()
    guard state.pauseAt.map({ $0 > now }) ?? true else { return .result() }
    guard let plan = ScreenTimeStorage.plan(), let step = plan.openingStep(at: now) else { return .result() }
    let resuming = step.started == true
    let defaults = UserDefaults.standard
    let key = "focous.open-reminder.last"
    let previous = defaults.object(forKey: key) as? Date
    guard resuming || now.timeIntervalSince(previous ?? .distantPast) >= 20 * 60 else { return .result() }

    let content = UNMutableNotificationContent()
    content.title = resuming ? "Try 5 more minutes" : "Take the next step"
    content.sound = ReminderTone.reminder.notificationSound
    let personal = personalReminder?.trimmingCharacters(in: .whitespacesAndNewlines)
    let custom = personal.flatMap { $0.isEmpty ? nil : String($0.prefix(100)) }
      ?? plan.motivationPrompt
    content.categoryIdentifier = "focous.recovery"
    let prompt = resuming ? step.title : "Give \(step.title) five minutes."
    content.body = [prompt, custom].compactMap { $0 }.joined(separator: "\n")
    content.userInfo = ["stepId": step.id, "action": "quickStep"]
    defaults.set(now, forKey: key)
    let request = UNNotificationRequest(identifier: "focous.app-opening", content: content, trigger: nil)
    do {
      try await center.add(request)
    } catch {
      if (defaults.object(forKey: key) as? Date) == now {
        defaults.set(previous, forKey: key)
      }
      throw error
    }
    return .result()
  }
}

@available(iOS 17.4, *)
struct ProtectedUsageApp: AppEntity {
  static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Protected app")
  static let defaultQuery = ProtectedUsageAppQuery()

  let id: UUID
  let name: String
  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

@available(iOS 17.4, *)
struct ProtectedUsageAppQuery: EntityQuery {
  func entities(for identifiers: [UUID]) async throws -> [ProtectedUsageApp] {
    try apps().filter { identifiers.contains($0.id) }
  }

  func suggestedEntities() async throws -> [ProtectedUsageApp] { try apps() }

  private func apps() throws -> [ProtectedUsageApp] {
    try ScreenTimeStorage.read().rules.compactMap { rule in
      rule.usageTimerName.map { ProtectedUsageApp(id: rule.id, name: $0) }
    }
  }
}

@available(iOS 17.4, *)
struct StartProtectedUsageTimer: LiveActivityIntent {
  static let title: LocalizedStringResource = "Start Protected App Timer"
  static let description = IntentDescription("Track a protected app visit when its opening automation runs.")

  @Parameter(title: "Protected app") var app: ProtectedUsageApp

  @MainActor
  func perform() async throws -> some IntentResult {
    _ = try await ProtectedUsageTimer.start(id: app.id, manual: false)
    return .result()
  }
}

@available(iOS 17.4, *)
@MainActor
enum ProtectedUsageTimer {
  static func start(id: UUID, manual: Bool) async throws -> String? {
    let controller = ScreenTimeController.shared
    guard try await controller.restore().running,
          let visit = try controller.startUsageVisit(for: id, manual: manual)
    else { return "Turn on protection and choose an app that isn't currently locked." }
    await ScreenTimeStorage.syncUsageActivity()
    let current = try ScreenTimeStorage.read()
    guard current.usageVisit?.id == visit.id,
          let rule = current.rules.first(where: { $0.id == id }) else { return "Timer ended." }
    guard ActivityAuthorizationInfo().areActivitiesEnabled else {
      return "Tracking started. Turn on Live Activities for FOCOUS to see it on your Lock Screen."
    }
    let name = rule.usageTimerName ?? "Protected app"
    let attributes = ProtectedUsageActivity(visitID: visit.id, name: name, startedAt: visit.start, expiresAt: visit.end)
    let content = ActivityContent(state: current.usageReading(for: rule, at: Date()), staleDate: visit.end)
    do {
      _ = try Activity.request(attributes: attributes, content: content, pushType: nil)
    } catch {
      let logger = Logger(subsystem: "com.focous.focous", category: "UsageTimer")
      logger.error("Could not show the usage Live Activity: \(error.localizedDescription, privacy: .private)")
      return "Tracking started, but iOS couldn't show the Lock Screen timer."
    }
    return nil
  }
}

@available(iOS 17.4, *)
struct StopProtectedUsageTimer: AppIntent {
  static let title: LocalizedStringResource = "Stop Protected App Timer"
  static let description = IntentDescription("Stop tracking this visit when its app-closing automation runs.")

  @Parameter(title: "Protected app") var app: ProtectedUsageApp

  @MainActor
  func perform() async throws -> some IntentResult {
    try ScreenTimeController.shared.stopUsageVisit(for: app.id)
    await ScreenTimeStorage.syncUsageActivity()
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
    let request = notification.request
    if request.identifier.hasPrefix("focous.") {
      let info = request.content.userInfo
      let feedback: UINotificationFeedbackGenerator.FeedbackType
      if info["urgentCue"] as? Bool == true {
        feedback = .error
      } else if info["successCue"] as? Bool == true {
        feedback = .success
      } else {
        feedback = .warning
      }
      DispatchQueue.main.async {
        guard UIApplication.shared.applicationState == .active else { return }
        UINotificationFeedbackGenerator().notificationOccurred(feedback)
      }
    }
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
    if request.identifier.hasPrefix("focous.checkin") &&
       response.actionIdentifier == UNNotificationDefaultActionIdentifier {
      DispatchQueue.main.async { self.onOpen?("week") }
    } else if let id = request.content.userInfo["stepId"] as? String {
      let action: String?
      switch response.actionIdentifier {
      case "startStep", "quickStep": action = response.actionIdentifier
      case "focusStep": action = request.content.userInfo["action"] as? String ?? "focusStep"
      case "later": action = request.content.userInfo["quoteAction"] as? String
      default: action = request.content.userInfo["action"] as? String
      }
      if let action = action {
        let command = request.identifier == "focous.shield-start" ? "reviewShieldStep" : action
        DispatchQueue.main.async { self.onOpen?("\(command):\(id)") }
      }
    } else if let action = request.content.userInfo["action"] as? String,
              ["focus", "today"].contains(action) {
      DispatchQueue.main.async { self.onOpen?(action) }
    }
    completionHandler()
  }
}

