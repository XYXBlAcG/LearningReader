import XCTest
@testable import LearningReader

@MainActor
final class FocusStoreTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func day(_ offset: Int) -> Date {
        let calendar = Calendar.current
        let base = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        return calendar.date(byAdding: .day, value: offset, to: base)!.addingTimeInterval(12 * 3600)
    }

    func testStartPauseResumeAndFinishRecordsActualTime() throws {
        let focus = FocusStore(root: root, now: day(0))
        focus.start(kind: .reading, title: "定积分", plannedMinutes: 25, now: day(0))
        XCTAssertEqual(focus.elapsed(now: day(0).addingTimeInterval(60)), 60)
        focus.pause(now: day(0).addingTimeInterval(60))
        XCTAssertEqual(focus.elapsed(now: day(0).addingTimeInterval(600)), 60)
        focus.resume(now: day(0).addingTimeInterval(600))
        XCTAssertEqual(focus.elapsed(now: day(0).addingTimeInterval(660)), 120)
        focus.finish(completed: false, now: day(0).addingTimeInterval(660))
        XCTAssertNil(focus.active)
        XCTAssertEqual(focus.sessions.count, 1)
        XCTAssertEqual(focus.sessions.last?.activeSeconds, 120)
        XCTAssertEqual(focus.sessions.last?.completed, false)
    }

    func testInterruptionPausesAndCounts() throws {
        let focus = FocusStore(root: root, now: day(0))
        focus.start(kind: .free, title: "专注", plannedMinutes: 25, now: day(0))
        focus.recordInterruption(now: day(0).addingTimeInterval(45))
        XCTAssertEqual(focus.active?.interruptions, 1)
        XCTAssertNil(focus.active?.runningSince)
        XCTAssertEqual(focus.elapsed(now: day(0).addingTimeInterval(600)), 45)
    }

    func testSummaryCountsTodayWeekAndStreak() throws {
        let focus = FocusStore(root: root, now: day(0))
        for offset in [-2, -1, 0] {
            focus.start(kind: .reading, title: "专注", plannedMinutes: 15, now: day(offset))
            focus.finish(completed: true, now: day(offset).addingTimeInterval(300))
        }
        let summary = focus.summary(now: day(0))
        XCTAssertEqual(summary.todayMinutes, 5)
        XCTAssertGreaterThanOrEqual(summary.weekMinutes, 15)
        XCTAssertEqual(summary.streakDays, 3)
    }

    func testRestoringRunningSessionPausesAndCountsInterruption() throws {
        let first = FocusStore(root: root, now: day(0))
        first.start(kind: .review, title: "复习", plannedMinutes: 25, now: day(0))
        first.checkpoint(now: day(0).addingTimeInterval(40))
        let restored = FocusStore(root: root, now: day(0).addingTimeInterval(120))
        XCTAssertEqual(restored.active?.interruptions, 1)
        XCTAssertNil(restored.active?.runningSince)
        XCTAssertEqual(restored.active?.activeSeconds, 40)
    }

    func testRestoringADueSessionFinishesItInsteadOfLeavingItPaused() throws {
        let first = FocusStore(root: root, now: day(0))
        first.start(kind: .review, title: "复习", plannedMinutes: 1, now: day(0))
        first.checkpoint(now: day(0).addingTimeInterval(60))
        let restored = FocusStore(root: root, now: day(0).addingTimeInterval(90))
        XCTAssertNil(restored.active)
        XCTAssertEqual(restored.sessions.count, 1)
        XCTAssertEqual(restored.sessions.last?.completed, true)
        XCTAssertEqual(restored.sessions.last?.activeSeconds, 60)
        XCTAssertEqual(restored.latestResult?.completed, true)
    }

    func testStartingWhileASessionIsActiveIsRejected() throws {
        let focus = FocusStore(root: root, now: day(0))
        XCTAssertTrue(focus.start(kind: .free, title: "专注", plannedMinutes: 1, now: day(0)))
        XCTAssertFalse(focus.start(kind: .free, title: "另一个", plannedMinutes: 1, now: day(0)))
        XCTAssertEqual(focus.active?.title, "专注")
    }

    func testInAppFocusSurvivesNavigationAndBackgroundPausesOnce() throws {
        let focus = FocusStore(root: root, now: day(0))
        focus.start(title: "学习", plannedMinutes: 1, mode: .inApp, now: day(0))
        let id = focus.active?.id
        focus.start(title: "另一个页面", plannedMinutes: 25, now: day(0))
        XCTAssertEqual(focus.active?.id, id)
        XCTAssertEqual(focus.active?.mode, .inApp)
        focus.enterBackground(now: day(0).addingTimeInterval(20))
        focus.enterBackground(now: day(0).addingTimeInterval(25))
        XCTAssertEqual(focus.active?.interruptions, 1)
        XCTAssertEqual(focus.elapsed(now: day(0).addingTimeInterval(100)), 20)
        focus.resume(now: day(0).addingTimeInterval(100))
        focus.finishIfDue(now: day(0).addingTimeInterval(140))
        focus.finishIfDue(now: day(0).addingTimeInterval(141))
        XCTAssertEqual(focus.sessions.map(\.activeSeconds), [60])
        XCTAssertEqual(focus.latestResult?.id, id)
    }

    func testFinishingAutoCompletesWhenPlannedReached() throws {
        let focus = FocusStore(root: root, now: day(0))
        focus.start(kind: .free, title: "专注", plannedMinutes: 1, now: day(0))
        focus.finish(completed: nil, now: day(0).addingTimeInterval(90))
        XCTAssertEqual(focus.sessions.last?.completed, true)
        XCTAssertEqual(focus.sessions.last?.activeSeconds, 60)
    }
}
