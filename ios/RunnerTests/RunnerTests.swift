import XCTest
import DeviceActivity
@testable import Runner

class RunnerTests: XCTestCase {
  func testOpeningPauseWaitsUntilTheStepIsDue() throws {
    let now = try XCTUnwrap(Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date()))
    let today = RecoveryPlan.dayKey(now)
    let tomorrow = RecoveryPlan.dayKey(
      try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: now))
    )
    let done = #"{"id":"done","title":"Read","day":"\#(today)","done":true}"#
    let future = #"{"id":"future","title":"Run","day":"\#(tomorrow)","started":true}"#
    let laterToday = #"{"id":"later","title":"Write","day":"\#(today)","startMinute":1020}"#
    let untimed = #"{"id":"untimed","title":"Tidy","day":"\#(today)"}"#

    func plan(with extra: String = "") throws -> RecoveryPlan {
      let json = #"{"steps":[\#(done),\#(future)\#(extra)]}"#
      return try JSONDecoder().decode(RecoveryPlan.self, from: Data(json.utf8))
    }

    XCTAssertNil(RecoveryPlan().openingStep(at: now))
    XCTAssertNil(try plan().openingStep(at: now))
    let timedPlan = try plan(with: ",\(laterToday)")
    let deadline = try XCTUnwrap(Calendar.current.date(bySettingHour: 17, minute: 0, second: 0, of: now))
    XCTAssertNil(timedPlan.openingStep(at: now))
    XCTAssertEqual(timedPlan.nextOpeningDeadline(after: now), deadline)
    XCTAssertEqual(timedPlan.openingStep(at: deadline)?.id, "later")
    XCTAssertNil(timedPlan.nextOpeningDeadline(after: deadline))
    XCTAssertEqual(try plan(with: ",\(untimed)").openingStep(at: now)?.id, "untimed")
  }

  @MainActor
  func testStepReminderScheduleUsesThreeFifteenMinuteCheckpoints() {
    XCTAssertEqual(AppDelegate.stepReminderPhases, [-15, 0, 15])
  }

  @available(iOS 16.0, *)
  func testSharedBudgetHasItsOwnShieldReason() {
    let instagram = UUID()
    let snapchat = UUID()
    let unprotected = UUID()
    let budget = ScreenTimeBudget(name: "Social", minutes: 60, apps: [instagram, snapchat])
    var state = ScreenTimeState()
    state.settings.budgets = [budget]

    XCTAssertNil(state.limitShield(for: instagram))
    state.reached.insert(budget.id)
    XCTAssertEqual(state.limitShield(for: instagram)?.status, "Social budget reached")
    XCTAssertEqual(state.limitShield(for: snapchat)?.status, "Social budget reached")
    XCTAssertNil(state.limitShield(for: unprotected))

    state.reached.insert(instagram)
    XCTAssertEqual(state.limitShield(for: instagram)?.status, "Daily limit reached")
  }

  @MainActor
  func testReminderInboxSurvivesLegacyUpgradeAndDrainsOnce() async throws {
    let suite = "focous.runner-tests.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("week", forKey: "focous.widget-action")
    WidgetPlanStore.enqueue("hardQuote:a", defaults: defaults)
    WidgetPlanStore.enqueue("quickStep:b", defaults: defaults)
    XCTAssertEqual(WidgetPlanStore.takeAction(defaults: defaults), "week")
    XCTAssertEqual(WidgetPlanStore.takeAction(defaults: defaults), "hardQuote:a")
    XCTAssertEqual(WidgetPlanStore.takeAction(defaults: defaults), "quickStep:b")
    XCTAssertNil(WidgetPlanStore.takeAction(defaults: defaults))
  }

  func testWidgetCompletionMergesIntoActiveGoalAndShieldWithoutEndingOtherTimer() throws {
    let now = Date()
    let day = RecoveryPlan.dayKey(now)
    let step = #"{"id":"next","day":"\#(day)","title":"Read"}"#
    let original = """
      {"steps":[],"session":{"stepId":"other"},"otherGoalSteps":[\(step)],
       "savedGoals":[{"id":"second","steps":[\(step)]}],"taskLock":{"stepId":"next"}}
      """
    let before = try JSONDecoder().decode(RecoveryPlan.self, from: Data(original.utf8))
    XCTAssertEqual(before.next(at: now)?.id, "next")
    let journal = ["next": Int64(now.timeIntervalSince1970 * 1000)]
    let merged = try WidgetPlanStore.merge(original, journal: journal)
    let after = try JSONDecoder().decode(RecoveryPlan.self, from: Data(merged.utf8))
    XCTAssertNil(after.next(at: now))
    XCTAssertNil(after.lockedStep)
    XCTAssertEqual(after.session?.stepId, "other")
    XCTAssertTrue(after.canTakeLimitBreak(at: now))
    XCTAssertEqual(try WidgetPlanStore.merge(merged, journal: journal), merged)
  }

  func testShortBlocksAcrossMidnightDoNotStartDuringPadding() throws {
    let window = ScreenTimeBlock.monitorWindow(start: 1438, end: 3)
    XCTAssertEqual(window.start, 1427)
    XCTAssertEqual(window.warning, 5)
    XCTAssertNil(ScreenTimeBlock.monitorWindow(start: 600, end: 615).warning)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
    let before = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 23, minute: 57)))
    let block = ScreenTimeBlock(name: "Read", days: [6], start: 1438, end: 3)
    XCTAssertFalse(block.isActive(before, calendar: calendar))
    XCTAssertTrue(block.isActive(before.addingTimeInterval(60), calendar: calendar))
    XCTAssertTrue(block.isActive(before.addingTimeInterval(240), calendar: calendar))
    XCTAssertFalse(block.isActive(before.addingTimeInterval(360), calendar: calendar))
  }

  @available(iOS 16.0, *)
  func testOnlyMatchingBonusTimerEndsBreakAndKeepsRedemption() throws {
    var state = ScreenTimeState()
    let now = Date()
    let reward = EarnedBreak(id: UUID(), ruleID: UUID(), day: RecoveryPlan.dayKey(now),
                             until: now.addingTimeInterval(0.75))
    state.earnedBreak = reward
    state.finishEarnedBreak(for: DeviceActivityName("focous.earned.\(UUID())"))
    XCTAssertEqual(state.earnedBreak, reward)
    let activity = DeviceActivityName("focous.earned.\(reward.id)")
    state.finishEarnedBreak(for: activity)
    state.finishEarnedBreak(for: activity)
    let expired = try XCTUnwrap(state.earnedBreak)
    XCTAssertLessThanOrEqual(expired.until, now)
    XCTAssertEqual(expired.day, reward.day)
    XCTAssertEqual(expired.ruleID, reward.ruleID)
  }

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

  func testLimitBreakIsAvailableOnAnEmptyDayButRequiresNoUnfinishedSteps() throws {
    let now = Date()
    let today = RecoveryPlan.dayKey(now)
    let yesterday = RecoveryPlan.dayKey(now.addingTimeInterval(-86400))
    func makePlan(_ steps: String) throws -> RecoveryPlan {
      let json = "{\"steps\":[\(steps)]}"
      return try JSONDecoder().decode(RecoveryPlan.self, from: Data(json.utf8))
    }
    let complete = "{\"id\":\"1\",\"title\":\"Write\",\"day\":\"\(today)\",\"done\":true}"
    let laterToday = "{\"id\":\"2\",\"title\":\"Run\",\"day\":\"\(today)\",\"startMinute\":1439}"
    let outstanding = "{\"id\":\"3\",\"title\":\"Read\",\"day\":\"\(yesterday)\"}"

    XCTAssertTrue(try makePlan("").canTakeLimitBreak(at: now))
    XCTAssertTrue(try makePlan(complete).canTakeLimitBreak(at: now))
    XCTAssertFalse(try makePlan("\(complete),\(laterToday)").canTakeLimitBreak(at: now))
    XCTAssertFalse(try makePlan("\(complete),\(outstanding)").canTakeLimitBreak(at: now))
  }
}
