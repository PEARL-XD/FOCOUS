import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings

@available(iOS 16.0, *)
@MainActor
final class ScreenTimeController {
  struct Snapshot {
    let state: ScreenTimeState
    let authorized: Bool
    let running: Bool

    var hasHardRules: Bool {
      state.rules.contains { $0.effectiveMode(state.defaultMode) == .hard || $0.openingPause == true } ||
        !state.settings.blocks.isEmpty || state.quickFocus != nil || state.taskLockApps?.isEmpty == false
    }

    var platformValues: [String: Any] {
      let now = Date()
      let plan = running ? ScreenTimeStorage.plan() : nil
      let shields = running ? state.rules.compactMap { state.shield(for: $0, plan: plan, at: now) } : []
      let openingPauses = shields.filter { reason in
        if case .openingPause = reason { return true }
        return false
      }.count
      return [
        "available": true,
        "authorized": authorized,
        "running": running,
        "hasHardRules": hasHardRules,
        "limitCount": state.rules.count,
        "taskAppCount": state.taskLockApps?.count ?? 0,
        "pauseAtMillis": state.pauseAt.map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0,
        "taskChangeDelay": running ? state.settings.pauseDelay : 0,
        "shieldedCount": shields.count,
        "openingPauseCount": openingPauses,
      ]
    }
  }

  static let shared = ScreenTimeController()
  private static let activityLimit = 20
  // Reserve the daily schedule, pause, quick focus, earned time, and one usage visit.
  // The remaining two slots cover opening-pass replacement or an upcoming step and one expiring pass.
  private static let scheduledBlockLimit = activityLimit - 1 - 6
  private let center = DeviceActivityCenter()
  private let authorization = AuthorizationCenter.shared
  private let authorizedKey = "focous.screen-time.authorized"
  private var accessRequest: Task<Void, Error>?
  private var triedRestoring = false
  private var reconciledRevision: UUID?
  private var pauseTask: Task<Void, Never>?
  private var pendingDeadline: Date?

  func authorize() async throws -> Snapshot {
    let previouslyDenied = authorization.authorizationStatus == .denied
    try await requestAccess()
    if previouslyDenied {
      // A confirmed revocation invalidates Apple's old tokens. Ask for a new selection.
      stopMonitoring()
      _ = try ScreenTimeStorage.update { $0 = ScreenTimeState() }
    }
    return try snapshot()
  }

  func restore() async throws -> Snapshot {
    let state = try ScreenTimeStorage.read()
    if authorization.authorizationStatus == .notDetermined,
       !triedRestoring || accessRequest != nil,
       (!state.rules.isEmpty || UserDefaults.standard.bool(forKey: authorizedKey)) {
      triedRestoring = true
      do {
        try await requestAccess()
      } catch {
        return Snapshot(state: state, authorized: false, running: false)
      }
    }
    return try snapshot()
  }

  private func requestAccess() async throws {
    if authorization.authorizationStatus == .approved { return }
    if let accessRequest {
      try await accessRequest.value
      return
    }
    let task = Task { try await authorization.requestAuthorization(for: .individual) }
    accessRequest = task
    defer { accessRequest = nil }
    try await task.value
    UserDefaults.standard.set(true, forKey: authorizedKey)
  }

  func snapshot() throws -> Snapshot {
    guard authorization.authorizationStatus == .approved else {
      // AuthorizationCenter starts as notDetermined after each cold launch.
      return Snapshot(state: try ScreenTimeStorage.read(), authorized: false, running: false)
    }
    let state = try ScreenTimeStorage.update()
    ScreenTimeStorage.updateWebsites()
    if state.enabled {
      let registrations = schedules(for: state)
      let activities = Set(center.activities.filter(ScreenTimeStorage.owns))
      let names = Set(registrations.map(\.name))
      if activities != names || reconciledRevision != state.revision {
        let eventsMatch = activities == names && registrations.allSatisfy {
          center.schedule(for: $0.name) == $0.schedule && center.events(for: $0.name) == $0.events
        }
        if !eventsMatch { try register(registrations) }
        reconciledRevision = state.revision
      }
    } else {
      stopMonitoring()
    }
    let now = Date()
    let bonusEnd = state.earnedBreak?.until
    // A pause can end before the earned time runs out. Its expiry monitor
    // must still be registered if protection is enabled again in that window.
    if bonusEnd.map({ $0 <= now }) ?? true {
      let ended = center.activities.filter(ScreenTimeStorage.isEarnedTimer)
      if !ended.isEmpty { center.stopMonitoring(ended) }
    }
    let deadlines = [state.pauseAt, bonusEnd, state.quickFocus?.until, state.openingPass?.until,
                     state.usageVisit?.end, ScreenTimeStorage.openingDeadline(for: state, at: now)]
      .compactMap { $0 }.filter { $0 > now }
    trackPause(deadlines.min())
    return Snapshot(state: state, authorized: true, running: state.enabled)
  }

