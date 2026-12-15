import XCTest
import AICore
@testable import PracticeCore

final class ReviewSessionTests: XCTestCase {
    func testSessionPersistsFixedQueueAndUndoRestoresPosition() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try PracticeStore(url: url)
        let first = try store.capture(title: "一", question: "一", answer: "答", source: nil)
        let second = try store.capture(title: "二", question: "二", answer: "答", source: nil)
        try store.startSession(ids: [first, second])
        try store.review(first, grade: 3, now: Date(), evidence: .init(hintLevel: 2))
        XCTAssertEqual(store.session?.current, second)
        let restored = try PracticeStore(url: url)
        XCTAssertEqual(restored.session?.current, second)
        XCTAssertEqual(restored.items[0].reviews.last?.evidence?.hintLevel, 2)
        try restored.undoReview(first)
        XCTAssertEqual(restored.session?.current, first)
        XCTAssertTrue(restored.items[0].reviews.isEmpty)
    }
}

extension ReviewSessionTests {
    func testDeferMovesOnlyTheEnglishSession() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try PracticeStore(url: url)
        let source = StudySource(courseID: "english", kind: "exercise", path: "lesson.md", anchor: "a", courseKey: "english")
        try store.saveRecalls([
            .init(title: "a", question: "a", answer: "释义", source: source),
            .init(title: "b", question: "b", answer: "释义", source: .init(courseID: "english", kind: "exercise", path: "lesson.md", anchor: "b", courseKey: "english"))
        ], enroll: true, kind: .vocabulary)
        let english = store.items.filter { $0.subject == .english }.map(\.id)
        let math = try store.capture(title: "导数", question: "求导", answer: "答", source: nil)
        try store.startSession(ids: [math])
        try store.startSession(ids: english)
        try store.deferCurrent(subject: .english)
        XCTAssertEqual(store.englishSession?.position, 1)
        XCTAssertEqual(store.session?.position, 0)
    }

    func testUndoAfterCompletionAllowsRegrading() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try PracticeStore(url: url)
        let first = try store.capture(title: "一", question: "一", answer: "答", source: nil)
        let second = try store.capture(title: "二", question: "二", answer: "答", source: nil)
        try store.startSession(ids: [first, second])
        try store.review(first, grade: 3, now: Date())
        try store.review(second, grade: 3, now: Date())
        XCTAssertTrue(store.session?.completed == true)
        try store.undoReview(second)
        XCTAssertEqual(store.session?.current, second)
        XCTAssertFalse(store.session?.isReviewingPrevious == true)
        try store.review(second, grade: 2, now: Date())
        XCTAssertTrue(store.session?.completed == true)
        XCTAssertEqual(store.items[1].reviews.map(\.grade), [2])
    }

    func testDailyStreakUsesStoredEnglishReviews() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try PracticeStore(url: url)
        let source = StudySource(courseID: "english", kind: "exercise", path: "lesson.md", anchor: "a", courseKey: "english")
        try store.saveRecalls([.init(title: "a", question: "a", answer: "释义", source: source)], enroll: true, kind: .vocabulary)
        let word = try XCTUnwrap(store.items.first)
        let now = Date()
        try store.review(word.id, grade: 1, now: now)
        XCTAssertEqual(EnglishReviewPolicy.dailyStreak(items: store.items, now: now), 1)
        let math = try store.capture(title: "题", question: "问", answer: "答", source: nil)
        try store.review(math, grade: 3, now: now)
        XCTAssertEqual(EnglishReviewPolicy.dailyStreak(items: store.items, now: now), 1)
    }

    func testRevealingAnswerStaysInEvidenceAfterCollapseAndReview() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try PracticeStore(url: url)
        let first = try store.capture(title: "一", question: "一", answer: "答", source: nil)
        let second = try store.capture(title: "二", question: "二", answer: "答", source: nil)
        try store.startSession(ids: [first, second])
        try store.revealSession(true)
        try store.revealSession(false)
        XCTAssertEqual(store.session?.revealed, false)
        XCTAssertEqual(store.session?.evidence?.answerRevealed, true)
        try store.review(first, grade: 1, now: Date(), evidence: store.session?.evidence)

        let restored = try PracticeStore(url: url)
        XCTAssertEqual(restored.items[0].reviews.last?.evidence?.answerRevealed, true)
        XCTAssertEqual(restored.session?.current, second)
        XCTAssertNil(restored.session?.evidence)
    }

    func testOldEvidenceWithoutAnswerRevealedStillDecodes() throws {
        let data = try XCTUnwrap(#"{"hintLevel":1,"minutes":3}"#.data(using: .utf8))
        let evidence = try JSONDecoder().decode(ReviewEvidence.self, from: data)
        XCTAssertEqual(evidence.hintLevel, 1)
        XCTAssertNil(evidence.answerRevealed)
    }
}
