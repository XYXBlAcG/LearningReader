import XCTest
import AICore
@testable import PracticeCore
final class PracticeTests:XCTestCase {
    func testVocabularyCannotBeRatedAgainBeforeTomorrowAndKeepsItsOwnSession() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("review.json")
        let store = try PracticeStore(url: url)
        let source = StudySource(courseID: "english", kind: "exercise", path: "lesson.md", anchor: "phrase", courseKey: "english")
        try store.saveRecalls([.init(title: "look after", question: "_____", answer: "look after", source: source)], enroll: true, kind: .vocabulary)
        let word = try XCTUnwrap(store.items.first)
        let math = try store.capture(title: "导数", question: "求导", answer: "导数", source: nil)
        try store.startSession(ids: [math])
        try store.startSession(ids: [word.id])
        let day = Calendar.current.startOfDay(for: .now)
        let now = day.addingTimeInterval(3_600)
        try store.review(word.id, grade: 1, now: now)
        XCTAssertThrowsError(try store.review(word.id, grade: 3, now: now.addingTimeInterval(600)))
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: day))
        XCTAssertEqual(store.items.first?.card.due, tomorrow)
        XCTAssertEqual(store.due(now: now.addingTimeInterval(3_600), subject: .english).count, 0)
        XCTAssertEqual(store.due(now: tomorrow, subject: .english).map(\.id), [word.id])
        let reloaded = try PracticeStore(url: url)
        XCTAssertEqual(reloaded.session?.current, math)
        XCTAssertEqual(reloaded.englishSession?.lastGraded, word.id)
        try reloaded.startSession(ids: [word.id])
        try reloaded.review(word.id, grade: 1, now: tomorrow)
        XCTAssertThrowsError(try reloaded.review(word.id, grade: 3, now: tomorrow.addingTimeInterval(3600)))
        XCTAssertEqual(reloaded.items.first?.reviews.count, 2)
    }

    func testEnglishNextDayFollowsLocalMidnightAcrossDaylightSaving() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let day = try XCTUnwrap(calendar.date(from: .init(year: 2026, month: 3, day: 8)))
        let next = EnglishReviewPolicy.nextDay(after: day, calendar: calendar)
        XCTAssertEqual(calendar.component(.day, from: next), 9)
        XCTAssertEqual(calendar.component(.hour, from: next), 0)
        XCTAssertEqual(next.timeIntervalSince(day), 23 * 3600)
    }
    func testLegacyMixedQueueKeepsCurrentMathItemAndRestoresEnglishSeparately() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("practice.json")
        let store = try PracticeStore(url: url)
        let source = StudySource(courseID: "english", kind: "exercise", path: "lesson.md", anchor: "a")
        try store.saveRecalls([.init(title: "a", question: "_____", answer: "a", source: source)], enroll: true, kind: .vocabulary)
        let english = try XCTUnwrap(store.items.first?.id)
        let math = try store.capture(title: "题", question: "题", answer: "解", source: nil)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        legacy["session"] = ["ids": [math.uuidString, english.uuidString], "position": 0, "revealed": true]
        try JSONSerialization.data(withJSONObject: legacy).write(to: url)
        let reloaded = try PracticeStore(url: url)
        XCTAssertEqual(reloaded.session?.ids, [math])
        XCTAssertEqual(reloaded.session?.revealed, true)
        XCTAssertEqual(reloaded.englishSession?.ids, [english])
        XCTAssertEqual(reloaded.englishSession?.revealed, false)
    }

    func testVocabularySenseKeepsItsReviewAcrossLessons() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try PracticeStore(url: root.appendingPathComponent("practice.json"))
        var source = StudySource(courseID: "course", kind: "exercise", path: "lesson-a.md", anchor: "integrity-honesty", courseKey: "repo:42")
        try store.saveRecalls([.init(title: "integrity", question: "Original sentence", answer: "honesty", source: source)], enroll: true, kind: .vocabulary)
        let id = try XCTUnwrap(store.items.first?.id)
        try store.review(id, grade: 3, now: .now)
        source.path = "lesson-b.md"
        try store.saveRecalls([.init(title: "integrity", question: "Second sentence", answer: "honesty", source: source)], enroll: true, kind: .vocabulary)
        XCTAssertEqual(store.items.map(\.id), [id])
        XCTAssertEqual(store.items.first?.reviews.count, 1)
        XCTAssertEqual(store.items.first?.question, "Second sentence")
    }
    func testInvalidRatingAndCorruptArchiveAreReported() throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:url)}
        let store=try PracticeStore(url:url)
        let id=try store.capture(title:"概念",question:"定义",answer:"释义",source:nil,kind:"knowledge")
        let data=try Data(contentsOf:url)
        XCTAssertThrowsError(try store.review(id,grade:0,now:Date()))
        XCTAssertEqual(try Data(contentsOf:url),data)
        try Data("invalid".utf8).write(to:url)
        XCTAssertThrowsError(try PracticeStore(url:url))
    }
    func testSourceRevisionDoesNotDuplicateUnchangedQuestionAndSummaryUsesActualFeedback() throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:url)}
        let store=try PracticeStore(url:url)
        var source=StudySource(courseID:"course",kind:"exercise",path:"a.md",anchor:"q1",fingerprint:"old")
        let id=try store.capture(title:"题目",question:"求导",answer:"解答",source:source)
        source.fingerprint="new"
        XCTAssertEqual(try store.capture(title:"题目",question:"求导",answer:"解答",source:source),id)
        try store.update(id){$0.scheduled=true}
        let now=Date(timeIntervalSince1970:2_000_000_000)
        XCTAssertEqual(store.due(now:now).count,1)
        try store.review(id,grade:3,now:now)
        XCTAssertTrue(store.summary(now:now).contains("实际复习次数：1"))
        XCTAssertTrue(try XCTUnwrap(store.items.first).card.due>now)
    }
    func testFlagsAndReviewsPersistWithoutDuplicatingQuestions() throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:url)}
        let store=try PracticeStore(url:url)
        let source=StudySource(courseID:"course",kind:"exercise",path:"a.md",anchor:"q1")
        let id=try store.capture(title:"题目",question:"$x^2$",answer:"$2x$",source:source)
        XCTAssertEqual(try store.capture(title:"题目",question:"$x^2$",answer:"$2x$",source:source),id)
        try store.update(id){$0.favorite=true;$0.mistake=true;$0.scheduled=true}
        let before=try XCTUnwrap(store.items.first).card
        try store.review(id,grade:3,now:Date(timeIntervalSince1970:2_000_000_000))
        XCTAssertNotEqual(store.items.first?.card,before)
        try store.undoReview(id)
        XCTAssertEqual(store.items.first?.card,before)
        let restored=try PracticeStore(url:url)
        XCTAssertEqual(restored.items.count,1)
        XCTAssertTrue(try XCTUnwrap(restored.items.first).favorite)
    }
}

extension PracticeTests {
    func testThreeReviewChoicesRetainExistingSchedulerGrades() {
        XCTAssertEqual(ReviewConfidence.allCases.map(\.rawValue),[1,2,3])
        XCTAssertEqual(ReviewConfidence.allCases.map(\.title),["不会","模糊","掌握"])
    }
}

extension PracticeTests {
    func testQuestionNotesPreserveIndependentCollectionAndReviewState() throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:url)}
        let store=try PracticeStore(url:url)
        let id=try store.capture(title:"题",question:"求导",answer:"答案",source:nil)
        try store.update(id){$0.favorite=true;$0.scheduled=true;$0.notes="我的推导 $x^2$"}
        try store.update(id){$0.favorite=false}
        let loaded=try PracticeStore(url:url)
        XCTAssertEqual(loaded.items.count,1)
        XCTAssertTrue(loaded.items[0].scheduled)
        XCTAssertFalse(loaded.items[0].favorite)
        XCTAssertEqual(loaded.items[0].notes,"我的推导 $x^2$")
    }
}
