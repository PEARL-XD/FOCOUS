import Darwin
import DeviceActivity
import Foundation
import ManagedSettings

@available(iOS 16.0, *)
struct ScreenTimeRule: Codable, Equatable, Identifiable {
  var id = UUID()
  let application: ApplicationToken
  var minutes = 30
}

@available(iOS 16.0, *)
struct ScreenTimeState: Codable, Equatable {
  var rules: [ScreenTimeRule] = []
  var enabled = false
  var revision = UUID()
  var reached: Set<UUID> = []
  private var day = ""

  mutating func resetForNewDay(_ now: Date = Date()) {
    let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now)
    let today = "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    guard day != today else { return }
    day = today
    reached.removeAll()
  }

  func eventName(for rule: ScreenTimeRule) -> DeviceActivityEvent.Name {
    DeviceActivityEvent.Name("\(revision.uuidString).\(rule.id.uuidString)")
  }
}

@available(iOS 16.0, *)
enum ScreenTimeStorage {
  static let dailyActivity = DeviceActivityName("focous.daily")
  private static let group = "group.com.focous.focous"
  private static let shieldStore = ManagedSettingsStore(named: .init("focous.hard-mode"))

  // Runner and the monitor extension share one transaction lock. The DeviceActivity
  // registration itself stays outside this lock because it can kick off callbacks.
  static func update(_ mutate: (inout ScreenTimeState) -> Void = { _ in }) throws -> ScreenTimeState {
    let manager = FileManager.default
    guard let folder = manager.containerURL(forSecurityApplicationGroupIdentifier: group) else {
      throw StorageError.missingContainer
    }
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
    var state = previous
    state.resetForNewDay()
    mutate(&state)
    if state != previous {
      let data = try JSONEncoder().encode(state)
      try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    let tokens = Set(state.rules.filter { state.reached.contains($0.id) }.map(\.application))
    let shield: Set<ApplicationToken>? = state.enabled && !tokens.isEmpty ? tokens : nil
    if shieldStore.shield.applications != shield {
      shieldStore.shield.applications = shield
    }
    return state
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
