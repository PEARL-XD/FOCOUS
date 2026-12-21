import Darwin
import DeviceActivity
import Foundation
import ManagedSettings
import FamilyControls
import ActivityKit
import WidgetKit
import os

enum ScreenTimeMode: String, Codable, Hashable {
  case hard, reminder
}

@available(iOS 16.0, *)
struct ScreenTimeRule: Codable, Equatable, Identifiable {
  var id = UUID()
  let application: ApplicationToken
  var minutes = 30
  var weekendMinutes: Int?
  var mode: ScreenTimeMode?
  var nudgeText: String?
  var nudgeMinutes: Int?
  var earlyNudge: Bool?
  var firmNudge: Bool?
  var openingPause: Bool?
  var usageTimerName: String?

  var personalPrompt: String? {
    let message = nudgeText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return message.isEmpty ? (firmNudge == true ? "Put it down. Start what you planned." : nil)
      : String(message.prefix(100))
  }

  func effectiveMode(_ defaultMode: ScreenTimeMode) -> ScreenTimeMode { mode ?? defaultMode }

  func checkpoints(for limit: Int, defaultMode: ScreenTimeMode) -> [Int] {
    var minutes = limit > 1 && earlyNudge != false ? [1] : []
    let interval = nudgeMinutes ?? 10
    if [5, 10, 15, 20, 30].contains(interval) {
      let end = effectiveMode(defaultMode) == .reminder ? max(limit, 8 * 60) : limit
      minutes += stride(from: interval, through: end, by: interval).filter { $0 != limit }
    }
    return minutes
  }
}

struct ScreenTimeBudget: Codable, Equatable, Identifiable {
  var id = UUID()
  var name: String
  var minutes = 30
  var weekendMinutes: Int?
  var apps: Set<UUID> = []
}

struct ScreenTimeBlock: Codable, Equatable, Identifiable {
  var id = UUID()
  var name: String
  var days: Set<Int> = [2, 3, 4, 5, 6]
  var start = 9 * 60
  var end = 10 * 60
  var apps: Set<UUID> = []

  var duration: Int { (end - start + 1440) % 1440 }

  static func monitorWindow(start: Int, end: Int) -> (start: Int, warning: Int?) {
    let minutes = (end - start + 1440) % 1440
    guard (1..<15).contains(minutes) else { return (start, nil) }
    return ((end - 16 + 1440) % 1440, minutes)
  }

  func isActive(_ now: Date, calendar: Calendar = .current) -> Bool {
    let parts = calendar.dateComponents([.weekday, .hour, .minute], from: now)
    guard let day = parts.weekday, let hour = parts.hour, let minute = parts.minute else {
      return false
    }
    let time = hour * 60 + minute
    if start <= end { return days.contains(day) && (start..<end).contains(time) }
    let yesterday = day == 1 ? 7 : day - 1
    return (days.contains(day) && time >= start) || (days.contains(yesterday) && time < end)
  }
}

struct ScreenTimeOptions: Codable, Equatable {
  var budgets: [ScreenTimeBudget] = []
  var blocks: [ScreenTimeBlock] = []
  var pauseDelay = 0
  var defaultMode: ScreenTimeMode?
}

struct ScreenTimeQuickFocus: Codable, Equatable {
  var id = UUID()
  let start: Date
  let until: Date
  var apps: Set<UUID>
}

struct EarnedBreak: Codable, Equatable {
  let id: UUID
  let ruleID: UUID
  let day: String
  let until: Date
}

@available(iOS 16.0, *)
struct ProtectedUsageVisit: Codable, Equatable {
  var id = UUID()
  let ruleID: UUID
  let start: Date
  let end: Date
  let minutesBeforeVisit: Int?
  var manual: Bool?
  var minutes = 0

  var activity: DeviceActivityName { DeviceActivityName("focous.visit.\(id)") }
}

@available(iOS 16.0, *)
struct ScreenTimeOpeningPass: Codable, Equatable {
  var id = UUID()
  let ruleID: UUID
  let until: Date

  var activity: DeviceActivityName { DeviceActivityName("focous.opening.\(id)") }
}

enum ScreenTimeShield {
  case task(RecoveryPlan.Step)
  case focusBlock(String)
  case dailyLimit
  case sharedBudget(String)
  case openingPause(RecoveryPlan.Step)