  func setApplications(_ applications: Set<ApplicationToken>) throws -> Snapshot {
    try change { state in
      let existing = state.rules.filter { applications.contains($0.application) }
      let previous = Set(existing.map(\.application))
      state.rules = existing + applications.subtracting(previous).map { ScreenTimeRule(application: $0) }
    }
  }

  func setRule(_ rule: ScreenTimeRule) throws -> Snapshot {
    guard validMinutes(rule.minutes, rule.weekendMinutes) else { throw SetupError.invalidMinutes }
    return try change { state in
      if let index = state.rules.firstIndex(where: { $0.id == rule.id }) {
        state.rules[index] = rule
      }
    }
  }

  func setOpeningPause(_ enabled: Bool, for id: UUID) throws -> Snapshot {
    try change { state in
      if let index = state.rules.firstIndex(where: { $0.id == id }) {
        state.rules[index].openingPause = enabled
      }
    }
  }

  func remove(_ id: UUID) throws -> Snapshot {
    try change { $0.rules.removeAll { $0.id == id } }
  }

  func saveBudget(_ budget: ScreenTimeBudget) throws -> Snapshot {
    guard validMinutes(budget.minutes, budget.weekendMinutes), !budget.apps.isEmpty else {
      throw SetupError.invalidMinutes
    }
    return try change { state in
      if let index = state.settings.budgets.firstIndex(where: { $0.id == budget.id }) {
        state.settings.budgets[index] = budget
      } else {
        state.settings.budgets.append(budget)
      }
    }
  }

  func removeBudget(_ id: UUID) throws -> Snapshot {
    try change { $0.settings.budgets.removeAll { $0.id == id } }
  }

  func saveBlock(_ block: ScreenTimeBlock) throws -> Snapshot {
    guard !block.days.isEmpty, !block.apps.isEmpty, block.duration > 0 else {
      throw SetupError.invalidBlock
    }
    return try change { state in
      if let index = state.settings.blocks.firstIndex(where: { $0.id == block.id }) {
        state.settings.blocks[index] = block
      } else {
        state.settings.blocks.append(block)
      }
    }
  }

  func removeBlock(_ id: UUID) throws -> Snapshot {
    try change { $0.settings.blocks.removeAll { $0.id == id } }
  }

  func startQuickFocus(minutes: Int, apps: Set<UUID>) throws -> Snapshot {
    guard (15...90).contains(minutes), !apps.isEmpty else { throw SetupError.invalidBlock }
    let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
    return try change { state in
      state.quickFocus = ScreenTimeQuickFocus(start: now, until: now.addingTimeInterval(Double(minutes * 60)), apps: apps)
      state.enabled = true
      state.pauseAt = nil
    }
  }

  func endQuickFocus() throws -> Snapshot {
    try change { $0.quickFocus = nil }
  }

  func changeTaskLockApps(_ apps: Set<UUID>) throws -> Snapshot {
    try change { $0.taskLockApps = apps }
  }

  func enableProtection() throws -> Snapshot {
    try change { state in
      state.enabled = true
      state.pauseAt = nil
    }
  }

  func changePauseDelay(_ seconds: Int) throws -> Snapshot {
    try change { $0.settings.pauseDelay = seconds }
  }

  func changeDefaultMode(_ mode: ScreenTimeMode) throws -> Snapshot {
    try change { $0.settings.defaultMode = mode }
  }

  @available(iOS 17.4, *)
  func startUsageVisit(for ruleID: UUID, manual: Bool = false) throws -> ProtectedUsageVisit? {
    let now = Date()
    let calendar = Calendar.current
    let maximumEnd = now.addingTimeInterval(8 * 60 * 60)
    let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? maximumEnd
    let plan = ScreenTimeStorage.plan()
    var started: UUID?
    let snapshot = try change { state in
      guard state.enabled, let rule = state.rules.first(where: { $0.id == ruleID && (manual || $0.usageTimerName != nil) })
      else { return }
      switch state.shield(for: rule, plan: plan, at: now) {
      case nil, .openingPause?: break
      default: return
      }
      let visit = ProtectedUsageVisit(ruleID: ruleID, start: now, end: min(tomorrow, maximumEnd),
                                      minutesBeforeVisit: state.knownUsage(for: rule, at: now), manual: manual)
      state.usageVisit = visit
      started = visit.id
    }
    guard let visit = snapshot.state.usageVisit, visit.id == started else { return nil }
    return visit
  }

