import XCTest
import PDFKit
import UIKit
import LearningCore
import AICore
@testable import LearningReader

@MainActor
final class EnglishPaperIntegrationTests: XCTestCase {
    func testReviewNavigationCarriesItsCourseAfterPickerChanges() {
        let list = EnglishPaperRoute.reviews(courseID: "original")
        let lesson = EnglishPaperRoute.lesson(courseID: "original", path: "exercises/quiz-review/a.md")
        XCTAssertEqual(list.reviewCourseID, "original")
        XCTAssertEqual(lesson.reviewCourseID, "original")
        XCTAssertNotEqual(list, .reviews(courseID: "new-course"))
        XCTAssertNil(EnglishPaperRoute.report().reviewCourseID)
    }
    func testQuizReviewImportBindsToStablePathAndRequiresRevisionForChangedQuiz() throws {
        let root = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "EnglishPractice", withExtension: nil))
        let path = "exercises/quiz-review/beat-the-cheat.md"
        let original = try Data(contentsOf: root.appendingPathComponent(path))
        let course = try CourseIndexer.build(root: root, configuration: .standard)
        let preview = try EnglishQuizImport(data: original, course: course)
        XCTAssertEqual(preview.path, path)
        XCTAssertEqual(preview.previous, original)
        XCTAssertEqual(preview.review.entries.count, 22)
        XCTAssertEqual(preview.review.quizzes.map { $0.paper.questions.count }, [10, 10, 5])
        let text = String(decoding: original, as: UTF8.self)
        let changed = text.replacingOccurrences(of: "What does **plagiarize** mean", with: "How would you paraphrase **plagiarize**")
        XCTAssertThrowsError(try EnglishQuizImport(data: Data(changed.utf8), course: course))
        let revised = changed.replacingOccurrences(of: #""revision": 1"#, with: #""revision": 2"#)
        let replacement = try EnglishQuizImport(data: Data(revised.utf8), course: course)
        XCTAssertEqual(replacement.path, path)
        XCTAssertEqual(replacement.review.entries.map(\.id), preview.review.entries.map(\.id))
    }
    func testGeneratedPaperUsesTheSameCourseIndexAsImportedPapers() throws {
        let testBundle = Bundle(for: Self.self)
        let fixture = try XCTUnwrap(testBundle.url(forResource: "03-cet-diagnostic", withExtension: "md", subdirectory: "EnglishPractice/exercises"))
        let paper = try EnglishPaperGeneration.validated(String(contentsOf: fixture, encoding: .utf8))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let exercise = root.appendingPathComponent("exercises/ai-draft.md")
        try FileManager.default.createDirectory(at: exercise.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = CourseManifest(schemaVersion: 1, title: "英语", entry: "README.md",
            sections: [.init(kind: .exercise, path: "exercises", title: "英语试卷")], assets: [])
        try JSONEncoder().encode(manifest).write(to: root.appendingPathComponent("course.json"))
        try "# 英语\n".write(to: root.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let markdown = try EnglishPaperGeneration.document(paper)
        try markdown.write(to: exercise, atomically: true, encoding: .utf8)
        let index = try CourseIndexer.build(root: root, configuration: .standard)
        XCTAssertNotNil(index.indices["english-papers.json"])
        XCTAssertEqual(try EnglishPaper.catalog(in: index)["exercises/ai-draft.md"], paper)
    }

    func testUntimedPrintKeepsReadingMaterialOnceWithoutSuggestedMinutes() throws {
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "03-cet-diagnostic", withExtension: "md", subdirectory: "EnglishPractice/exercises"))
        let paper = try EnglishPaperGeneration.validated(String(contentsOf: file, encoding: .utf8))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(paper)) as? [String: Any])
        object["mode"] = "practice"
        object["instructions"] = "阅读材料并作答。"
        let data = try JSONSerialization.data(withJSONObject: object)
        let practice = try EnglishPaperGeneration.validated("```paper\n" + String(decoding: data, as: UTF8.self) + "\n```")
        let blocks = EnglishPaperPrint.blocks(practice, answerSpace: true)
        XCTAssertFalse(blocks.contains { $0.markdown.contains("建议用时") })
        XCTAssertEqual(blocks.filter { $0.markdown.contains("Westfield College") }.count, 1)
        XCTAssertEqual(practice.questions.count, paper.questions.count)
    }

    func testBundledPapersAndA4AnswerAppendix() async throws {
        let urls = try XCTUnwrap(Bundle(for: Self.self).urls(forResourcesWithExtension: "md", subdirectory: "EnglishPractice/exercises"))
        let papers = try urls.compactMap { try EnglishPaper.read(markdown: String(contentsOf: $0, encoding: .utf8)) }
        XCTAssertEqual(papers.map { $0.questions.count }.sorted(), [11, 27, 27])
        let paper = try XCTUnwrap(papers.first { $0.id == "cet-diagnostic" })
        let renderer = ExercisePDFRenderer()
        let blocks = EnglishPaperPrint.blocks(paper, answerSpace: true)
        XCTAssertGreaterThanOrEqual(blocks.reduce(0) { $0 + $1.lines }, 20)
        XCTAssertEqual(blocks.count { $0.markdown.contains("Westfield College") }, 1)
        let compiled = try await renderer.compose(title: paper.title, sections: blocks, answers: EnglishPaperPrint.solutions(paper))
        XCTAssertFalse(compiled.html.contains("{{q01}}"))
        var style = ExercisePrintStyle()
        style.answerColumns = 1
        let bytes = try await renderer.export(compiled, style: style)
        let attachment = XCTAttachment(data: bytes, uniformTypeIdentifier: "com.adobe.pdf")
        attachment.name = "English A4 practice and answer appendix"
        attachment.lifetime = .keepAlways
        add(attachment)
        let pdf = try XCTUnwrap(PDFDocument(data: bytes))
        XCTAssertGreaterThan(pdf.pageCount, 2)
        let first = try XCTUnwrap(pdf.page(at: 0))
        XCTAssertEqual(first.bounds(for: .mediaBox).width, 595, accuracy: 2)
        XCTAssertFalse(try XCTUnwrap(first.string).contains("答案与解析"))
        let texts = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }
        XCTAssertTrue(texts.contains { $0.contains("答案与解析") })
        XCTAssertEqual(texts.filter { $0.contains("Westfield College") }.count, 1)
    }

    func testGraderResumesABoundedCorrectionInsteadOfRepeatedlyGrading() async throws {
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "03-cet-diagnostic", withExtension: "md", subdirectory: "EnglishPractice/exercises"))
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: String(contentsOf: file, encoding: .utf8)))
        let item = try XCTUnwrap(paper.questions.first(where: { $0.item.kind.extended })?.item)
        let rubric = try XCTUnwrap(item.rubric)
        let good = EnglishGrade(dimensions: rubric.map { .init(id: $0.id, score: $0.points, quote: nil, feedback: "回应题目。") }, nextStep: "补充一个例子。")
        let bad = EnglishGrade(dimensions: rubric.map { .init(id: $0.id, score: $0.points + 1, quote: nil, feedback: "回应题目。") }, nextStep: "补充一个例子。")
        let badJSON = String(decoding: try JSONEncoder().encode(bad), as: UTF8.self)
        let store = AssistantResumeStore(directory: URL.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let id = UUID()
        var stages: [Bool] = []
        do {
            _ = try await EnglishPaperGrading.validatedGrade(item: item, answer: "Reading takes practice.", id: id, store: store) { correction in
                stages.append(correction != nil)
                if correction != nil { throw URLError(.networkConnectionLost) }
                return badJSON
            }
            XCTFail("Expected interrupted correction")
        } catch { XCTAssertTrue(AIConnectivity.permitsResume(error)) }

        let result = try await EnglishPaperGrading.validatedGrade(item: item, answer: "Reading takes practice.", id: id, store: store) { correction in
            stages.append(correction != nil)
            XCTAssertTrue(correction?.contains(rubric[0].id) == true)
            return String(decoding: try JSONEncoder().encode(good), as: UTF8.self)
        }
        XCTAssertEqual(stages, [false, true, true])
        XCTAssertEqual(result, good)
        let replay = try await EnglishPaperGrading.validatedGrade(item: item, answer: "Reading takes practice.", id: id, store: store) { _ in
            XCTFail("A validated grade must not be generated again")
            return ""
        }
        XCTAssertEqual(replay, good)
    }

    func testReadingBatchCorrectionResumesAndReusesTheValidatedResults() async throws {
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "library-hours", withExtension: "md",
                                                           subdirectory: "EnglishPractice/exercises/reading"))
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: String(contentsOf: file, encoding: .utf8)))
        var attempt = EnglishAttempt(courseKey: "english", paper: paper)
        try attempt.answer("a", to: "q1")
        try attempt.answer("Exam week is cheaper for the college.", to: "q2")
        try attempt.answer("Look at the cost per hour.", to: "q3")
        try attempt.submitAll()
        let batch = try XCTUnwrap(attempt.readingBatch(materialID: "library"))
        let store = AssistantResumeStore(directory: URL.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let id = UUID()
        var calls: [Bool] = []
        do {
            _ = try await EnglishPaperGrading.validatedBatch(batch, id: id, store: store) { correction in
                calls.append(correction != nil)
                if correction != nil { throw URLError(.networkConnectionLost) }
                return #"{"results":[]}"#
            }
            XCTFail("Expected interrupted correction")
        } catch { XCTAssertTrue(AIConnectivity.permitsResume(error)) }

        let grades = batch.responses.map { response in
            EnglishReadingBatch.Result(questionID: response.item.id, grade: .init(
                dimensions: (response.item.rubric ?? []).map { .init(id: $0.id, score: $0.points, quote: nil, feedback: "回应了问题。") },
                nextStep: "补一条课文依据。"))
        }
        let reply = String(decoding: try JSONEncoder().encode(["results": grades]), as: UTF8.self)
        let validated = try await EnglishPaperGrading.validatedBatch(batch, id: id, store: store) { correction in
            calls.append(correction != nil)
            return reply
        }
        XCTAssertEqual(calls, [false, true, true])
        let replay = try await EnglishPaperGrading.validatedBatch(batch, id: id, store: store) { _ in
            XCTFail("A validated reading batch must not generate again")
            return ""
        }
        XCTAssertEqual(replay.map(\.questionID), validated.map(\.questionID))
        for result in replay + validated { try attempt.record(result.grade, for: result.questionID) }
        XCTAssertEqual(attempt.grades["q2"]?.count, 1)
        XCTAssertEqual(attempt.grades["q3"]?.count, 1)
    }

    func testVisionJoinsWrappedLinesAndKeepsParagraphSpacing() async throws {
        let font = UIFont.monospacedSystemFont(ofSize: 40, weight: .regular)
        let rows: [(CGFloat, CGFloat, String)] = [
            (60, 30, "The library is open today."),
            (30, 90, "Students can find a quiet desk."),
            (30, 150, "They can borrow useful books."),
            (65, 210, "Our class will visit next week."),
            (30, 270, "We will meet at the entrance."),
            (30, 395, "Bring your student card."),
            (30, 455, "The doors open at nine.")
        ]
        let media = UIGraphicsImageRenderer(size: CGSize(width: 1000, height: 560)).image { context in
            UIColor.white.setFill()
            context.cgContext.fill(CGRect(x: 0, y: 0, width: 1000, height: 560))
            for (x, y, text) in rows {
                (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: font, .foregroundColor: UIColor.black])
            }
        }
        let image = try AIImageProcessor.encode(media)
        let transcript = try await EnglishPhotoRecognition.recognize(image.data)
        XCTAssertEqual(transcript.text, "The library is open today. Students can find a quiet desk. They can borrow useful books.\n\nOur class will visit next week. We will meet at the entrance.\n\nBring your student card. The doors open at nine.")
    }

    func testVisionTranscribesEnglishAndPhotoSurvivesReopen() async throws {
        let media = UIGraphicsImageRenderer(size: CGSize(width: 1000, height: 200)).image { context in
            UIColor.white.setFill()
            context.cgContext.fill(CGRect(x: 0, y: 0, width: 1000, height: 200))
            ("The library opens today." as NSString).draw(at: CGPoint(x: 30, y: 30), withAttributes: [
                .font: UIFont.systemFont(ofSize: 58), .foregroundColor: UIColor.black
            ])
        }
        let image = try AIImageProcessor.encode(media)
        let transcript = try await EnglishPhotoRecognition.recognize(image.data)
        XCTAssertTrue(transcript.text.contains("The library opens today"), transcript.text)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let workspace = EnglishPaperWorkspace(directory: folder)
        let urls = try XCTUnwrap(Bundle(for: Self.self).urls(forResourcesWithExtension: "md", subdirectory: "EnglishPractice/exercises"))
        let file = try XCTUnwrap(urls.first { $0.lastPathComponent == "03-cet-diagnostic.md" })
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: String(contentsOf: file, encoding: .utf8)))
        let id = try workspace.open(paper, courseKey: "demo", fresh: true, onPaper: true)
        let photoID = try workspace.attach(image, to: "q11", attemptID: id)
        var page = try workspace.page(photoID, in: id)
        page.transcript = transcript.text
        try workspace.save(page, in: id)
        let reopened = EnglishPaperWorkspace(directory: folder)
        XCTAssertEqual(reopened.attempt(id)?.pageIDs["q11"], [photoID])
        XCTAssertEqual(try reopened.page(photoID, in: id).transcript, transcript.text)
    }
}