  func recoveryStep(in plan: RecoveryPlan?, at now: Date) -> RecoveryPlan.Step? {
    switch self {
    case .task(let step), .openingPause(let step): return step.isDue(at: now) ? step : nil
    default: return plan?.openingStep(at: now)
    }
  }

  var status: String {
    switch self {
    case .task: return "Task lock"
    case .focusBlock(let name): return "\(name) is active"
    case .dailyLimit: return "Daily limit reached"
    case .sharedBudget(let name): return "\(name) budget reached"
    case .openingPause: return "Opening pause"
    }
  }
}

private struct UsageProgress: Codable, Equatable {
  let minutes: Int
  let notifiedAt: Date
}

@available(iOS 16.0, *)
struct ScreenTimeState: Codable, Equatable {
  var rules: [ScreenTimeRule] = []
  var enabled = false
  var revision = UUID()
  var reached: Set<UUID> = []
  // Optional so upgrades can read the original screen-time.json without a migration write.
  private var options: ScreenTimeOptions?
  var pauseAt: Date?
  var quickFocus: ScreenTimeQuickFocus?
  var taskLockApps: Set<UUID>?
  var earnedBreak: EarnedBreak?
  var openingPass: ScreenTimeOpeningPass?
  var usageVisit: ProtectedUsageVisit?
  private var progress: [UUID: UsageProgress]?
  private var visitUsage: [UUID: Int]?
  private var day = ""

  var settings: ScreenTimeOptions {
    get { options ?? ScreenTimeOptions() }
    set { options = newValue }
  }
  var defaultMode: ScreenTimeMode { settings.defaultMode ?? .hard }

  mutating func finishEarnedBreak(for activity: DeviceActivityName) {
    guard let reward = earnedBreak, activity.rawValue == "focous.earned.\(reward.id)" else { return }
    // Keep today's redemption even after the end callback has restored the shield.
    earnedBreak = EarnedBreak(id: reward.id, ruleID: reward.ruleID, day: reward.day,
                              until: Date(timeIntervalSince1970: 0))
  }