  func stopUsageVisit(for ruleID: UUID) throws {
    var finished: DeviceActivityName?
    _ = try ScreenTimeStorage.update { state in
      if let visit = state.usageVisit, visit.ruleID == ruleID {
        finished = visit.activity
        state.usageVisit = nil
      }
    }
    if let finished { center.stopMonitoring([finished]) }
  }

  func toggleProtection() throws -> Snapshot {
    try change { state in
      if !state.enabled {
        state.enabled = true
      } else if state.pauseAt != nil {
        state.pauseAt = nil
      } else if state.settings.pauseDelay > 0 {
        state.pauseAt = Date().addingTimeInterval(TimeInterval(state.settings.pauseDelay))
      } else {
        state.enabled = false
        state.quickFocus = nil
      }
    }
  }

  private func validMinutes(_ minutes: Int, _ weekend: Int?) -> Bool {
    (1...720).contains(minutes) && (weekend.map { (1...720).contains($0) } ?? true)
  }

  private func trackPause(_ deadline: Date?) {
    guard pendingDeadline != deadline else { return }
    pauseTask?.cancel()
    pendingDeadline = deadline
    guard let deadline else { return }
    pauseTask = Task { [weak self] in
      do {
        try await Task.sleep(nanoseconds: UInt64(max(0, deadline.timeIntervalSinceNow) * 1_000_000_000))
      } catch {
        return
      }
      self?.pendingDeadline = nil
      _ = try? self?.snapshot()
    }
  }

