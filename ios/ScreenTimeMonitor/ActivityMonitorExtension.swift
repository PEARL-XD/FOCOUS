import DeviceActivity
import Foundation
import os

final class ActivityMonitorExtension: DeviceActivityMonitor {
  private let logger = Logger(subsystem: "com.focous.focous", category: "ScreenTimeMonitor")

  override func intervalDidStart(for activity: DeviceActivityName) {
    super.intervalDidStart(for: activity)
    guard activity == ScreenTimeStorage.dailyActivity else { return }
    update { _ in }
  }

  override func intervalDidEnd(for activity: DeviceActivityName) {
    super.intervalDidEnd(for: activity)
    guard activity == ScreenTimeStorage.dailyActivity else { return }
    update { _ in }
  }

  override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
    super.eventDidReachThreshold(event, activity: activity)
    guard activity == ScreenTimeStorage.dailyActivity else { return }
    update { state in
      guard state.enabled, let rule = state.rules.first(where: { state.eventName(for: $0) == event }) else {
        return
      }
      state.reached.insert(rule.id)
    }
  }

  private func update(_ mutate: (inout ScreenTimeState) -> Void) {
    do {
      _ = try ScreenTimeStorage.update(mutate)
    } catch {
      logger.error("Could not update daily shields: \(error.localizedDescription, privacy: .private)")
    }
  }
}