  mutating func advance(to now: Date) {
    if let pauseAt, pauseAt <= now {
      enabled = false
      self.pauseAt = nil
      quickFocus = nil
    }
    if quickFocus.map({ $0.until <= now }) == true { quickFocus = nil }
    if !enabled || openingPass.map({ $0.until <= now }) == true { openingPass = nil }
    if let visit = usageVisit,
       !enabled || visit.end <= now || !rules.contains(where: { $0.id == visit.ruleID && (visit.manual == true || $0.usageTimerName != nil) }) {
      usageVisit = nil
    }
    let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now)
    let today = "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    guard day != today else { return }
    day = today
    reached.removeAll()
    progress = nil
    visitUsage = nil
    usageVisit = nil
    if earnedBreak?.day != RecoveryPlan.dayKey(now) { earnedBreak = nil }
    openingPass = nil
  }

  func eventName(for id: UUID) -> DeviceActivityEvent.Name {
    DeviceActivityEvent.Name("\(revision.uuidString).\(id.uuidString)")
  }

  func limitEvent(for id: UUID, minutes: Int) -> DeviceActivityEvent.Name {
    DeviceActivityEvent.Name("\(eventName(for: id).rawValue).limit.\(minutes)")
  }

  func progressEvent(for id: UUID, minutes: Int) -> DeviceActivityEvent.Name {
    DeviceActivityEvent.Name("\(eventName(for: id).rawValue).\(minutes)")
  }

  func blockName(for id: UUID, at now: Date) -> String? {
    if let quickFocus, quickFocus.until > now, quickFocus.apps.contains(id) { return "Focus block" }
    return settings.blocks.first { $0.apps.contains(id) && $0.isActive(now) }?.name
  }

  func limitReached(for id: UUID) -> Bool {
    limitShield(for: id) != nil
  }

  func limitShield(for id: UUID) -> ScreenTimeShield? {
    if reached.contains(id) { return .dailyLimit }
    let budget = settings.budgets.first { $0.apps.contains(id) && reached.contains($0.id) }
    return budget.map { .sharedBudget($0.name) }
  }

  func knownUsage(for rule: ScreenTimeRule, at now: Date) -> Int? {
    let weekday = Calendar.current.component(.weekday, from: now)
    let cap = weekday == 1 || weekday == 7 ? rule.weekendMinutes ?? rule.minutes : rule.minutes
    let limitReading = reached.contains(rule.id) ? cap : nil
    return [limitReading, progress?[rule.id]?.minutes, visitUsage?[rule.id]].compactMap { $0 }.max()
  }

  @available(iOS 16.2, *)
  func usageReading(for rule: ScreenTimeRule, at now: Date) -> ProtectedUsageActivity.ContentState {
    let weekday = Calendar.current.component(.weekday, from: now)
    let weekend = weekday == 1 || weekday == 7
    let cap = weekend ? rule.weekendMinutes ?? rule.minutes : rule.minutes
    let used = knownUsage(for: rule, at: now)
    var left = max(0, cap - (used ?? 0))
    for budget in settings.budgets where budget.apps.contains(rule.id) {
      if reached.contains(budget.id) { left = 0; break }
      let sharedCap = weekend ? budget.weekendMinutes ?? budget.minutes : budget.minutes
      let sharedUsed = rules.filter { budget.apps.contains($0.id) }
        .compactMap { knownUsage(for: $0, at: now) }.reduce(0, +)
      left = min(left, max(0, sharedCap - sharedUsed))
    }
    return ProtectedUsageActivity.ContentState(minimumUsed: used, maximumLeft: left,
      trackedMinutes: usageVisit?.ruleID == rule.id ? usageVisit?.minutes : nil)
  }

  @available(iOS 17.4, *)
  mutating func recordVisit(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName,
                            at now: Date = Date()) -> ScreenTimeNudge? {
    guard enabled, var visit = usageVisit, visit.activity == activity, visit.end > now,
          let minutes = Int(event.rawValue), minutes > visit.minutes,
          let rule = rules.first(where: { $0.id == visit.ruleID }) else { return nil }
    let previousMinutes = visit.minutes
    visit.minutes = minutes
    usageVisit = visit
    var recorded = visitUsage ?? [:]
    recorded[rule.id] = max(recorded[rule.id] ?? 0, (visit.minutesBeforeVisit ?? 0) + minutes)
    visitUsage = recorded
    let interval = rule.nudgeMinutes ?? 10
    // Delayed callbacks can arrive out of order. Announce only the latest
    // crossed interval, even if its exact threshold arrived late.
    guard interval > 0, minutes / interval > previousMinutes / interval,
          blockName(for: rule.id, at: now) == nil else { return nil }
    let reading = usageReading(for: rule, at: now)
    if rule.effectiveMode(defaultMode) == .hard && limitReached(for: rule.id) { return nil }
    let weekday = Calendar.current.component(.weekday, from: now)
    let cap = weekday == 1 || weekday == 7 ? rule.weekendMinutes ?? rule.minutes : rule.minutes
    // Let the daily limit notification take priority at the same milestone.
    if (visit.minutesBeforeVisit ?? 0) + minutes == cap { return nil }
    return ScreenTimeNudge(title: visit.manual == true ? "\(minutes) min tracked" : "\(minutes) min this visit", hard: false,
                           usage: reading.summary, prompt: rule.personalPrompt)
  }

  func taskStep(for id: UUID, plan: RecoveryPlan?) -> RecoveryPlan.Step? {
    guard taskLockApps?.contains(id) == true else { return nil }
    return plan?.lockedStep
  }

  func nextStep(for plan: RecoveryPlan?, at now: Date) -> RecoveryPlan.Step? {
    if enabled, pauseAt.map({ $0 > now }) ?? true, taskLockApps?.isEmpty == false,
       let locked = plan?.lockedStep {
      return locked
    }
    return plan?.next(at: now)
  }

  func canRedeem(for id: UUID, plan: RecoveryPlan?, at now: Date) -> Bool {
    enabled && (pauseAt.map { $0 > now } ?? true) && limitReached(for: id) &&
      rules.contains { $0.id == id && $0.effectiveMode(defaultMode) == .hard } &&
      blockName(for: id, at: now) == nil &&
      taskStep(for: id, plan: plan) == nil &&
      earnedBreak?.day != RecoveryPlan.dayKey(now) && plan?.canTakeLimitBreak(at: now) == true
  }

  func shieldedApps(at now: Date) -> Set<ApplicationToken> {
    guard enabled, pauseAt.map({ $0 > now }) ?? true else { return [] }
    let needsPlan = earnedBreak != nil || taskLockApps?.isEmpty == false || rules.contains { $0.openingPause == true }
    let plan = needsPlan ? ScreenTimeStorage.plan() : nil
    return Set(rules.filter { shield(for: $0, plan: plan, at: now) != nil }.map(\.application))
  }

  func shield(for rule: ScreenTimeRule, plan: RecoveryPlan?, at now: Date) -> ScreenTimeShield? {
    guard enabled, pauseAt.map({ $0 > now }) ?? true else { return nil }
    if let task = taskStep(for: rule.id, plan: plan) { return .task(task) }
    if let block = blockName(for: rule.id, at: now) { return .focusBlock(block) }
    if rule.effectiveMode(defaultMode) == .hard, let limit = limitShield(for: rule.id) {
      if let reward = earnedBreak, reward.ruleID == rule.id, reward.until > now,
         plan?.canTakeLimitBreak(at: now) == true { return nil }
      return limit
    }
    guard rule.openingPause == true, let step = plan?.openingStep(at: now) else { return nil }
    if let pass = openingPass, pass.ruleID == rule.id, pass.until > now { return nil }
    return .openingPause(step)
  }

  mutating func record(_ event: DeviceActivityEvent.Name, at now: Date = Date()) -> ScreenTimeNudge? {
    guard enabled else { return nil }
    let weekday = Calendar.current.component(.weekday, from: now)
    let weekend = weekday == 1 || weekday == 7
    let parts = event.rawValue.split(separator: ".")
    if parts.count == 3, parts[0] == Substring(revision.uuidString),
       let id = UUID(uuidString: String(parts[1])), let minutes = Int(parts[2]),
       let rule = rules.first(where: { $0.id == id }),
       (!limitReached(for: id) || rule.effectiveMode(defaultMode) == .reminder),
       blockName(for: id, at: now) == nil,
       minutes > (progress?[id]?.minutes ?? 0) {
      let cap = weekend ? rule.weekendMinutes ?? rule.minutes : rule.minutes
      guard rule.checkpoints(for: cap, defaultMode: defaultMode).contains(minutes) else { return nil }
      var recorded = progress ?? [:]
      let previousNotice = recorded[id]?.notifiedAt ?? .distantPast
      // Newly registered events can catch up on earlier activity in one burst.
      let notify = now.timeIntervalSince(previousNotice) >= 60
      recorded[id] = UsageProgress(minutes: minutes, notifiedAt: notify ? now : previousNotice)
      progress = recorded
      guard notify, minutes == 1 || usageVisit?.ruleID != id else { return nil }
      return ScreenTimeNudge(title: minutes == 1 ? "Check your focus" : "\(minutes) minutes used",
                             hard: false, usage: "\(minutes) min used · \(max(0, cap - minutes)) min left",
                             prompt: rule.personalPrompt)
    }
    for rule in rules {
      let cap = weekend ? rule.weekendMinutes ?? rule.minutes : rule.minutes
      // Also accept events from the former per-day schedules until Runner replaces them.
      guard limitEvent(for: rule.id, minutes: cap) == event || eventName(for: rule.id) == event else { continue }
      guard reached.insert(rule.id).inserted else { return nil }
      let hard = rule.effectiveMode(defaultMode) == .hard
      return ScreenTimeNudge(title: hard ? "App paused" : "Daily limit reached", hard: hard,
                             usage: "\(cap) min used · 0 min left", prompt: rule.personalPrompt, hitBudget: true)
    }
    for budget in settings.budgets {
      let cap = weekend ? budget.weekendMinutes ?? budget.minutes : budget.minutes
      guard limitEvent(for: budget.id, minutes: cap) == event || eventName(for: budget.id) == event else { continue }
      guard reached.insert(budget.id).inserted else { return nil }
      let hard = rules.contains { budget.apps.contains($0.id) && $0.effectiveMode(defaultMode) == .hard }
      return ScreenTimeNudge(title: "\(budget.name) budget reached", hard: hard,
                             usage: "\(cap) min shared · 0 min left", hitBudget: true)
    }
    return nil
  }
}