  private func change(_ mutate: (inout ScreenTimeState) -> Void) throws -> Snapshot {
    guard authorization.authorizationStatus == .approved else { throw SetupError.authorizationRequired }
    var previous = ScreenTimeState()
    let updated = try ScreenTimeStorage.update { state in
      previous = state
      mutate(&state)
      let apps = Set(state.rules.map(\.id))
      state.taskLockApps?.formIntersection(apps)
      var settings = state.settings
      for index in settings.budgets.indices { settings.budgets[index].apps.formIntersection(apps) }
      for index in settings.blocks.indices { settings.blocks[index].apps.formIntersection(apps) }
      settings.budgets.removeAll { $0.apps.isEmpty }
      settings.blocks.removeAll { $0.apps.isEmpty }
      if var quick = state.quickFocus {
        quick.apps.formIntersection(apps)
        state.quickFocus = quick.apps.isEmpty ? nil : quick
      }
      if state.settings != settings { state.settings = settings }
      state.enabled = state.enabled && !state.rules.isEmpty
      if !state.enabled { state.pauseAt = nil }
      if let visit = state.usageVisit,
         !state.enabled || !state.rules.contains(where: { $0.id == visit.ruleID && (visit.manual == true || $0.usageTimerName != nil) }) {
        state.usageVisit = nil
      }
      if let pass = state.openingPass,
         !state.enabled || !state.rules.contains(where: { $0.id == pass.ruleID && $0.openingPause == true }) {
        state.openingPass = nil
      }
      if state.settings.blocks != previous.settings.blocks {
        let count = blockHours(state.settings.blocks).count
        if count > Self.scheduledBlockLimit && count > blockHours(previous.settings.blocks).count {
          throw SetupError.tooManyActivities
        }
      }
      if monitoredRules(state) != monitoredRules(previous) ||
          state.settings.budgets != previous.settings.budgets ||
          state.settings.blocks != previous.settings.blocks || state.enabled != previous.enabled {
        state.revision = UUID()
        let unchanged = unchangedBudgets(from: previous, to: state)
        state.reached.formIntersection(unchanged)
      }
    }

    let endedOpeningPass = updated.openingPass == nil ? previous.openingPass : nil
    guard updated.revision != previous.revision || updated.quickFocus != previous.quickFocus ||
          updated.pauseAt != previous.pauseAt || updated.usageVisit?.id != previous.usageVisit?.id else {
      if let endedOpeningPass { center.stopMonitoring([endedOpeningPass.activity]) }
      return try snapshot()
    }
    do {
      if updated.enabled {
        try register(schedules(for: updated))
        reconciledRevision = updated.revision
      } else {
        stopMonitoring()
      }
    } catch {
      let rollback = try ScreenTimeStorage.update { state in
        guard state.revision == updated.revision, state.quickFocus == updated.quickFocus,
              state.pauseAt == updated.pauseAt, state.usageVisit?.id == updated.usageVisit?.id else { return }
        let reached = state.reached
        state = previous
        state.advance(to: Date())
        let unchanged = unchangedBudgets(from: updated, to: state)
        state.reached.formUnion(reached.intersection(unchanged))
      }
      if rollback.enabled {
        try register(schedules(for: rollback))
      } else {
        stopMonitoring()
      }
      throw error
    }
    if let endedOpeningPass { center.stopMonitoring([endedOpeningPass.activity]) }
    if updated.usageVisit != nil || previous.usageVisit != nil, #available(iOS 16.2, *) {
      Task { await ScreenTimeStorage.syncUsageActivity() }
    }
    return try snapshot()
  }

  private func monitoredRules(_ state: ScreenTimeState) -> [ScreenTimeRule] {
    state.rules.map { source in
      var rule = source
      rule.openingPause = nil
      rule.usageTimerName = nil
      rule.mode = source.effectiveMode(state.defaultMode)
      return rule
    }
  }

  private func unchangedBudgets(from previous: ScreenTimeState, to current: ScreenTimeState) -> Set<UUID> {
    let rules = current.rules.filter { rule in
      previous.rules.contains { $0.id == rule.id && $0.minutes == rule.minutes &&
        $0.weekendMinutes == rule.weekendMinutes && $0.application == rule.application }
    }
    let budgets = current.settings.budgets.filter { budget in
      previous.settings.budgets.contains { $0.id == budget.id && $0.apps == budget.apps &&
        $0.minutes == budget.minutes && $0.weekendMinutes == budget.weekendMinutes }
    }
    return Set(rules.map(\.id) + budgets.map(\.id))
  }

  private struct Registration {
    let name: DeviceActivityName
    let schedule: DeviceActivitySchedule
    var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]
  }

  private struct BlockHours: Hashable {
    let start: Int
    let end: Int
  }

  private func blockHours(_ blocks: [ScreenTimeBlock]) -> Set<BlockHours> {
    Set(blocks.map { BlockHours(start: $0.start, end: $0.end) })
  }

  private func schedules(for state: ScreenTimeState) -> [Registration] {
    let rules = state.rules
    let budgets = state.settings.budgets
    let tokens = Dictionary(uniqueKeysWithValues: rules.map { ($0.id, $0.application) })
    // Each midnight resets one daily schedule. The monitor applies only that day's thresholds.
    var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]
    for rule in rules {
      for minutes in Set([rule.minutes, rule.weekendMinutes ?? rule.minutes]) {
        events[state.limitEvent(for: rule.id, minutes: minutes)] = event([rule.application], minutes: minutes)
        for checkpoint in rule.checkpoints(for: minutes, defaultMode: state.defaultMode) {
          events[state.progressEvent(for: rule.id, minutes: checkpoint)] = event([rule.application], minutes: checkpoint)
        }
      }
    }
    for budget in budgets {
      let applications = Set(budget.apps.compactMap { tokens[$0] })
      guard !applications.isEmpty else { continue }
      for minutes in Set([budget.minutes, budget.weekendMinutes ?? budget.minutes]) {
        events[state.limitEvent(for: budget.id, minutes: minutes)] = event(applications, minutes: minutes)
      }
    }
    var registrations = [Registration(
      name: ScreenTimeStorage.dailyActivity,
      schedule: interval(start: 0, end: 1439, endSecond: 59),
      events: events
    )]
    // Callbacks re-evaluate the saved days and apps, so blocks can share a daily clock interval.
    for hours in blockHours(state.settings.blocks) {
      registrations.append(Registration(
        name: DeviceActivityName("focous.block.\(hours.start).\(hours.end)"),
        schedule: interval(start: hours.start, end: hours.end)
      ))
    }
    if let quick = state.quickFocus {
      registrations.append(Registration(
        name: DeviceActivityName("focous.block.quick.\(quick.id)"),
        schedule: oneShot(from: quick.start, to: quick.until)
      ))
    }
    if let deadline = state.pauseAt {
      // Screen Time needs at least 15 minutes. Start in the past so the interval can end after a short delay.
      let end = Date(timeIntervalSince1970: ceil(deadline.timeIntervalSince1970))
      registrations.append(Registration(
        name: ScreenTimeStorage.pauseActivity(endingAt: deadline),
        schedule: oneShot(from: end.addingTimeInterval(-16 * 60), to: end)
      ))
    }
    if #available(iOS 17.4, *), let visit = state.usageVisit,
       let rule = rules.first(where: { $0.id == visit.ruleID }) {
      // Only foreground usage since this registration advances these thresholds.
      let start = min(visit.start, visit.end.addingTimeInterval(-16 * 60))
      let visitMinutes = Int(visit.end.timeIntervalSince(visit.start) / 60)
      // Keep this registration stable across reminder edits. Replacing it resets foreground time.
      let samples = (0...visitMinutes).filter { $0 > 0 && ($0 <= 30 || $0.isMultiple(of: 5)) }
      let thresholds = Dictionary(uniqueKeysWithValues: samples.map { minutes in
        (DeviceActivityEvent.Name(String(minutes)), DeviceActivityEvent(
          applications: [rule.application], threshold: DateComponents(hour: minutes / 60, minute: minutes % 60),
          includesPastActivity: false
        ))
      })
      registrations.append(Registration(name: visit.activity, schedule: oneShot(from: start, to: visit.end),
                                        events: thresholds))
    }
    return registrations
  }

  private func event(_ tokens: Set<ApplicationToken>, minutes: Int) -> DeviceActivityEvent {
    let threshold = DateComponents(hour: minutes / 60, minute: minutes % 60)
    if #available(iOS 17.4, *) {
      return DeviceActivityEvent(applications: tokens, threshold: threshold, includesPastActivity: true)
    }
    return DeviceActivityEvent(applications: tokens, threshold: threshold)
  }

  private func interval(start: Int, end: Int, endSecond: Int = 0) -> DeviceActivitySchedule {
    // Keep a valid Screen Time interval. For a shorter block the end warning
    // lands at the requested start. Only isActive controls the actual shield.
    let window = ScreenTimeBlock.monitorWindow(start: start, end: end)
    return DeviceActivitySchedule(
      intervalStart: DateComponents(hour: window.start / 60, minute: window.start % 60, second: 0),
      intervalEnd: DateComponents(hour: end / 60, minute: end % 60, second: endSecond),
      repeats: true, warningTime: window.warning.map { DateComponents(minute: $0) }
    )
  }

  private func oneShot(from start: Date, to end: Date) -> DeviceActivitySchedule {
    let calendar = Calendar.current
    let fields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
    return DeviceActivitySchedule(
      intervalStart: calendar.dateComponents(fields, from: start),
      intervalEnd: calendar.dateComponents(fields, from: end),
      repeats: false
    )
  }

  private func register(_ registrations: [Registration]) throws {
    let names = Set(registrations.map(\.name))
    let activities = center.activities
    let temporary = activities.filter { !ScreenTimeStorage.owns($0) }
    guard names.count + temporary.count <= Self.activityLimit else { throw SetupError.tooManyActivities }
    let obsolete = activities.filter { ScreenTimeStorage.owns($0) && !names.contains($0) }
    if !obsolete.isEmpty { center.stopMonitoring(obsolete) }
    for entry in registrations where center.schedule(for: entry.name) != entry.schedule ||
        center.events(for: entry.name) != entry.events {
      do {
        try center.startMonitoring(entry.name, during: entry.schedule, events: entry.events)
      } catch DeviceActivityCenter.MonitoringError.excessiveActivities {
        throw SetupError.tooManyActivities
      }
    }
  }

  private func stopMonitoring() {
    let names = center.activities.filter(ScreenTimeStorage.owns)
    if !names.isEmpty { center.stopMonitoring(names) }
    reconciledRevision = nil
  }

  private enum SetupError: LocalizedError {
    case authorizationRequired, invalidMinutes, invalidBlock, tooManyActivities

    var errorDescription: String? {
      switch self {
      case .authorizationRequired: return "Allow Screen Time access to manage app limits."
      case .invalidMinutes: return "Choose apps and use a budget between 1 and 720 minutes."
      case .invalidBlock: return "Choose at least one day and app, and different start and end times."
      case .tooManyActivities:
        return "Screen Time has 20 monitoring slots. Match another focus block’s hours or remove a block to make room for temporary passes."
      }
    }
  }
}
