import Foundation
import Darwin
import ActivityKit

@available(iOS 16.2, *)
struct ProtectedUsageActivity: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    let minimumUsed: Int?
    let maximumLeft: Int
    var trackedMinutes: Int?

    var summary: String {
      let used = minimumUsed.map { "\($0)+ min used" } ?? "Usage pending"
      let left = maximumLeft == 0 ? "0 min left" : "Up to \(maximumLeft) min left"
      return "Today · \(used) · \(left)"
    }
  }

  let visitID: UUID
  let name: String
  let startedAt: Date
  let expiresAt: Date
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
    var reminder: String? = nil

    func isDue(at date: Date) -> Bool {
      let today = RecoveryPlan.dayKey(date)
      let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
      let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
      return day < today || (day == today && (startMinute ?? 0) <= minute)
    }
  }

  struct Session: Decodable {
    let stepId: String
    var endMillis: Int64? = nil
  }
  struct TaskLock: Decodable { let stepId: String }
  var steps: [Step]?
  var otherGoalSteps: [Step]? = nil
  var session: Session?
  var recoveryStepId: String?
  var taskLock: TaskLock? = nil
  var blockedWebsites: [String]? = nil
  var websiteProtection: Bool? = nil
  var quietFocus: Bool? = nil
  var motivationPrompt: String? = nil
  var wallpaperQuotes: [String]? = nil
  var firstQuoteMinute: Int? = nil
  var secondQuoteMinute: Int? = nil
  var wallpaperTheme: String? = nil

  static let group = "group.com.focous.focous"
  static let storageFile = "focus-plan.json"
  static let widgetKind = "FocousDailyFocus"

  var lockedStep: Step? {
    guard let id = taskLock?.stepId else { return nil }
    return ((steps ?? []) + (otherGoalSteps ?? [])).first { $0.id == id && $0.done != true }
  }

  var quoteMinutes: [Int] {
    let first = min(1438, max(0, firstQuoteMinute ?? 480))
    return [first, min(1439, max(first + 1, secondQuoteMinute ?? 1200))]
  }

  func wallpaperQuote(at now: Date, fallback: [String]) -> String {
    let calendar = Calendar.current
    let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
    let times = quoteMinutes
    let beforeFirst = minute < times[0]
    let day = beforeFirst ? (calendar.date(byAdding: .day, value: -1, to: now) ?? now) : now
    let rotation = (calendar.component(.year, from: day) +
      (calendar.ordinality(of: .day, in: .year, for: day) ?? 1)) * 2
    let index = rotation + (beforeFirst || minute >= times[1] ? 1 : 0)
    let custom = (wallpaperQuotes ?? []).filter { !$0.isEmpty }
    let quotes = custom.isEmpty ? fallback : custom
    return quotes[index % quotes.count]
  }

  static func dayKey(_ date: Date) -> String {
    let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
  }

  func todaySummary(at date: Date) -> (complete: Int, pending: Int) {
    let today = Self.dayKey(date)
    let active = (steps ?? []) + (otherGoalSteps ?? [])
    let complete = active.filter { $0.day == today && $0.done == true }.count
    let pending = active.filter { $0.day <= today && $0.done != true }.count
    return (complete, pending)
  }

  func canTakeLimitBreak(at date: Date) -> Bool {
    todaySummary(at: date).pending == 0
  }

  func upcomingToday(at now: Date) -> Step? {
    let today = Self.dayKey(now)
    func earliest(_ items: [Step]) -> Step? {
      items.filter { $0.day == today && $0.done != true }
        .min { ($0.startMinute ?? -1) < ($1.startMinute ?? -1) }
    }
    return earliest(steps ?? []) ?? earliest(otherGoalSteps ?? [])
  }

  func openingStep(at now: Date) -> Step? {
    var current = self
    current.steps = steps?.filter { $0.isDue(at: now) }
    current.otherGoalSteps = otherGoalSteps?.filter { $0.isDue(at: now) }
    return current.next(at: now)
  }

  func nextOpeningDeadline(after now: Date) -> Date? {
    guard openingStep(at: now) == nil else { return nil }
    let today = Self.dayKey(now)
    return ((steps ?? []) + (otherGoalSteps ?? [])).compactMap { step -> Date? in
      guard step.day == today, step.done != true, !step.isDue(at: now),
            let minute = step.startMinute, (0..<1440).contains(minute) else { return nil }
      return Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: now)
    }.filter { $0 > now }.min()
  }

  func next(at now: Date) -> Step? {
    next(in: steps ?? [], at: now) ?? next(in: otherGoalSteps ?? [], at: now)
  }

  private func next(in candidates: [Step], at now: Date) -> Step? {
    let unfinished = candidates.filter { $0.done != true }
    let due = unfinished.filter { $0.isDue(at: now) }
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

enum ProtectionHistory {
  private struct Day: Codable {
    var blocks = 0
    var budgetObserved = false
    var hitBudget = false
  }

  static func recordShieldAction(at date: Date) {
    record(at: date) { $0.blocks += 1 }
  }

  static func recordBudgetDay(at date: Date, hit: Bool) {
    record(at: date) { day in
      day.budgetObserved = true
      day.hitBudget = day.hitBudget || hit
    }
  }

  static func snapshot() -> [[String: Any]] {
    withHistory { _, history in
      history.keys.sorted(by: >).compactMap { date in
        guard let day = history[date] else { return nil }
        return [
          "day": date, "blocks": day.blocks,
          "budgetObserved": day.budgetObserved, "hitBudget": day.hitBudget,
        ]
      }
    } ?? []
  }

  private static func record(at date: Date, _ edit: (inout Day) -> Void) {
    _ = withHistory { file, history in
      var updated = history
      let key = RecoveryPlan.dayKey(date)
      edit(&updated[key, default: Day()])
      if let cutoff = Calendar.current.date(byAdding: .day, value: -60, to: date) {
        let first = RecoveryPlan.dayKey(cutoff)
        updated = updated.filter { $0.key >= first }
      }
      try JSONEncoder().encode(updated).write(
        to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
      )
    }
  }

  private static func withHistory<T>(_ access: (URL, [String: Day]) throws -> T) -> T? {
    guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: RecoveryPlan.group)
    else { return nil }
    let lock = group.appendingPathComponent("protection-history.lock")
    let descriptor = open(lock.path, O_CREAT | O_RDWR, mode_t(0o600))
    guard descriptor >= 0 else { return nil }
    defer { close(descriptor) }
    guard flock(descriptor, LOCK_EX) == 0 else { return nil }
    defer { flock(descriptor, LOCK_UN) }
    let file = group.appendingPathComponent("protection-history.json")
    let decoded = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Day].self, from: $0) }
    return try? access(file, decoded ?? [:])
  }
}
