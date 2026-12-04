import AICore
import XCTest
@testable import PracticeCore

final class VocabularyImportTests: XCTestCase {
    func testRepeatedImportKeepsWordIdentityAndReviewHistory() throws {
        let list = try VocabularyImport(name: "课堂词汇", text: "integrity\t诚信\r\nintegrity\t完整性\r\nIntegrity\t诚信")
        XCTAssertEqual(list.recalls.count, 2)
        let store = try PracticeStore(url: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("practice.json"))
        try store.saveRecalls(list.recalls, enroll: true, kind: .vocabulary)
        let original = try XCTUnwrap(store.items.first)
        try store.review(original.id, grade: 3, now: .now)
        try store.saveRecalls(list.recalls, enroll: true, kind: .vocabulary)
        XCTAssertEqual(store.items.count, 2)
        XCTAssertEqual(store.items.first?.id, original.id)
        XCTAssertEqual(store.items.first?.reviews.count, 1)
    }

    func testInvalidRowReportsOriginalLine() {
        XCTAssertThrowsError(try VocabularyImport(name: "课堂词汇", text: "first\t第一\n\nbroken")) {
            XCTAssertTrue($0.localizedDescription.contains("第 3 行"))
        }
    }

    func testFourChoiceRevealPersistsAcrossLaunchAndClearsAfterGrading() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("practice.json")
        let store = try PracticeStore(url: url)
        let list = try VocabularyImport(name: "课堂词汇", text: "integrity\t诚信\nexcuse\t借口")
        try store.saveRecalls(list.recalls, enroll: true, kind: .vocabulary)
        let ids = store.items.map(\.id)
        try store.startSession(ids: ids, passes: 3)
        try store.revealVocabularyChoice("诚信", for: ids[0])
        let reopened = try PracticeStore(url: url)
        XCTAssertEqual(reopened.englishSession?.choiceMeaning, "诚信")
        XCTAssertEqual(reopened.englishSession?.revealed, true)
        try reopened.review(ids[0], grade: 3, now: .now)
        XCTAssertEqual(reopened.englishSession?.current, ids[1])
        XCTAssertNil(reopened.englishSession?.choiceMeaning)
    }

    func testLookingBackKeepsCurrentChoiceAndReveal() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("practice.json")
        let store = try PracticeStore(url: url)
        let list = try VocabularyImport(name: "课堂词汇", text: "integrity\t诚信\nexcuse\t借口")
        try store.saveRecalls(list.recalls, enroll: true, kind: .vocabulary)
        let ids = store.items.map(\.id)
        try store.startSession(ids: ids, passes: 3)
        try store.review(ids[0], grade: 3, now: .now)
        try store.revealVocabularyChoice("借口", for: ids[1])
        try store.goBack(subject: .english)
        XCTAssertEqual(store.englishSession?.current, ids[0])
        try store.resumeCurrent(subject: .english)
        XCTAssertEqual(store.englishSession?.current, ids[1])
        XCTAssertEqual(store.englishSession?.revealed, true)
        XCTAssertEqual(store.englishSession?.choiceMeaning, "借口")
    }
}
