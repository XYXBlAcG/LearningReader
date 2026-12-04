import XCTest
import AICore
@testable import PracticeCore

final class StudyRecommendationTests: XCTestCase {
    func testHiddenRecommendationsAreExcludedBeforeTakingLimit() {
        let context = StudyRecommendationContext(englishDue: 8, classroomDrafts: 1)
        let result = StudyRecommendationEngine.make(context, limit: 1, excluding: ["english"])
        XCTAssertEqual(result.map(\.action), [.classroom])
    }

    private func store() throws -> PracticeStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        return try PracticeStore(url: url)
    }

    private func dueItem(_ store: PracticeStore, title: String, due: Date) throws -> UUID {
        let id = try store.capture(title: title, question: title, answer: "答案", source: nil)
        try store.update(id) { item in
            item.scheduled = true
            item.card.due = due
        }
        return id
    }

    private func document(_ title: String, path: String = "note.md") -> StudyDocumentRef {
        .init(courseID: "course", kind: "note", path: path, title: title)
    }

    func testDueReviewComesFirst() throws {
        let store = try store()
        let now = Date()
        let first = try dueItem(store, title: "第一题", due: now.addingTimeInterval(-7200))
        _ = try dueItem(store, title: "第二题", due: now.addingTimeInterval(-3600))
        let items = store.items
        let result = StudyRecommendationEngine.make(.init(items: items, documents: [document("讲义")], now: now))
        XCTAssertEqual(result.first?.action, .review(first))
        XCTAssertEqual(result.first?.minutes, 5)
        XCTAssertTrue(result.first?.reason.contains("到期") == true)
    }

    func testWeakItemIsRecommendedWhenNothingIsDue() throws {
        let store = try store()
        let now = Date()
        let id = try store.capture(title: "薄弱题", question: "问", answer: "答", source: nil)
        try store.update(id) { $0.mistake = true }
        let result = StudyRecommendationEngine.make(.init(items: store.items, documents: [document("讲义")], now: now))
        XCTAssertEqual(result.first?.action, .review(id))
        XCTAssertTrue(result.first?.reason.contains("错题") == true || result.first?.reason.contains("不会") == true)
    }

    func testTimeFilterDropsLongTasksAndFallsBack() throws {
        let store = try store()
        let now = Date()
        let id = try store.capture(title: "旧题", question: "问", answer: "答", source: nil)
        let chapter = document("长章节")
        let result = StudyRecommendationEngine.make(.init(items: store.items, documents: [chapter],
                                                          chaptersDue: [chapter], availableMinutes: 5, now: now))
        XCTAssertTrue(result.allSatisfy { $0.minutes <= 5 })
        XCTAssertEqual(result.first?.action, .review(id))
    }

    func testEnglishAndClassroomCandidatesAppear() throws {
        let now = Date()
        let result = StudyRecommendationEngine.make(.init(englishDue: 12, classroomDrafts: 1, now: now))
        let actions = result.map(\.action)
        XCTAssertTrue(actions.contains(.englishReview))
        XCTAssertTrue(actions.contains(.classroom))
    }

    func testEmptyContextSuggestsAddingACourse() {
        let result = StudyRecommendationEngine.make(.init(now: Date()))
        XCTAssertEqual(result.first?.action, .browseCourses)
    }

    func testResultIsLimitedAndUnique() throws {
        let store = try store()
        let now = Date()
        _ = try dueItem(store, title: "题一", due: now.addingTimeInterval(-100))
        _ = try dueItem(store, title: "题二", due: now.addingTimeInterval(-200))
        let documents = [document("甲", path: "a.md"), document("乙", path: "b.md")]
        let result = StudyRecommendationEngine.make(.init(items: store.items, documents: documents,
                                                          englishDue: 3, classroomDrafts: 1, now: now), limit: 3)
        XCTAssertLessThanOrEqual(result.count, 3)
        XCTAssertEqual(Set(result.map(\.id)).count, result.count)
    }
}
