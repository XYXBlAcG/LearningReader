import XCTest
import AICore
@testable import PracticeCore

final class ReviewRemovalTests: XCTestCase {
    private func makeStore() throws -> PracticeStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return try PracticeStore(url: url)
    }

    func testRemovingItemTakesItOutOfDueAndRecommendations() throws {
        let store = try makeStore()
        let now = Date()
        let id = try store.capture(title: "题目", question: "问", answer: "答", source: nil)
        try store.update(id) { $0.scheduled = true; $0.card.due = now.addingTimeInterval(-60) }
        XCTAssertEqual(store.due(now: now).map(\.id), [id])
        try store.removeFromReview(id)
        XCTAssertTrue(store.due(now: now).isEmpty)
        XCTAssertTrue(store.items.first?.isRemoved == true)
        let recommendations = StudyRecommendationEngine.make(.init(items: store.items, now: now))
        XCTAssertFalse(recommendations.contains { if case .review = $0.action { return true } else { return false } })
        try store.update(id) { $0.mistake = true }
        let afterMistake = StudyRecommendationEngine.make(.init(items: store.items, now: now))
        XCTAssertFalse(afterMistake.contains { if case .review = $0.action { return true } else { return false } })
        try store.restoreReview(id)
        XCTAssertEqual(store.due(now: now).map(\.id), [id])
        XCTAssertFalse(store.items.first?.isRemoved == true)
    }

    func testRemovingOneExerciseRemovesAllItsItems() throws {
        let store = try makeStore()
        let now = Date()
        let source = StudySource(courseID: "course", kind: "exercise", path: "lesson.md", anchor: "1")
        let first = try store.capture(title: "第一题", question: "问", answer: "答", source: source)
        let second = try store.capture(title: "第二题", question: "问", answer: "答", source: StudySource(courseID: "course", kind: "exercise", path: "lesson.md", anchor: "2"))
        let other = try store.capture(title: "另一课", question: "问", answer: "答", source: StudySource(courseID: "course", kind: "exercise", path: "other.md", anchor: "1"))
        for id in [first, second, other] { try store.update(id) { $0.scheduled = true; $0.card.due = now.addingTimeInterval(-60) } }
        try store.removeFromReview(courseID: "course", path: "lesson.md")
        XCTAssertEqual(Set(store.due(now: now).map(\.id)), [other])
        XCTAssertEqual(store.items.filter(\.isRemoved).count, 2)
    }
}
