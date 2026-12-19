import Foundation
import XCTest
import AICore
@testable import PracticeCore

final class ChoicePracticeTests: XCTestCase {
    func testMergesHistoryAndKeepsCorrectedMistakesAcrossReloads() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("practice.json")
        let source = StudySource(courseID: "xi", kind: "exercise", path: "练习/导论.md", anchor: "study-1")
        let wrong = ChoicePracticeAttempt(selected: ["B"], correct: false, at: 100)
        let correct = ChoicePracticeAttempt(selected: ["A"], correct: true, at: 120)
        let store = try PracticeStore(url: url)
        let record = ChoicePracticeRecord(id: "study-1", label: "第 1 题", question: "题干", answer: "参考答案：A", correct: ["A"], attempts: [wrong])
        try store.saveChoices([record], source: source)
        try store.saveChoices([record], source: source)
        var updated = record
        updated.attempts = [wrong, correct]
        try store.saveChoices([updated], source: source)
        let items = try PracticeStore(url: url).items
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.choice?.attempts, [wrong, correct])
        XCTAssertEqual(items.first?.choice?.latest?.correct, true)
        XCTAssertEqual(items.first?.mistake, true)
        XCTAssertEqual(items.first?.scheduled, false)
    }

    func testRepeatedAttemptsStayInHistoryAndDescribeProgress() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("practice.json")
        let source = StudySource(courseID: "xi", kind: "exercise", path: "练习/导论.md", anchor: "study-1")
        let wrong = ChoicePracticeAttempt(selected: ["B"], correct: false, at: 100)
        let correct = ChoicePracticeAttempt(selected: ["A"], correct: true, at: 120)
        let record = ChoicePracticeRecord(id: "study-1", label: "第 1 题", question: "题干", answer: "参考答案：A",
                                          correct: ["A"], attempts: [wrong])
        let store = try PracticeStore(url: url)
        try store.saveChoices([record], source: source)
        XCTAssertNil(store.items.first?.choice?.comparison)

        var updated = record
        updated.attempts = [wrong, correct]
        try store.saveChoices([updated], source: source)
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.items.first?.choice?.attempts, [wrong, correct])
        XCTAssertEqual(store.items.first?.choice?.comparison?.improved, true)
        XCTAssertEqual(store.items.first?.choice?.comparison?.text, "较上次进步：由错误变为正确")

        let regressedAttempt = ChoicePracticeAttempt(selected: ["C"], correct: false, at: 140)
        var regressed = updated
        regressed.attempts = [correct, regressedAttempt]
        try store.saveChoices([regressed], source: source)
        let reloaded = try PracticeStore(url: url).items
        XCTAssertEqual(reloaded.first?.choice?.attempts.count, 3)
        XCTAssertEqual(reloaded.first?.choice?.attempts.map(\.at), [100, 120, 140])
        XCTAssertEqual(reloaded.first?.choice?.comparison?.improved, false)
        XCTAssertEqual(reloaded.first?.choice?.comparison?.text, "较上次退步：由正确变为错误")
    }
}
