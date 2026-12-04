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
}