struct ScreenTimeNudge {
  let title: String
  let hard: Bool
  let usage: String
  var prompt: String? = nil
  var hitBudget = false
}

@available(iOS 16.0, *)
enum ScreenTimeStorage {
  private struct PendingShieldAction: Codable {
    let tappedAt: Date
    let command: String?
  }
  private static let pendingActionFile = "opening-action.json"

  static let dailyActivity = DeviceActivityName("focous.daily")
  static let openingDeadlineActivity = DeviceActivityName("focous.due-step")
  static func isDailyActivity(_ activity: DeviceActivityName) -> Bool {
    activity == dailyActivity || activity.rawValue.hasPrefix("focous.daily.")
  }
  static func owns(_ activity: DeviceActivityName) -> Bool {
    isDailyActivity(activity) || activity.rawValue.hasPrefix("focous.block.") || isPauseTimer(activity) || isUsageVisit(activity)
  }
  static func isUsageVisit(_ activity: DeviceActivityName) -> Bool {
    activity.rawValue.hasPrefix("focous.visit.")
  }
  private static let pauseActivityPrefix = "focous.pause."
  static func pauseActivity(endingAt deadline: Date) -> DeviceActivityName {
    let milliseconds = Int64(deadline.timeIntervalSince1970 * 1_000)
    return DeviceActivityName("\(pauseActivityPrefix)\(milliseconds)")
  }
  static func isPauseTimer(_ activity: DeviceActivityName) -> Bool {
    activity.rawValue.hasPrefix(pauseActivityPrefix)
  }
  static func isEarnedTimer(_ activity: DeviceActivityName) -> Bool {
    activity.rawValue.hasPrefix("focous.earned.")
  }
  static func isQuickFocusTimer(_ activity: DeviceActivityName) -> Bool {
    activity.rawValue.hasPrefix("focous.block.quick.")
  }
  static func isOpeningTimer(_ activity: DeviceActivityName) -> Bool {
    activity.rawValue.hasPrefix("focous.opening.")
  }
  private static let shieldStore = ManagedSettingsStore(named: .init("focous.hard-mode"))
  private static let webStore = ManagedSettingsStore(named: .init("focous.websites"))

