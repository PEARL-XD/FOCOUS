import Darwin
import DeviceActivity
import Foundation
import ManagedSettings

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

  var effectiveMode: ScreenTimeMode { mode ?? .hard }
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
  private var day = ""

  var settings: ScreenTimeOptions {
    get { options ?? ScreenTimeOptions() }
    set { options = newValue }
  }

  mutating func advance(to now: Date) {
    if let pauseAt, pauseAt <= now {
      enabled = false
      self.pauseAt = nil
    }
    let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now)
    let today = "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    guard day != today else { return }
    day = today
    reached.removeAll()
  }

  func eventName(for id: UUID) -> DeviceActivityEvent.Name {
    DeviceActivityEvent.Name("\(revision.uuidString).\(id.uuidString)")
  }

  func shieldedApps(at now: Date) -> Set<ApplicationToken> {
    guard enabled, pauseAt.map({ $0 > now }) ?? true else { return [] }
    let budgets = settings.budgets.filter { reached.contains($0.id) }
    let blocked = settings.blocks.filter { $0.isActive(now) }.reduce(into: Set<UUID>()) {
      $0.formUnion($1.apps)
    }
    return Set(rules.filter { rule in
      blocked.contains(rule.id) || (rule.effectiveMode == .hard &&
        (reached.contains(rule.id) || budgets.contains { $0.apps.contains(rule.id) }))
    }.map(\.application))
  }

  mutating func record(_ event: DeviceActivityEvent.Name) -> ScreenTimeNudge? {
    guard enabled else { return nil }
    if let rule = rules.first(where: { eventName(for: $0.id) == event }) {
      guard reached.insert(rule.id).inserted else { return nil }
      return ScreenTimeNudge(title: rule.effectiveMode == .hard ? "App paused" : "Daily limit reached",
                             hard: rule.effectiveMode == .hard)
    }
    if let budget = settings.budgets.first(where: { eventName(for: $0.id) == event }) {
      guard reached.insert(budget.id).inserted else { return nil }
      let hard = rules.contains { budget.apps.contains($0.id) && $0.effectiveMode == .hard }
      return ScreenTimeNudge(title: "\(budget.name) budget reached", hard: hard)
    }
    return nil
  }
}

struct ScreenTimeNudge {
  let title: String
  let hard: Bool
}

struct RecoveryPlan: Decodable {
  struct Step: Decodable {
    let id: String
    let title: String
    let day: String
    var done: Bool?
    var started: Bool?
    var startedAtMillis: Int64?
    var startMinute: Int?
  }

  struct Session: Decodable { let stepId: String }
  var steps: [Step]?
  var session: Session?
  var recoveryStepId: String?

  func next(at now: Date) -> Step? {
    let calendar = Calendar(identifier: .gregorian)
    let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
    let today = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    let unfinished = (steps ?? []).filter { $0.done != true }
    let due = unfinished.filter {
      $0.day < today || ($0.day == today && ($0.startMinute ?? 0) <= minute)
    }
    if let recovery = due.first(where: { $0.id == recoveryStepId }) { return recovery }
    let started = unfinished.filter { $0.started == true }
    if let active = started.first(where: { $0.id == session?.stepId }) { return active }
    if let latest = started.max(by: { ($0.startedAtMillis ?? -1) < ($1.startedAtMillis ?? -1) }) {
      return latest
    }
    return due.min { a, b in
      a.day == b.day ? (a.startMinute ?? -1) < (b.startMinute ?? -1) : a.day < b.day
    }
  }
}

@available(iOS 16.0, *)
enum ScreenTimeStorage {
  static let dailyActivity = DeviceActivityName("focous.daily")
  static func owns(_ activity: DeviceActivityName) -> Bool {
    activity == dailyActivity || activity.rawValue.hasPrefix("focous.daily.") ||
      activity.rawValue.hasPrefix("focous.block.")
  }
  private static let group = "group.com.focous.focous"
  private static let shieldStore = ManagedSettingsStore(named: .init("focous.hard-mode"))

  static func read() throws -> ScreenTimeState {
    try withStore { _, state in state }
  }

  static func savePlan(_ plan: String) throws {
    try Data(plan.utf8).write(to: try folder().appendingPathComponent("focus-plan.json"),
                             options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  static func recoveryStep(at date: Date) -> RecoveryPlan.Step? {
    guard let url = try? folder().appendingPathComponent("focus-plan.json"),
          let data = try? Data(contentsOf: url) else { return nil }
    return (try? JSONDecoder().decode(RecoveryPlan.self, from: data))?.next(at: date)
  }

  // Runner and the monitor extension share one transaction lock. The DeviceActivity
  // registration itself stays outside this lock because it can kick off callbacks.
  static func update(_ mutate: (inout ScreenTimeState) -> Void = { _ in }) throws -> ScreenTimeState {
    try withStore { file, previous in
      let now = Date()
      var state = previous
      state.advance(to: now)
      mutate(&state)
      if state != previous {
        try JSONEncoder().encode(state)
          .write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
      }
      let tokens = state.shieldedApps(at: now)
      let shield: Set<ApplicationToken>? = tokens.isEmpty ? nil : tokens
      if shieldStore.shield.applications != shield {
        shieldStore.shield.applications = shield
      }
      return state
    }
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
    guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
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
