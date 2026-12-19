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

    func testReadingMaterialUsesIowanOldStyle() async throws {
        XCTAssertNotNil(UIFont(name: "Iowan Old Style", size: 12) ?? UIFont(name: "IowanOldStyle-Roman", size: 12))
        let paper = try fixture("03-cet-diagnostic")
        let blocks = EnglishPaperPrint.blocks(paper, answerSpace: false)
        XCTAssertTrue(blocks.contains(where: \.isMaterial))
        let renderer = ExercisePDFRenderer()
        let compiled = try await renderer.compose(title: paper.title, sections: blocks, answers: [])
        XCTAssertTrue(compiled.html.contains("paper-material"))
        _ = try await renderer.export(compiled, header: false, footer: false, style: ExercisePrintStyle())
        let result = try await renderer.web.readerJavaScript("""
            const material=document.querySelector('.paper-material');
            const heading=document.querySelector('.paper-material h3');
            const paragraph=document.querySelector('.paper-material p');
            return {
              material: material ? getComputedStyle(material).fontFamily : '',
              heading: heading ? getComputedStyle(heading).fontFamily : '',
              lineHeight: paragraph ? getComputedStyle(paragraph).lineHeight : '',
              materialCount: document.querySelectorAll('.paper-material').length
            };
            """, world: .page) as? [String: Any]
        let font = try XCTUnwrap(result?["material"] as? String)
        XCTAssertTrue(font.contains("Iowan Old Style"), font)
        XCTAssertTrue(try XCTUnwrap(result?["heading"] as? String).contains("Iowan Old Style"))
        XCTAssertNotEqual(result?["lineHeight"] as? String, "normal")
        XCTAssertEqual(result?["materialCount"] as? Int, blocks.filter(\.isMaterial).count)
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

    func testPrintSelectionFiltersQuestionsMaterialsAndAnswers() throws {
        let paper = try fixture("03-cet-diagnostic")
        let selected = Set(["q05"])
        let blocks = EnglishPaperPrint.blocks(paper, answerSpace: false, selected: selected)
        let text = blocks.map(\.markdown).joined(separator: "\n")
        XCTAssertTrue(text.contains("What was the immediate effect of introducing the software?"))
        XCTAssertFalse(text.contains("Choose the word for blank (1)."))
        XCTAssertFalse(text.contains("Translate the paragraph"))
        XCTAssertFalse(text.contains("Some universities encourage students"))
        XCTAssertEqual(blocks.filter { $0.markdown.contains("When Fast Feedback Falls Short") }.count, 1)
        XCTAssertTrue(blocks.contains { $0.isMaterial && $0.markdown.contains("When Fast Feedback Falls Short") })
        XCTAssertEqual(blocks.filter(\.isMaterial).count, 1)
        XCTAssertFalse(blocks.contains { $0.markdown.contains("When a student council") })
        let noMaterials = EnglishPaperPrint.blocks(paper, answerSpace: false, selected: selected, includeMaterials: false)
        XCTAssertFalse(noMaterials.contains { $0.markdown.contains("When Fast Feedback Falls Short") })
        XCTAssertFalse(noMaterials.contains(where: \.isMaterial))
        let withMeta = EnglishPaperPrint.blocks(paper, answerSpace: false, selected: selected, showMeta: true)
        XCTAssertTrue(withMeta.contains { $0.note == "单选（1 分）" })
        let solutions = EnglishPaperPrint.solutions(paper, selected: selected)
            .map(\.markdown).joined(separator: "\n")
        XCTAssertTrue(solutions.contains("Final submissions contained fewer"))
        XCTAssertFalse(solutions.contains("alternatives to"))
    }

    func testTypedAnswerCardUsesSelectedQuestionsAndKindSpecificEntries() throws {
        let paper = try fixture("03-cet-diagnostic")
        let selected = Set(["q01", "q05", "q10", "q11"])
        let entries = EnglishPaperPrint.answerCard(paper, selected: selected)
        XCTAssertEqual(entries.map(\.label), ["1", "5", "10", "11"])
        XCTAssertEqual(entries[0].kind, "choice")
        XCTAssertEqual(entries[0].options, ["A", "B", "C", "D", "E", "F", "G"])
        XCTAssertEqual(entries[0].section, "Banked Cloze")
        XCTAssertEqual(entries[1].options, ["A", "B", "C", "D"])
        XCTAssertEqual(entries[1].section, "Careful Reading")
        XCTAssertEqual(entries[2].kind, "written")
        XCTAssertEqual(entries[2].lines, 7)
        XCTAssertEqual(entries[2].hint, "翻译（10 分）")
        XCTAssertEqual(entries[3].lines, 14)
        XCTAssertEqual(entries[3].section, "Writing")
        let all = EnglishPaperPrint.answerCard(paper)
        XCTAssertEqual(all.count, paper.questions.count)
        XCTAssertEqual(all.filter { $0.kind == "choice" }.count, 9)
        XCTAssertEqual(all.filter { $0.kind == "written" }.count, 2)
    }

    func testTypedAnswerCardSupportsLongClozeAndFillInBlanks() throws {
        let paper = try fixture("01-nju-a")
        let entries = EnglishPaperPrint.answerCard(paper, selected: Set(["q09", "q21"]))
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].options.count, 12)
        XCTAssertEqual(entries[0].kind, "choice")
        XCTAssertEqual(entries[1].kind, "text")
        XCTAssertEqual(entries[1].lines, 1)
        XCTAssertEqual(entries[1].section, "Blank Filling")
    }

    func testTypedAnswerSheetDoesNotStartANewPageForEachSection() async throws {
        let renderer = ExercisePDFRenderer()
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 600, height: 850))
        let controller = UIViewController()
        window.rootViewController = controller
        controller.view.addSubview(renderer.web)
        window.isHidden = false
        defer { window.isHidden = true }
        let entries = [
            AnswerCardEntry(label: "1", options: ["A", "B", "C", "D"], kind: "choice", section: "Section One"),
            AnswerCardEntry(label: "2", options: ["A", "B"], kind: "choice", section: "Section Two"),
            AnswerCardEntry(label: "3", options: [], kind: "written", lines: 3, section: "Section Three", hint: "写作（10 分）")
        ]
        let paper = try await renderer.compose(title: "答题卡分节", sections: [.init(markdown: "ONLYBODY")], answers: [])
            .withAnswerCard(entries)
        var style = ExercisePrintStyle()
        style.answerSheet = true
        style.answerColumns = 1
        style.sectionBreaks = false
        let flowing = try await renderer.export(paper, header: false, footer: false, style: style)
        style.sectionBreaks = true
        let split = try await renderer.export(paper, header: false, footer: false, style: style)
        let flowingDocument = try XCTUnwrap(PDFDocument(data: flowing))
        let splitDocument = try XCTUnwrap(PDFDocument(data: split))
        XCTAssertEqual(flowingDocument.pageCount, splitDocument.pageCount)
        let text = (0..<splitDocument.pageCount).compactMap { splitDocument.page(at: $0)?.string }.joined()
        XCTAssertTrue(text.contains("Section One"))
        XCTAssertTrue(text.contains("Section Two"))
        XCTAssertTrue(text.contains("Section Three"))
        let dom = try await renderer.web.readerJavaScript("return {bubbles:document.querySelectorAll('.paper-sheet-bubble').length,lines:document.querySelectorAll('.paper-sheet-line').length,headings:document.querySelectorAll('.paper-sheet h2').length}", world: .page) as? [String: Any]
        XCTAssertEqual(dom?["bubbles"] as? Int, 6)
        XCTAssertEqual(dom?["lines"] as? Int, 3)
        XCTAssertEqual(dom?["headings"] as? Int, 3)
    }

    private func fixture(_ name: String) throws -> EnglishPaper {
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "md", subdirectory: "EnglishPractice/exercises"))
        return try EnglishPaperGeneration.validated(String(contentsOf: file, encoding: .utf8))
    }

    func testVisionJoinsWrappedLinesAndKeepsParagraphSpacing() async throws {        let font = UIFont.monospacedSystemFont(ofSize: 40, weight: .regular)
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

    func testTranslationBatchRejectsMergedParagraphs() {
        let items = (0..<3).map { EnglishTranslationParagraph(id: $0, text: "p\($0)") }
        let merged = [EnglishTranslationParagraph(id: 0, text: "p0 p1"),
                      EnglishTranslationParagraph(id: 2, text: "p2")]
        XCTAssertFalse(EnglishTranslationBatch.isComplete(merged, for: items))
    }

    func testTranslationBatchMapsByIDAndFindsMissing() {
        let items = (0..<3).map { EnglishTranslationParagraph(id: $0, text: "p\($0)") }
        let reply = [EnglishTranslationParagraph(id: 2, text: " 译文2 "),
                     EnglishTranslationParagraph(id: 0, text: "译文0"),
                     EnglishTranslationParagraph(id: 1, text: " ")]
        XCTAssertTrue(EnglishTranslationBatch.isComplete(reply, for: items))
        let mapping = EnglishTranslationBatch.mapping(reply)
        XCTAssertEqual(mapping[0], "译文0")
        XCTAssertEqual(mapping[2], "译文2")
        XCTAssertEqual(EnglishTranslationBatch.missing(in: mapping, for: items).map(\.id), [1])
    }

    func testTranslationBatchRejectsDuplicateIDs() {
        let items = (0..<2).map { EnglishTranslationParagraph(id: $0, text: "p\($0)") }
        let reply = [EnglishTranslationParagraph(id: 0, text: "a"),
                     EnglishTranslationParagraph(id: 0, text: "b")]
        XCTAssertFalse(EnglishTranslationBatch.isComplete(reply, for: items))
        XCTAssertTrue(EnglishTranslationBatch.mapping(reply).isEmpty)
    }

    func testTranslationParagraphsNormalizeCRLFAndLoneCR() {
        XCTAssertEqual(EnglishTranslationBatch.paragraphs(from: "a\r\n\r\nb"), ["a", "b"])
        XCTAssertEqual(EnglishTranslationBatch.paragraphs(from: "a\r\rb"), ["a", "b"])
    }

    func testTranslationBatchNormalizesOneBasedIDs() {
        let items = (0..<2).map { EnglishTranslationParagraph(id: $0, text: "p\($0)") }
        let reply = [EnglishTranslationParagraph(id: 1, text: "A"),
                     EnglishTranslationParagraph(id: 2, text: "B")]
        let normalized = EnglishTranslationBatch.normalized(reply, for: items)
        XCTAssertEqual(EnglishTranslationBatch.mapping(normalized), [0: "A", 1: "B"])
    }
}
