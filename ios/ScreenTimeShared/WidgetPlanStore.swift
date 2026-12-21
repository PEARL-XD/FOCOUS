import Darwin
import Foundation
import AppIntents

enum WidgetPlanStore {
  private struct OpeningPauseSettings: Decodable {
    struct Rule: Decodable { let openingPause: Bool? }
    let enabled: Bool
    let pauseAt: Date?
    let rules: [Rule]
  }

  static let actionReady = Notification.Name("focous.widget-action-ready")
  private static let actionKey = "focous.widget-action"
  private static let journalName = "widget-completions.json"
  private static let protection: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]

  @MainActor
  static func enqueue(_ action: String) {
    enqueue(action, defaults: .standard)
    NotificationCenter.default.post(name: actionReady, object: nil)
  }

  @MainActor
  static func enqueue(_ action: String, defaults: UserDefaults) {
    var pending = defaults.stringArray(forKey: actionKey) ?? []
    if let legacy = defaults.string(forKey: actionKey) { pending.append(legacy) }
    pending.append(action)
    defaults.set(pending, forKey: actionKey)
  }

  @MainActor
  static func takeAction(defaults: UserDefaults = .standard) -> String? {
    if var pending = defaults.stringArray(forKey: actionKey), !pending.isEmpty {
      let next = pending.removeFirst()
      defaults.set(pending, forKey: actionKey)
      return next
    }
    for key in [actionKey, "focous.alarm-action"] {
      if let legacy = defaults.string(forKey: key) {
        defaults.removeObject(forKey: key)
        return legacy
      }
    }
    return nil
  }

  static func snapshot() -> RecoveryPlan? {
    try? withLock { folder in
      let file = folder.appendingPathComponent(RecoveryPlan.storageFile)
      let encoded = try String(contentsOf: file, encoding: .utf8)
      let current = try merge(encoded, journal: readJournal(folder))
      return try JSONDecoder().decode(RecoveryPlan.self, from: Data(current.utf8))
    }
  }

  static func merge(_ encoded: String) throws -> String {
    try withLock { folder in try merge(encoded, journal: readJournal(folder)) }
  }

  /// Applies pending completions and writes the same bytes to the shared Screen Time plan.
  static func save(_ encoded: String) throws -> String {
    try withLock { folder in
      let current = try merge(encoded, journal: readJournal(folder))
      let data = Data(current.utf8)
      // Never replace the last readable shield plan with an incompatible snapshot.
      _ = try JSONDecoder().decode(RecoveryPlan.self, from: data)
      try data.write(to: folder.appendingPathComponent(RecoveryPlan.storageFile), options: protection)
      return current
    }
  }

  static func acknowledge(_ applied: String) throws {
    try withLock { folder in
      var journal = try readJournal(folder)
      guard !journal.isEmpty else { return }
      let plan = try parse(applied)
      let steps = (plan["steps"] as? [[String: Any]] ?? []) +
        (plan["otherGoalSteps"] as? [[String: Any]] ?? [])
      let acknowledged = journal.filter { id, time in
        steps.contains { step in
          step["id"] as? String == id && step["done"] as? Bool == true &&
            ((step["completedAtMillis"] as? NSNumber)?.int64Value ?? -1) >= time
        }
      }.keys
      if !acknowledged.isEmpty {
        for id in acknowledged { journal.removeValue(forKey: id) }
        try writeJournal(journal, folder: folder)
      }
    }
  }

  static func markDone(_ id: String, at now: Date = Date()) throws {
    try withLock { folder in
      let file = folder.appendingPathComponent(RecoveryPlan.storageFile)
      let encoded = try String(contentsOf: file, encoding: .utf8)
      var journal = try readJournal(folder)
      var plan = try parse(try merge(encoded, journal: journal))
      // The app process applies changes to Screen Time, scheduled alerts, and running timers.
      let decoded = try JSONDecoder().decode(RecoveryPlan.self, from: JSONSerialization.data(withJSONObject: plan))
      let step = ((decoded.steps ?? []) + (decoded.otherGoalSteps ?? [])).first { $0.id == id }
      // A cached widget can still record completion if its opening-pause
      // settings changed after the widget was rendered.
      guard let step, !completionNeedsImmediateSync(step, in: decoded) else { return }
      let time = Int64(now.timeIntervalSince1970 * 1_000)
      guard apply(id, at: time, to: &plan) else { return }
      // The widget can be used for weeks without opening Runner. Keep every
      // completion that the private plan may still need to merge.
      let activeIDs = Set(((decoded.steps ?? []) + (decoded.otherGoalSteps ?? [])).map(\.id))
      journal = journal.filter { activeIDs.contains($0.key) || time - $0.value < 604_800_000 }
      journal[id] = time
      try writeJournal(journal, folder: folder)
      try JSONSerialization.data(withJSONObject: plan).write(to: file, options: protection)
    }
  }

  static func completionNeedsApp(_ step: RecoveryPlan.Step, in plan: RecoveryPlan, at now: Date = Date()) -> Bool {
    if completionNeedsImmediateSync(step, in: plan) { return true }
    guard plan.openingStep(at: now)?.id == step.id else { return false }
    var remaining = plan
    remaining.steps?.removeAll { $0.id == step.id }
    remaining.otherGoalSteps?.removeAll { $0.id == step.id }
    // The main app can remove the last step's opening shields immediately.
    guard remaining.openingStep(at: now) == nil,
          let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: RecoveryPlan.group),
          let data = try? Data(contentsOf: folder.appendingPathComponent("screen-time.json")),
          let state = try? JSONDecoder().decode(OpeningPauseSettings.self, from: data) else { return false }
    return state.enabled && (state.pauseAt.map { $0 > now } ?? true) &&
      state.rules.contains { $0.openingPause == true }
  }

  private static func completionNeedsImmediateSync(_ step: RecoveryPlan.Step, in plan: RecoveryPlan) -> Bool {
    step.id == plan.taskLock?.stepId || step.id == plan.session?.stepId ||
      step.reminder.map { $0 != "off" } == true
  }

  static func merge(_ encoded: String, journal: [String: Int64]) throws -> String {
    guard !journal.isEmpty else { return encoded }
    var plan = try parse(encoded)
    var changed = false
    for (id, time) in journal.sorted(by: { $0.value < $1.value }) {
      if apply(id, at: time, to: &plan) { changed = true }
    }
    guard changed else { return encoded }
    return String(decoding: try JSONSerialization.data(withJSONObject: plan), as: UTF8.self)
  }

  private static func apply(_ id: String, at time: Int64, to plan: inout [String: Any]) -> Bool {
    var current = plan["steps"] as? [[String: Any]] ?? []
    if let index = current.firstIndex(where: { $0["id"] as? String == id }) {
      let step = current[index]
      guard complete(&current[index], at: time) else { return false }
      plan["steps"] = current
      if let session = plan["session"] as? [String: Any], session["stepId"] as? String == id {
        finish(session, step: step, at: time, in: &plan)
      }
    } else {
      var goals = plan["savedGoals"] as? [[String: Any]] ?? []
      guard let index = goals.firstIndex(where: { goal in
        goal["archived"] as? Bool != true &&
          (goal["steps"] as? [[String: Any]])?.contains { $0["id"] as? String == id } == true
      }), var steps = goals[index]["steps"] as? [[String: Any]],
      let stepIndex = steps.firstIndex(where: { $0["id"] as? String == id }),
      complete(&steps[stepIndex], at: time) else { return false }
      goals[index]["steps"] = steps
      plan["savedGoals"] = goals
      if var mirror = plan["otherGoalSteps"] as? [[String: Any]],
         let mirrorIndex = mirror.firstIndex(where: { $0["id"] as? String == id }) {
        mirror[mirrorIndex] = steps[stepIndex]
        plan["otherGoalSteps"] = mirror
      }
    }
    if plan["recoveryStepId"] as? String == id { plan.removeValue(forKey: "recoveryStepId") }
    if (plan["taskLock"] as? [String: Any])?["stepId"] as? String == id { plan.removeValue(forKey: "taskLock") }
    return true
  }

  private static func complete(_ step: inout [String: Any], at time: Int64) -> Bool {
    guard step["done"] as? Bool != true else { return false }
    step["done"] = true
    step["started"] = false
    step["completedAtMillis"] = time
    step["completedDay"] = RecoveryPlan.dayKey(Date(timeIntervalSince1970: Double(time) / 1000))
    step.removeValue(forKey: "startedAtMillis")
    return true
  }

  private static func finish(_ session: [String: Any], step: [String: Any], at time: Int64, in plan: inout [String: Any]) {
    plan.removeValue(forKey: "session")
    guard let start = (session["startMillis"] as? NSNumber ?? step["startedAtMillis"] as? NSNumber)?.int64Value,
          let end = (session["endMillis"] as? NSNumber)?.int64Value else { return }
    let finished = min(time, end)
    var history = plan["focusHistory"] as? [[String: Any]] ?? []
    guard finished > start, !history.contains(where: { ($0["started"] as? NSNumber)?.int64Value == start }) else { return }
    history.append([
      "goalId": plan["goalId"] as? String ?? "first",
      "title": step["title"] as? String ?? "",
      "started": start,
      "finished": finished,
      "ranFullTime": finished == end
    ])
    plan["focusHistory"] = history
  }

  private static func parse(_ encoded: String) throws -> [String: Any] {
    guard let plan = try JSONSerialization.jsonObject(with: Data(encoded.utf8)) as? [String: Any] else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return plan
  }

  private static func readJournal(_ folder: URL) throws -> [String: Int64] {
    do {
      let data = try Data(contentsOf: folder.appendingPathComponent(journalName))
      return try JSONDecoder().decode([String: Int64].self, from: data)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return [:]
    }
  }

  private static func writeJournal(_ journal: [String: Int64], folder: URL) throws {
    try JSONEncoder().encode(journal).write(to: folder.appendingPathComponent(journalName), options: protection)
  }

  private static func withLock<T>(_ action: (URL) throws -> T) throws -> T {
    guard let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: RecoveryPlan.group) else {
      throw CocoaError(.fileReadNoPermission)
    }
    let path = folder.appendingPathComponent("widget-plan.lock").path
    let file = open(path, O_CREAT | O_RDWR, mode_t(0o600))
    guard file >= 0 else { throw CocoaError(.fileReadNoPermission) }
    defer { close(file) }
    guard flock(file, LOCK_EX) == 0 else { throw CocoaError(.fileReadNoPermission) }
    defer { flock(file, LOCK_UN) }
    return try action(folder)
  }
}