  @MainActor
  static func updateWebsites() {
    guard AuthorizationCenter.shared.authorizationStatus == .approved else { return }
    let plan = plan()
    let domains = Set((plan?.blockedWebsites ?? []).prefix(50).map { WebDomain(domain: $0) })
    let filter: WebContentSettings.FilterPolicy? =
      plan?.websiteProtection == true && !domains.isEmpty ? .specific(domains) : nil
    if webStore.webContent.blockedByFilter != filter { webStore.webContent.blockedByFilter = filter }
  }

  static func read() throws -> ScreenTimeState {
    try withStore { _, state in state }
  }

  // Configuration only needs the last complete snapshot. It can run without
  // creating the transaction lock or requesting write access to the App Group.
  static func readForShield() throws -> ScreenTimeState {
    let file = try folder().appendingPathComponent("screen-time.json")
    return try JSONDecoder().decode(ScreenTimeState.self, from: Data(contentsOf: file))
  }

  static func openingDeadline(for state: ScreenTimeState, at now: Date) -> Date? {
    guard state.enabled, state.rules.contains(where: { $0.openingPause == true }),
          let due = plan()?.nextOpeningDeadline(after: now),
          state.pauseAt.map({ $0 > due }) ?? true else { return nil }
    return due
  }

  private static func refreshOpeningDeadline() {
    guard let state = try? readForShield() else { return }
    let center = DeviceActivityCenter()
    guard let due = openingDeadline(for: state, at: Date()) else {
      if center.activities.contains(openingDeadlineActivity) {
        center.stopMonitoring([openingDeadlineActivity])
      }
      return
    }
    let fields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
    let calendar = Calendar.current
    // Keep the interval open so iOS can deliver its start when the phone is next used.
    let schedule = DeviceActivitySchedule(
      intervalStart: calendar.dateComponents(fields, from: due),
      intervalEnd: calendar.dateComponents(fields, from: due.addingTimeInterval(86400)), repeats: false
    )
    guard center.schedule(for: openingDeadlineActivity) != schedule else { return }
    do {
      try center.startMonitoring(openingDeadlineActivity, during: schedule)
    } catch {
      let logger = Logger(subsystem: "com.focous.focous", category: "ScreenTime")
      logger.error("Could not schedule the next opening pause: \(error.localizedDescription, privacy: .private)")
    }
  }

