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
        "limitCount": state.rules.count,
        "shieldedCount": running ? state.reached.count : 0,
      ]
    }
  }

  static let shared = ScreenTimeController()
  private let center = DeviceActivityCenter()
  private let authorization = AuthorizationCenter.shared

  func authorize() async throws -> Snapshot {
    // Authorization revocation voids previously issued app tokens.
    if authorization.authorizationStatus != .approved {
      _ = try snapshot()
    }
    try await authorization.requestAuthorization(for: .individual)
    return try snapshot()
  }

  func snapshot() throws -> Snapshot {
    let authorized = authorization.authorizationStatus == .approved
    let state = try ScreenTimeStorage.update { state in
      if !authorized && (state.enabled || !state.rules.isEmpty) {
        state = ScreenTimeState()
      }
    }
    let monitored = center.activities.contains(ScreenTimeStorage.dailyActivity)
    if !authorized && monitored {
      center.stopMonitoring([ScreenTimeStorage.dailyActivity])
    } else if authorized && state.enabled && !monitored {
      try startMonitoring(state)
    }
    return Snapshot(
      state: state,
      authorized: authorized,
      running: authorized && state.enabled
    )
  }

  func setApplications(_ applications: Set<ApplicationToken>) throws -> Snapshot {
    try change { state in
      let existing = state.rules.filter { applications.contains($0.application) }
      let previous = Set(existing.map(\.application))
      state.rules = existing + applications.subtracting(previous).map {
        ScreenTimeRule(application: $0)
      }
    }
  }

  func setMinutes(_ minutes: Int, for id: UUID) throws -> Snapshot {
    guard (1...720).contains(minutes) else { throw SetupError.invalidMinutes }
    return try change { state in
      if let index = state.rules.firstIndex(where: { $0.id == id }) {
        state.rules[index].minutes = minutes
      }
    }
  }

  func remove(_ id: UUID) throws -> Snapshot {
    try change { $0.rules.removeAll { $0.id == id } }
  }

  func setEnabled(_ enabled: Bool) throws -> Snapshot {
    try change { $0.enabled = enabled }
  }

  private func change(_ mutate: (inout ScreenTimeState) -> Void) throws -> Snapshot {
    guard authorization.authorizationStatus == .approved else {
      throw SetupError.authorizationRequired
    }

    var previous = ScreenTimeState()
    let updated = try ScreenTimeStorage.update { state in
      previous = state
      mutate(&state)
      state.enabled = state.enabled && !state.rules.isEmpty
      if state.rules != previous.rules || state.enabled != previous.enabled {
        state.revision = UUID()
        let unchanged = Set(state.rules.filter { previous.rules.contains($0) }.map(\.id))
        state.reached.formIntersection(unchanged)
      }
    }

    guard updated.revision != previous.revision else { return try snapshot() }

    do {
      if updated.enabled {
        try startMonitoring(updated)
      } else {
        center.stopMonitoring([ScreenTimeStorage.dailyActivity])
      }
    } catch {
      // A failed update must leave the previous schedule and shield usable.
      let rollback = try ScreenTimeStorage.update { state in
        guard state.revision == updated.revision else { return }
        let reached = state.reached
        state = previous
        state.resetForNewDay()
        let unchanged = Set(state.rules.filter { updated.rules.contains($0) }.map(\.id))
        state.reached.formUnion(reached.intersection(unchanged))
      }
      if rollback.enabled && !center.activities.contains(ScreenTimeStorage.dailyActivity) {
        try startMonitoring(rollback)
      }
      throw error
    }

    return try snapshot()
  }

  private func startMonitoring(_ state: ScreenTimeState) throws {
    let schedule = DeviceActivitySchedule(
      intervalStart: DateComponents(hour: 0, minute: 0, second: 0),
      intervalEnd: DateComponents(hour: 23, minute: 59, second: 59),
      repeats: true
    )
    let events = Dictionary(uniqueKeysWithValues: state.rules.map { rule in
      let threshold = DateComponents(hour: rule.minutes / 60, minute: rule.minutes % 60)
      let event: DeviceActivityEvent
      if #available(iOS 17.4, *) {
        event = DeviceActivityEvent(
          applications: [rule.application],
          threshold: threshold,
          includesPastActivity: true
        )
      } else {
        event = DeviceActivityEvent(applications: [rule.application], threshold: threshold)
      }
      return (state.eventName(for: rule), event)
    })
    try center.startMonitoring(ScreenTimeStorage.dailyActivity, during: schedule, events: events)
  }

  private enum SetupError: LocalizedError {
    case authorizationRequired, invalidMinutes

    var errorDescription: String? {
      switch self {
      case .authorizationRequired: return "Allow Screen Time access to manage app limits."
      case .invalidMinutes: return "Use a daily limit between 1 and 720 minutes."
      }
    }
  }
}
