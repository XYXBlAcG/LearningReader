import Foundation
import XCTest
@testable import LearningCore

final class EnglishQuizReviewTests: XCTestCase {
    func testCourseIndexesReviewWithoutExposingAnswerKeysInSearch() throws {
        let root = try course(with: document())
        defer { try? FileManager.default.removeItem(at: root) }
        let course = try CourseIndexer.build(root: root, configuration: .standard)
        let review = try XCTUnwrap(EnglishQuizReview.catalog(in: course)["exercises/quiz-review/demo.md"])
        XCTAssertEqual(review.entries.map(\.id), ["integrity-honesty"])
        XCTAssertEqual(review.quizzes.first?.paper.contentMode, .practice)
        XCTAssertEqual(review.quizzes.first?.targets["q1"]?.entryID, "integrity-honesty")
        XCTAssertNotNil(course.indices["english-quiz-reviews.json"])
        let search = try XCTUnwrap(course.indices["search-index.json"])
        XCTAssertFalse(String(decoding: search, as: UTF8.self).contains("Private explanation"))
    }

    func testPhraseFillUsesTheLinkedSenseForItsHint() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Examples/EnglishPractice/exercises/quiz-review/beat-the-cheat.md")
        let review = try XCTUnwrap(EnglishQuizReview.read(markdown: String(contentsOf: url, encoding: .utf8)))
        let phrase = try XCTUnwrap(review.entries.first(where: { $0.term == "curb dishonest behavior" }))
        let quizzes = review.quizzes.filter { $0.targets.values.contains { $0.entryID == phrase.id && $0.skill == .phrase } }
        XCTAssertFalse(quizzes.isEmpty)
        for quiz in quizzes {
            let hints = review.phraseHints(for: quiz.paper)
            for (question, target) in quiz.targets where target.entryID == phrase.id && target.skill == .phrase {
                XCTAssertEqual(hints[question], phrase.paraphrase)
            }
            XCTAssertTrue(quiz.targets.filter { $0.value.skill == .meaning }.allSatisfy { hints[$0.key] == nil })
        }
    }

    func testInvalidTargetAndMissingTeacherCoverageAreRejected() throws {
        XCTAssertThrowsError(try EnglishQuizReview.read(markdown: document(target: "unknown"))) {
            XCTAssertTrue($0.localizedDescription.contains("q1"))
        }
        let uncovered = document().replacingOccurrences(of: "\"entries\":[", with: "\"entries\":[{\"id\":\"ethics\",\"term\":\"ethics\",\"kind\":\"word\",\"meaning\":\"伦理\",\"paraphrase\":\"moral principles\",\"example\":\"Ethics matters.\",\"origin\":\"teacher\"},")
        XCTAssertThrowsError(try EnglishQuizReview.read(markdown: uncovered)) {
            XCTAssertTrue($0.localizedDescription.contains("ethics"))
        }
    }

    func testRepeatedSenseKeepsItsIdentityAcrossLessonsButPaperIDsMustBeUnique() throws {
        let root = try course(with: document())
        defer { try? FileManager.default.removeItem(at: root) }
        let second = root.appendingPathComponent("exercises/quiz-review/next.md")
        try document().replacingOccurrences(of: "\"demo\"", with: "\"next\"").write(to: second, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try CourseIndexer.build(root: root, configuration: .standard))
        try document().replacingOccurrences(of: "\"demo\"", with: "\"next\"")
            .replacingOccurrences(of: "demo-a", with: "next-a")
            .write(to: second, atomically: true, encoding: .utf8)
        let reviews = try EnglishQuizReview.catalog(in: CourseIndexer.build(root: root, configuration: .standard))
        XCTAssertEqual(Set(reviews.values.flatMap(\.entries).map(\.id)), ["integrity-honesty"])
    }

    private func document(target: String = "integrity-honesty") -> String {
        """
        # Beat the Cheat

        \u{60}\u{60}\u{60}quiz-review
        {"schemaVersion":1,"id":"demo","title":"Beat the Cheat",
        "entries":[{"id":"integrity-honesty","term":"integrity","kind":"word","meaning":"诚信","paraphrase":"honesty",
        "example":"Academic integrity matters.","origin":"teacher"}],
        "quizzes":[{"paper":{"schemaVersion":1,"id":"demo-a","revision":1,"title":"Quiz A","mode":"practice",
        "sections":[{"id":"word-meaning","title":"Word meaning","items":[{"id":"q1","kind":"textEntry","prompt":"Type the word for honesty.","points":1,
        "skills":["vocabulary.meaning"],"accepted":["integrity"],"explanation":"Private explanation"}]}]},
        "targets":{"q1":{"entryID":"\(target)","skill":"meaning"}}}]}
        \u{60}\u{60}\u{60}
        """
    }

    private func course(with markdown: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("exercises/quiz-review", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "# English".write(to: root.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let manifest = #"{"schemaVersion":1,"title":"English","entry":"README.md","sections":[{"kind":"exercise","title":"Practice","path":"exercises"}],"assets":[]}"#
        try manifest.write(to: root.appendingPathComponent("course.json"), atomically: true, encoding: .utf8)
        try markdown.write(to: folder.appendingPathComponent("demo.md"), atomically: true, encoding: .utf8)
        return root
    }
}

extension EnglishQuizReviewTests {
    func testLegacyClozeFieldsAreIgnoredOnDecode() throws {
        let legacy = document().replacingOccurrences(of: "\"origin\":\"teacher\"",
            with: "\"origin\":\"teacher\",\"cloze\":\"{{answer}} matters.\",\"accepted\":[\"integrity\"]")
        let review = try XCTUnwrap(EnglishQuizReview.read(markdown: legacy))
        XCTAssertEqual(review.entries.first?.example, "Academic integrity matters.")
    }
}