  @available(iOS 16.2, *)
  static func syncUsageActivity() async {
    guard var state = try? read() else { return }
    let now = Date()
    state.advance(to: now)
    for activity in Activity<ProtectedUsageActivity>.activities {
      if let visit = state.usageVisit, visit.id == activity.attributes.visitID,
         let rule = state.rules.first(where: { $0.id == visit.ruleID }) {
        let reading = state.usageReading(for: rule, at: now)
        if activity.content.state != reading {
          await activity.update(ActivityContent(state: reading, staleDate: visit.end))
        }
      } else {
        await activity.end(nil, dismissalPolicy: .immediate)
      }
    }
  }

  static func recoveryStep(at date: Date) -> RecoveryPlan.Step? {
    let current = plan()
    return (try? read())?.nextStep(for: current, at: date) ?? current?.next(at: date)
  }

  static func recordPendingShieldAction(_ command: String?, tappedAt: Date) throws {
    try withStore { file, _ in
      let location = file.deletingLastPathComponent().appendingPathComponent(pendingActionFile)
      let existing = try? JSONDecoder().decode(PendingShieldAction.self, from: Data(contentsOf: location))
      guard existing.map({ $0.tappedAt > tappedAt }) != true else { return }
      try JSONEncoder().encode(PendingShieldAction(tappedAt: tappedAt, command: command))
        .write(to: location, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
  }

  static func takePendingShieldAction() -> String? {
    try? withStore { file, _ -> String? in
      let location = file.deletingLastPathComponent().appendingPathComponent(pendingActionFile)
      guard let data = try? Data(contentsOf: location),
            let pending = try? JSONDecoder().decode(PendingShieldAction.self, from: data)
      else { return nil }
      guard (0..<120).contains(Date().timeIntervalSince(pending.tappedAt)) else {
        try FileManager.default.removeItem(at: location)
        return nil
      }
      guard let command = pending.command else { return nil }
      // Keep the timestamp so a delayed callback from an older press cannot restore its action.
      try JSONEncoder().encode(PendingShieldAction(tappedAt: pending.tappedAt, command: nil))
        .write(to: location, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
      for prefix in ["quickStep:", "focusStep:"] where command.hasPrefix(prefix) {
        return "reviewShieldStep:" + String(command.dropFirst(prefix.count))
      }
      return command
    }
  }

  static func plan() -> RecoveryPlan? {
    guard let url = try? folder().appendingPathComponent(RecoveryPlan.storageFile),
          let data = try? Data(contentsOf: url) else { return nil }
    return try? JSONDecoder().decode(RecoveryPlan.self, from: data)
  }

  static func redeem(for token: ApplicationToken) throws -> Bool {
    let now = Date()
    var state = try read()
    state.advance(to: now)
    guard let id = state.rules.first(where: { $0.application == token })?.id,
          state.canRedeem(for: id, plan: plan(), at: now) else { return false }
    let reward = EarnedBreak(id: UUID(), ruleID: id, day: RecoveryPlan.dayKey(now),
                            until: now.addingTimeInterval(300))
    let name = DeviceActivityName("focous.earned.\(reward.id)")
    let center = DeviceActivityCenter()
    let calendar = Calendar.current
    let fields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
    // Screen Time requires a 15-minute interval, so register an interval already in progress.
    let schedule = DeviceActivitySchedule(
      intervalStart: calendar.dateComponents(fields, from: reward.until.addingTimeInterval(-960)),
      intervalEnd: calendar.dateComponents(fields, from: Date(
        timeIntervalSince1970: ceil(reward.until.timeIntervalSince1970))),
      repeats: false
    )
    try center.startMonitoring(name, during: schedule)
    var saved = false
    defer { if !saved { center.stopMonitoring([name]) } }
    let updated = try update { current in
      if current.canRedeem(for: id, plan: plan(), at: Date()) { current.earnedBreak = reward }
    }
    saved = updated.earnedBreak?.id == reward.id
    return saved
  }

  static func allowOpening(for token: ApplicationToken) throws -> Bool {
    let now = Date()
    var original = try read()
    original.advance(to: now)
    guard let rule = original.rules.first(where: { $0.application == token }),
          case .openingPause? = original.shield(for: rule, plan: plan(), at: now) else { return false }

    let until = now.addingTimeInterval(120)
    let pass = ScreenTimeOpeningPass(ruleID: rule.id, until: until)
    let center = DeviceActivityCenter()
    let calendar = Calendar.current
    let fields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
    // Screen Time requires an interval of at least fifteen minutes. End one already underway after two minutes.
    let schedule = DeviceActivitySchedule(
      intervalStart: calendar.dateComponents(fields, from: until.addingTimeInterval(-960)),
      intervalEnd: calendar.dateComponents(fields, from: Date(
        timeIntervalSince1970: ceil(until.timeIntervalSince1970))),
      repeats: false
    )
    try center.startMonitoring(pass.activity, during: schedule)
    var previous: DeviceActivityName?
    var saved = false
    defer { if !saved { center.stopMonitoring([pass.activity]) } }
    let updated = try update { state in
      let now = Date()
      guard now < until, let current = state.rules.first(where: { $0.id == rule.id }),
            case .openingPause? = state.shield(for: current, plan: plan(), at: now) else { return }
      previous = state.openingPass?.activity
      state.openingPass = pass
    }
    saved = updated.openingPass?.id == pass.id
    if saved, let previous { center.stopMonitoring([previous]) }
    return saved
  }

  // Runner and the monitor extension share one transaction lock. The DeviceActivity
  // registration itself stays outside this lock because it can kick off callbacks.
  static func update(_ mutate: (inout ScreenTimeState) throws -> Void = { _ in }) throws -> ScreenTimeState {
    var refreshWidget = false
    let updated = try withStore { file, previous in
      let now = Date()
      var state = previous
      state.advance(to: now)
      try mutate(&state)
      if state != previous {
        try JSONEncoder().encode(state)
          .write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        refreshWidget = state.enabled != previous.enabled || state.pauseAt != previous.pauseAt ||
          state.taskLockApps != previous.taskLockApps || state.quickFocus != previous.quickFocus ||
          state.rules.isEmpty != previous.rules.isEmpty
      }
      let tokens = state.shieldedApps(at: now)
      let shield: Set<ApplicationToken>? = tokens.isEmpty ? nil : tokens
      if shieldStore.shield.applications != shield {
        shieldStore.shield.applications = shield
      }
      return state
    }
    if refreshWidget { WidgetCenter.shared.reloadTimelines(ofKind: RecoveryPlan.widgetKind) }
    refreshOpeningDeadline()
    return updated
  }

  private static func withStore<T>(_ work: (URL, ScreenTimeState) throws -> T) throws -> T {
    let folder = try folder()
    let lockPath = folder.appendingPathComponent("screen-time.lock").path
    let handle = open(lockPath, O_CREAT | O_RDWR, mode_t(0o600))
    guard handle >= 0 else { throw StorageError.lockFailed }
    defer { close(handle) }
    guard flock(handle, LOCK_EX) == 0 else { throw StorageError.lockFailed }
    defer { flock(handle, LOCK_UN) }

    let file = folder.appendingPathComponent("screen-time.json")
    let previous: ScreenTimeState
    do {
      previous = try JSONDecoder().decode(ScreenTimeState.self, from: Data(contentsOf: file))
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      previous = ScreenTimeState()
    }
    return try work(file, previous)
  }

  private static func folder() throws -> URL {
    guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: RecoveryPlan.group) else {
      throw StorageError.missingContainer
    }
    return url
  }

  private enum StorageError: LocalizedError {
    case missingContainer, lockFailed

    var errorDescription: String? {
      switch self {
      case .missingContainer: return "Screen Time requires the FOCOUS App Group in this build."
      case .lockFailed: return "FOCOUS could not access the Screen Time settings. Try again."
      }
    }
  }
}