@available(iOS 17, *)
struct CompleteFocusWidgetStep: AppIntent {
  static let title: LocalizedStringResource = "Mark step done"
  static let isDiscoverable = false
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Step ID") var stepID: String

  init() {}
  init(stepID: String) { self.stepID = stepID }

  func perform() async throws -> some IntentResult {
    try WidgetPlanStore.markDone(stepID)
    return .result()
  }
}

@available(iOS 17, *)
struct ActOnFocusWidgetStep: AppIntent {
  static let title: LocalizedStringResource = "Act on the next FOCOUS step"
  static let isDiscoverable = false
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
  static let openAppWhenRun = true

  @Parameter(title: "Step ID") var stepID: String
  @Parameter(title: "Complete step") var complete: Bool

  init() {}
  init(stepID: String, complete: Bool = false) {
    self.stepID = stepID
    self.complete = complete
  }

  @MainActor
  func perform() async throws -> some IntentResult {
    let action = complete ? "widgetDone" : "widgetStart"
    WidgetPlanStore.enqueue("\(action):\(stepID)")
    return .result()
  }
}

@available(iOS 17, *)
struct ChangeWidgetFocusBlock: AppIntent {
  static let title: LocalizedStringResource = "Change FOCOUS focus block"
  static let isDiscoverable = false
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
  static let openAppWhenRun = true

  @Parameter(title: "Focus block ID") var blockID: String

  init() {}
  init(blockID: String) { self.blockID = blockID }

  @MainActor
  func perform() async throws -> some IntentResult {
    WidgetPlanStore.enqueue("widgetFocus:\(blockID)")
    return .result()
  }
}
