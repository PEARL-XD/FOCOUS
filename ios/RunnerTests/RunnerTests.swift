import XCTest
@testable import Runner

class RunnerTests: XCTestCase {
  @available(iOS 16.0, *)
  func testExistingScreenTimeFileKeepsItsSettingsOnUpgrade() throws {
    let revision = UUID()
    let oldVersion = """
      {"rules":[],"enabled":true,"revision":"\(revision)","reached":[],"day":"2026-12-14"}
      """
    let state = try JSONDecoder().decode(ScreenTimeState.self, from: Data(oldVersion.utf8))
    XCTAssertTrue(state.enabled)
    XCTAssertEqual(state.revision, revision)
    XCTAssertTrue(state.settings.budgets.isEmpty)
    XCTAssertTrue(state.settings.blocks.isEmpty)
    XCTAssertNil(state.pauseAt)
  }

  func testOvernightFocusBlockUsesTheDayItStarted() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
    let friday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 23)))
    let block = ScreenTimeBlock(name: "Sleep", days: [6], start: 22 * 60, end: 6 * 60)
    XCTAssertTrue(block.isActive(friday, calendar: calendar))
    XCTAssertTrue(block.isActive(friday.addingTimeInterval(6 * 3600), calendar: calendar))
    XCTAssertFalse(block.isActive(friday.addingTimeInterval(7 * 3600), calendar: calendar))
    XCTAssertFalse(block.isActive(friday.addingTimeInterval(24 * 3600), calendar: calendar))
  }

  @available(iOS 16.0, *)
  func testExpiredPauseKeepsConfiguredRulesAndDisablesProtection() {
    var state = ScreenTimeState()
    state.enabled = true
    state.settings.pauseDelay = 15
    let now = Date()
    state.pauseAt = now.addingTimeInterval(-1)
    state.advance(to: now)
    XCTAssertFalse(state.enabled)
    XCTAssertNil(state.pauseAt)
    XCTAssertEqual(state.settings.pauseDelay, 15)
  }
}
