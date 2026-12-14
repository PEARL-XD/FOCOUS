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

    var platformValues: [String: Any] {
      [
        "available": true,
        "authorized": authorized,
        "running": running,
        "hasHardRules": state.rules.contains { $0.effectiveMode == .hard } ||
          !state.settings.blocks.isEmpty,
        "limitCount": state.rules.count,
        "shieldedCount": running ? state.shieldedApps(at: Date()).count : 0,
      ]
    }
  }

  static let shared = ScreenTimeController()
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
    if state.enabled {
      let registrations = schedules(for: state)
      let activities = Set(center.activities.filter(ScreenTimeStorage.owns))
      let names = Set(registrations.map(\.name))
      if activities != names || reconciledRevision != state.revision {
        let eventsMatch = activities == names && registrations.allSatisfy {
          Set(center.events(for: $0.name).keys) == Set($0.events.keys)
        }
        if !eventsMatch { try register(registrations) }
        reconciledRevision = state.revision
      }
    } else {
      stopMonitoring()
    }
    trackPause(state.pauseAt)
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
    guard !block.days.isEmpty, !block.apps.isEmpty, block.duration >= 15 else {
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

  func changePauseDelay(_ seconds: Int) throws -> Snapshot {
    try change { $0.settings.pauseDelay = seconds }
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
      var settings = state.settings
      for index in settings.budgets.indices { settings.budgets[index].apps.formIntersection(apps) }
      for index in settings.blocks.indices { settings.blocks[index].apps.formIntersection(apps) }
      settings.budgets.removeAll { $0.apps.isEmpty }
      settings.blocks.removeAll { $0.apps.isEmpty }
      if state.settings != settings { state.settings = settings }
      state.enabled = state.enabled && !state.rules.isEmpty
      if !state.enabled { state.pauseAt = nil }
      if state.rules != previous.rules || state.settings.budgets != previous.settings.budgets ||
          state.settings.blocks != previous.settings.blocks || state.enabled != previous.enabled {
        state.revision = UUID()
        let unchanged = unchangedBudgets(from: previous, to: state)
        state.reached.formIntersection(unchanged)
      }
    }

    guard updated.revision != previous.revision else { return try snapshot() }
    do {
      if updated.enabled {
        try register(schedules(for: updated))
        reconciledRevision = updated.revision
      } else {
        stopMonitoring()
      }
    } catch {
      let rollback = try ScreenTimeStorage.update { state in
        guard state.revision == updated.revision else { return }
        let reached = state.reached
        state = previous
        state.advance(to: Date())
        let unchanged = unchangedBudgets(from: updated, to: state)
        state.reached.formUnion(reached.intersection(unchanged))
      }
      if rollback.enabled { try register(schedules(for: rollback)) }
      throw error
    }
    return try snapshot()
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

  private func schedules(for state: ScreenTimeState) -> [Registration] {
    let rules = state.rules
    let budgets = state.settings.budgets
    let tokens = Dictionary(uniqueKeysWithValues: rules.map { ($0.id, $0.application) })
    let separateDays = rules.contains { $0.weekendMinutes != nil } ||
      budgets.contains { $0.weekendMinutes != nil }
    let days: [Int?] = separateDays ? (1...7).map { Optional($0) } : [nil]
    var registrations = days.map { day -> Registration in
      let weekend = day == 1 || day == 7
      var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]
      for rule in rules {
        let minutes = weekend ? rule.weekendMinutes ?? rule.minutes : rule.minutes
        events[state.eventName(for: rule.id)] = event([rule.application], minutes: minutes)
      }
      for budget in budgets {
        let minutes = weekend ? budget.weekendMinutes ?? budget.minutes : budget.minutes
        events[state.eventName(for: budget.id)] = event(Set(budget.apps.compactMap { tokens[$0] }), minutes: minutes)
      }
      return Registration(
        name: day.map { DeviceActivityName("focous.daily.\($0)") } ?? ScreenTimeStorage.dailyActivity,
        schedule: interval(start: 0, end: 1439, day: day, endSecond: 59),
        events: events
      )
    }
    for block in state.settings.blocks {
      let days: [Int?] = block.days.count == 7 ? [nil] : block.days.sorted().map { Optional($0) }
      for day in days {
        registrations.append(Registration(
          name: DeviceActivityName("focous.block.\(block.id).\(day ?? 0)"),
          schedule: interval(start: block.start, end: block.end, day: day)
        ))
      }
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

  private func interval(start: Int, end: Int, day: Int?, endSecond: Int = 0) -> DeviceActivitySchedule {
    let overnight = end <= start
    let endDay = overnight ? day.map { $0 % 7 + 1 } : day
    return DeviceActivitySchedule(
      intervalStart: DateComponents(hour: start / 60, minute: start % 60, second: 0, weekday: day),
      intervalEnd: DateComponents(hour: end / 60, minute: end % 60, second: endSecond, weekday: endDay),
      repeats: true
    )
  }

  private func register(_ registrations: [Registration]) throws {
    let names = Set(registrations.map(\.name))
    let obsolete = center.activities.filter { ScreenTimeStorage.owns($0) && !names.contains($0) }
    if !obsolete.isEmpty { center.stopMonitoring(obsolete) }
    for entry in registrations {
      try center.startMonitoring(entry.name, during: entry.schedule, events: entry.events)
    }
  }

  private func stopMonitoring() {
    let names = center.activities.filter(ScreenTimeStorage.owns)
    if !names.isEmpty { center.stopMonitoring(names) }
    reconciledRevision = nil
  }

  private enum SetupError: LocalizedError {
    case authorizationRequired, invalidMinutes, invalidBlock

    var errorDescription: String? {
      switch self {
      case .authorizationRequired: return "Allow Screen Time access to manage app limits."
      case .invalidMinutes: return "Choose apps and use a budget between 1 and 720 minutes."
      case .invalidBlock: return "Choose at least one day and app. Focus blocks must be 15 minutes or longer."
      }
    }
  }
}
