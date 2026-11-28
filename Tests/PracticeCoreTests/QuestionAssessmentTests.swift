import XCTest
import AICore
@testable import PracticeCore

final class QuestionAssessmentTests: XCTestCase {
    func testReflectionPersistsSearchesAndClearsLastMatchAfterDeletion() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("records.json")
        let source = StudySource(courseID: "calculus", kind: "exercise", path: "A.md", anchor: "a")
        let reference = try XCTUnwrap(QuestionAssessmentReference(source: source, title: "积分", question: "题干"))
        let store = try QuestionAssessmentStore(url: url)
        var attempt = QuestionAssessment(reference: reference, mastery: .developing)
        attempt.reflection = "换元时漏掉了新变量的取值范围。"
        try store.save(attempt)
        let reopened = try QuestionAssessmentStore(url: url)
        XCTAssertEqual(reopened.archive.attempts(for: reference).first?.reflection, attempt.reflection)
        XCTAssertEqual(reopened.archive.matching(query: "取值范围").map(\.id), [attempt.id])
        let revision = try XCTUnwrap(QuestionAssessmentReference(source: source, title: "积分", question: "新版题干"))
        XCTAssertTrue(reopened.archive.attempts(for: revision).isEmpty)
        try reopened.delete(attempt.id)
        XCTAssertTrue(reopened.archive.attempts(for: reference).isEmpty)
    }

    func testAttemptsAreIndependentOfPracticeAndSurviveReopen() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("assessments.json")
        let practice = try PracticeStore(url: root.appendingPathComponent("practice.json"))
        let store = try QuestionAssessmentStore(url: url)
        let source = StudySource(courseID: "phone", kind: "exercise", path: "Limits.md", anchor: "study-1", courseKey: "github:1")
        let reference = try XCTUnwrap(QuestionAssessmentReference(source: source, title: "第一题", question: "原题"))
        let first = QuestionAssessment(reference: reference, mastery: .developing, firstStep: .independent, obstacle: .method)
        try store.save(first)
        try store.save(QuestionAssessment(reference: reference, mastery: .independent))
        let renamedDevice = StudySource(courseID: "ipad", kind: "exercise", path: "Limits.md", anchor: "study-1", courseKey: "github:1")
        let reopened = try QuestionAssessmentStore(url: url)
        XCTAssertEqual(reopened.attempts(for: try XCTUnwrap(QuestionAssessmentReference(source: renamedDevice, title: "改名", question: "原题"))).count, 2)
        XCTAssertTrue(reopened.attempts(for: try XCTUnwrap(QuestionAssessmentReference(source: source, title: "第一题", question: "新版题干"))).isEmpty)
        XCTAssertTrue(practice.items.isEmpty)
        XCTAssertEqual(reopened.archive.records.first { $0.id == first.id }?.firstStep, .independent)
    }

    func testMergeRetainsNewAttemptsAndDoesNotReviveDeletion() throws {
        let ref = try XCTUnwrap(QuestionAssessmentReference(source: .init(courseID: "course", kind: "exercise", path: "A.md", anchor: "one"), title: "第一题", question: "原题"))
        let date = Date(timeIntervalSince1970: 100)
        let old = QuestionAssessment(reference: ref, mastery: .developing, date: date)
        let second = QuestionAssessment(reference: ref, mastery: .independent, date: date)
        let local = QuestionAssessmentArchive(records: [second], deleted: [old.id: .init(courseKey: ref.courseKey, date: date.addingTimeInterval(3))])
        XCTAssertEqual(try local.merged(with: .init(records: [old])).records.map(\.id), [second.id])
        var edited = old
        edited.updatedAt = date.addingTimeInterval(5)
        XCTAssertEqual(Set(try local.merged(with: .init(records: [edited])).records.map(\.id)), [old.id, second.id])
        XCTAssertThrowsError(try local.merged(with: .init(records: [old, old])))
    }

    func testQueryFiltersByCourseDateAndMasteryBeforePagination() throws {
        let source = StudySource(courseID: "phone", kind: "exercise", path: "Limits.md", anchor: "one", courseKey: "course")
        let ref = try XCTUnwrap(QuestionAssessmentReference(source: source, title: "一致连续", question: "题干"))
        let date = Date(timeIntervalSince1970: 100)
        let item = QuestionAssessment(reference: ref, mastery: .developing, date: date)
        let archive = QuestionAssessmentArchive(records: [item, QuestionAssessment(reference: ref, mastery: .independent, date: date)])
        XCTAssertEqual(archive.matching(courseKey: "course", query: "连续", since: date, mastery: .developing).map(\.id), [item.id])
        XCTAssertTrue(archive.matching(courseKey: "other").isEmpty)
        XCTAssertTrue(archive.matching(since: date.addingTimeInterval(1)).isEmpty)
    }
}
