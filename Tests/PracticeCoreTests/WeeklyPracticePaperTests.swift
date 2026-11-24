import XCTest
import AICore
@testable import PracticeCore

final class WeeklyPracticePaperTests: XCTestCase {
    func testSundayUsesConfiguredTimeZoneAndManualCatchup() throws {
        let time = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-21T16:30:00Z"))
        let task = WeeklyPracticeTask(courseID: "course", timeZoneID: "Asia/Shanghai")
        XCTAssertEqual(task.period(at: time, automatic: true), "2026-11-22")
        XCTAssertNil(WeeklyPracticeTask(courseID: "course", timeZoneID: "UTC").period(at: time, automatic: true))
        XCTAssertEqual(task.period(at: time.addingTimeInterval(86400), automatic: false), "2026-11-22")
    }

    func testManualCatchupCanRunWithAutomaticTurnedOff() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try WeeklyPracticeStore(url: url)
        let task = WeeklyPracticeTask(courseID: "course", timeZoneID: "UTC", enabled: false)
        let sunday = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-22T10:00:00Z"))
        try store.configure(task)
        XCTAssertNil(task.period(at: sunday, automatic: true))
        let period = try XCTUnwrap(task.period(at: sunday, automatic: false))
        XCTAssertNil(try store.begin(period: period, automatic: true))
        XCTAssertNotNil(try store.begin(period: period, automatic: false))
    }

    func testPersistedRunBlocksDuplicateAutomaticRequestsAndCanBeResumed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("weekly.json")
        let task = WeeklyPracticeTask(courseID: "course", timeZoneID: "Asia/Shanghai")
        let initial = try WeeklyPracticeStore(url: url)
        try initial.configure(task)
        let run = try XCTUnwrap(initial.begin(period: "2026-11-22", automatic: true))
        XCTAssertNil(try initial.begin(period: run.period, automatic: true))
        let question = WeeklyPracticeQuestion(title: "第 1 题", question: "计算 $1+1$。", answer: "2", reason: "回顾", source: nil)
        try initial.saveDraft(run.id, questions: [question])
        let reopened = try WeeklyPracticeStore(url: url)
        XCTAssertEqual(reopened.runs.first?.state, .retry)
        XCTAssertNil(try reopened.begin(period: run.period, automatic: true))
        let resumed = try XCTUnwrap(reopened.begin(period: run.period, automatic: false))
        XCTAssertEqual(resumed.id, run.id)
        XCTAssertEqual(resumed.questions.map(\.id), [question.id])
        try reopened.finish(run.id, questions: [question], mode: .course)
        XCTAssertNil(try reopened.begin(period: run.period, automatic: false))
        XCTAssertEqual(try WeeklyPracticeStore(url: url).runs.first?.questions.first?.question, question.question)
    }
}
