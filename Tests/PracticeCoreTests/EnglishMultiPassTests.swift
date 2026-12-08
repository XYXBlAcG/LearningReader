import XCTest
import AICore
@testable import PracticeCore

final class EnglishMultiPassTests: XCTestCase {
    private func makeStore() throws -> (PracticeStore, [UUID], URL) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try PracticeStore(url: url)
        let recalls = (1...3).map { index in
            RecallExercise(title: "word\(index)", question: "word\(index)",
                           answer: "释义\(index)",
                           source: StudySource(courseID: "english", kind: "exercise", path: "lesson.md",
                                               anchor: "word\(index)", courseKey: "english"))
        }
        try store.saveRecalls(recalls, enroll: true, kind: .vocabulary)
        return (store, store.items.map(\.id), url)
    }

    private func grade(_ store: PracticeStore, _ grade: Int, now: Date = Date()) throws {
        guard let id = store.englishSession?.current else { return }
        try store.review(id, grade: grade, now: now)
    }

    func testKnownWordFinishesAfterOnePass() throws {
        let (store, ids, _) = try makeStore()
        try store.startSession(ids: ids, passes: 3)
        for _ in ids { try grade(store, 3) }
        XCTAssertTrue(store.englishSession?.completed == true)
        XCTAssertTrue(store.items.allSatisfy { $0.reviews.count == 1 && $0.reviews.first?.grade == 3 })
        XCTAssertEqual(store.englishSession?.requiredAttempts(for: ids[0]), 1)
    }

    func testFuzzyWordNeedsTwoPasses() throws {
        let (store, ids, _) = try makeStore()
        try store.startSession(ids: [ids[0]], passes: 3)
        try grade(store, 2)
        XCTAssertEqual(store.englishSession?.completed, false)
        XCTAssertEqual(store.englishSession?.attemptCount(for: ids[0]), 1)
        XCTAssertEqual(store.englishSession?.requiredAttempts(for: ids[0]), 2)
        try grade(store, 3)
        XCTAssertTrue(store.englishSession?.completed == true)
        XCTAssertEqual(store.items.first?.reviews.first?.grade, 2)
    }

    func testUnknownWordNeedsThreePasses() throws {
        let (store, ids, _) = try makeStore()
        try store.startSession(ids: [ids[0]], passes: 3)
        try grade(store, 1)
        try grade(store, 3)
        XCTAssertEqual(store.englishSession?.completed, false)
        XCTAssertEqual(store.englishSession?.attemptCount(for: ids[0]), 2)
        try grade(store, 3)
        XCTAssertTrue(store.englishSession?.completed == true)
        XCTAssertEqual(store.items.first?.reviews.first?.grade, 1)
    }

    func testFuzzyThenUnknownExtendsToThreePasses() throws {
        let (store, ids, _) = try makeStore()
        try store.startSession(ids: [ids[0]], passes: 3)
        try grade(store, 2)
        XCTAssertEqual(store.englishSession?.requiredAttempts(for: ids[0]), 2)
        try grade(store, 1)
        XCTAssertEqual(store.englishSession?.requiredAttempts(for: ids[0]), 3)
        try grade(store, 3)
        XCTAssertTrue(store.englishSession?.completed == true)
        XCTAssertEqual(store.items.first?.reviews.first?.grade, 1)
    }

    func testQueueMovesKnownWordOutAndFailedWordToTheEnd() throws {
        let (store, ids, _) = try makeStore()
        try store.startSession(ids: ids, passes: 3)
        try grade(store, 2)
        XCTAssertEqual(store.englishSession?.queue, [ids[1], ids[2], ids[0]])
        try grade(store, 3)
        XCTAssertEqual(store.englishSession?.queue, [ids[2], ids[0]])
        XCTAssertEqual(store.englishSession?.masteredCount, 1)
    }

    func testReverseRecallOnLastPassForFailedWords() throws {
        let (store, ids, _) = try makeStore()
        try store.startSession(ids: [ids[0]], passes: 3)
        try grade(store, 1)
        XCTAssertFalse(store.englishSession?.shouldUseReverseRecall(for: ids[0]) == true)
        try grade(store, 3)
        XCTAssertTrue(store.englishSession?.shouldUseReverseRecall(for: ids[0]) == true)
        try grade(store, 3)
        XCTAssertTrue(store.englishSession?.completed == true)
    }

    func testFuzzyWordUsesReverseOnSecondPass() throws {
        let (store, ids, _) = try makeStore()
        try store.startSession(ids: [ids[0]], passes: 3)
        try grade(store, 2)
        XCTAssertTrue(store.englishSession?.shouldUseReverseRecall(for: ids[0]) == true)
    }

    func testSkippingCardRemovesItWithoutScheduling() throws {
        let (store, ids, _) = try makeStore()
        try store.startSession(ids: ids, passes: 3)
        try store.deferCurrent(subject: .english)
        XCTAssertEqual(store.englishSession?.queue?.count, 2)
        try store.deferCurrent(subject: .english)
        try store.deferCurrent(subject: .english)
        XCTAssertEqual(store.englishSession?.completed, true)
        XCTAssertTrue(store.items.allSatisfy { $0.reviews.isEmpty })
    }

    func testReadOnlyBackAndResumeForQueueSession() throws {
        let (store, ids, _) = try makeStore()
        try store.startSession(ids: ids, passes: 3)
        try grade(store, 2)
        try store.goBack(subject: .english)
        XCTAssertEqual(store.englishSession?.reviewing, ids[0])
        XCTAssertEqual(store.englishSession?.current, ids[0])
        XCTAssertThrowsError(try store.review(ids[0], grade: 3, now: Date()))
        try store.resumeCurrent(subject: .english)
        XCTAssertNil(store.englishSession?.reviewing)
        XCTAssertEqual(store.englishSession?.current, ids[1])
    }

    func testUndoMasteredWordRestoresQueueAndGrades() throws {
        let (store, ids, _) = try makeStore()
        try store.startSession(ids: [ids[0]], passes: 3)
        try grade(store, 2)
        try grade(store, 3)
        XCTAssertEqual(store.englishSession?.queue, [])
        XCTAssertEqual(store.englishSession?.masteredCount, 1)
        XCTAssertEqual(store.items.first?.reviews.count, 1)
        try store.undoReview(ids[0])
        XCTAssertEqual(store.englishSession?.queue, [ids[0]])
        XCTAssertEqual(store.englishSession?.attemptCount(for: ids[0]), 1)
        XCTAssertEqual(store.englishSession?.requiredAttempts(for: ids[0]), 2)
        XCTAssertEqual(store.englishSession?.streak(for: ids[0]), 0)
        XCTAssertEqual(store.englishSession?.grades?[ids[0].uuidString], [2])
        XCTAssertNil(store.englishSession?.lastGraded)
        XCTAssertEqual(store.englishSession?.history?.last, ids[0])
        XCTAssertTrue(store.englishSession?.shouldUseReverseRecall(for: ids[0]) == true)
        XCTAssertTrue(store.items.first?.reviews.isEmpty == true)
        XCTAssertFalse(try XCTUnwrap(store.englishSession).isReviewingPrevious)
        try grade(store, 3)
        XCTAssertTrue(store.englishSession?.completed == true)
        XCTAssertEqual(store.items.first?.reviews.map(\.grade), [2])
    }

    func testUndoFirstGradeRestoresWordWithoutAttemptState() throws {
        let (store, ids, _) = try makeStore()
        try store.startSession(ids: ids, passes: 3)
        try grade(store, 3)
        XCTAssertEqual(store.englishSession?.queue, [ids[1], ids[2]])
        try store.undoReview(ids[0])
        XCTAssertEqual(store.englishSession?.queue, ids)
        XCTAssertEqual(store.englishSession?.attemptCount(for: ids[0]), 0)
        XCTAssertEqual(store.englishSession?.requiredAttempts(for: ids[0]), 3)
        XCTAssertEqual(store.englishSession?.streak(for: ids[0]), 0)
        XCTAssertNil(store.englishSession?.grades?[ids[0].uuidString])
        XCTAssertEqual(store.englishSession?.history, [ids[0]])
        XCTAssertTrue(store.items.first?.reviews.isEmpty == true)
    }

    func testQueueAndAttemptsPersistAcrossReload() throws {
        let (store, ids, url) = try makeStore()
        try store.startSession(ids: ids, passes: 3)
        try grade(store, 2)
        try grade(store, 3)
        let reloaded = try PracticeStore(url: url)
        XCTAssertEqual(reloaded.englishSession?.queue?.first, ids[2])
        XCTAssertEqual(reloaded.englishSession?.attemptCount(for: ids[0]), 1)
        XCTAssertEqual(reloaded.englishSession?.requiredAttempts(for: ids[0]), 2)
    }

    func testMathSessionsKeepSinglePassBehaviour() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try PracticeStore(url: url)
        let id = try store.capture(title: "题", question: "问", answer: "答", source: nil)
        try store.startSession(ids: [id])
        XCTAssertNil(store.session?.passes)
        XCTAssertNil(store.session?.queue)
        try store.review(id, grade: 3, now: Date())
        XCTAssertEqual(store.items.first?.reviews.count, 1)
        XCTAssertTrue(store.session?.completed == true)
    }
}
