import Foundation
import XCTest
@testable import LearningCore

final class EnglishPaperTests: XCTestCase {
    func testStrictSubmitAllRejectsBlankAndShufflesSharedOptionsStably() throws {
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: fixture))
        var attempt = EnglishAttempt(courseKey: "english", paper: paper)
        let questions = paper.questions
        let first = attempt.displayChoices(for: questions[0])
        XCTAssertEqual(first, attempt.displayChoices(for: questions[1]))
        XCTAssertEqual(Set(first.map(\.id)), Set(questions[0].choices.map(\.id)))
        let reopened = try JSONDecoder().decode(EnglishAttempt.self, from: JSONEncoder().encode(attempt))
        XCTAssertEqual(reopened.displayChoices(for: questions[0]), first)
        XCTAssertThrowsError(try attempt.submitAll())
        XCTAssertTrue(attempt.parts.isEmpty)
    }
    func testBalancingChoiceOrderKeepsAnswersAndVariesCorrectPositions() throws {
        let markdown = """
        ```paper
        {"schemaVersion":1,"id":"balanced","revision":1,"title":"Balanced","mode":"exam",
        "sections":[{"id":"single","title":"Choice","items":[
        {"id":"s1","kind":"singleChoice","prompt":"One","points":1,"skills":["reading.main"],"correctChoiceID":"a","explanation":"first is correct.","choices":[
        {"id":"a","label":"A","text":"first"},{"id":"b","label":"B","text":"second"},{"id":"c","label":"C","text":"third"},{"id":"d","label":"D","text":"fourth"}]},
        {"id":"s2","kind":"singleChoice","prompt":"Two","points":1,"skills":["reading.main"],"correctChoiceID":"e","explanation":"alpha is correct.","choices":[
        {"id":"e","label":"A","text":"alpha"},{"id":"f","label":"B","text":"beta"},{"id":"g","label":"C","text":"gamma"},{"id":"h","label":"D","text":"delta"}]},
        {"id":"s3","kind":"singleChoice","prompt":"Three","points":1,"skills":["reading.main"],"correctChoiceID":"i","explanation":"one is correct.","choices":[
        {"id":"i","label":"A","text":"one"},{"id":"j","label":"B","text":"two"},{"id":"k","label":"C","text":"three"},{"id":"l","label":"D","text":"four"}]}]}]}
        ```
        """
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: markdown))
        let balanced = paper.balancingChoiceOrder(seed: "run-1")
        for question in balanced.questions {
            let labels = question.choices.map(\.label)
            XCTAssertEqual(labels, Array(["A", "B", "C", "D"]))
            XCTAssertEqual(Set(question.choices.map(\.id)), Set(question.item.choices?.map(\.id) ?? []))
            XCTAssertNotNil(question.choices.first { $0.id == question.item.correctChoiceID })
        }
        let positions = balanced.questions.compactMap { question in
            question.choices.firstIndex { $0.id == question.item.correctChoiceID }
        }
        XCTAssertNotEqual(Set(positions), [0], "正确项不应总在同一位置")
        XCTAssertEqual(paper.balancingChoiceOrder(seed: "run-1"), balanced, "同一输入与种子的打乱结果应稳定")
    }

    func testExistingSingleChoiceOptionsAreShuffledAtDisplayAndStayStable() throws {
        let markdown = """
        ```paper
        {"schemaVersion":1,"id":"legacy","revision":1,"title":"Legacy","mode":"exam",
        "sections":[{"id":"single","title":"Choice","items":[
        {"id":"q1","kind":"singleChoice","prompt":"One","points":1,"skills":["reading.main"],"correctChoiceID":"a","explanation":"依据句一。","choices":[
        {"id":"a","label":"A","text":"first"},{"id":"b","label":"B","text":"second"},{"id":"c","label":"C","text":"third"},{"id":"d","label":"D","text":"fourth"}]}]}]}
        ```
        """
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: markdown))
        let attempt = EnglishAttempt(courseKey: "course", paper: paper)
        let question = paper.questions[0]
        let shown = attempt.displayChoices(for: question)
        XCTAssertEqual(shown.map(\.label), ["A", "B", "C", "D"])
        XCTAssertEqual(Set(shown.map(\.id)), Set(["a", "b", "c", "d"]))
        XCTAssertNotEqual(shown.map(\.id), ["a", "b", "c", "d"], "已有试卷的选项也应按作答打乱")
        XCTAssertEqual(shown, attempt.displayChoices(for: question), "同一作答内顺序稳定")
        let reopened = try JSONDecoder().decode(EnglishAttempt.self, from: JSONEncoder().encode(attempt))
        XCTAssertEqual(reopened.displayChoices(for: question), shown, "重新打开后顺序不变")
        XCTAssertEqual(attempt.displayChoiceTitle("a", for: question)?.contains("first"), true)
    }

    func testSubmitAllIsAtomicAndPreservesAnEarlierSubmission() throws {
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: fixture))
        var attempt = EnglishAttempt(courseKey: "course", paper: paper)
        let first = Date(timeIntervalSince1970: 5_000)
        try attempt.submit("reading", now: first)
        try attempt.setPages([UUID()], for: "q4")
        let before = attempt
        XCTAssertThrowsError(try attempt.submitAll(now: first.addingTimeInterval(10)))
        XCTAssertEqual(attempt, before)
        try attempt.answer("The library matters.", to: "q4")
        XCTAssertEqual(try attempt.submitAll(now: first.addingTimeInterval(10)), ["q4"])
        XCTAssertEqual(attempt.parts["reading"]?.submittedAt, first)
        XCTAssertTrue(attempt.isComplete)
        XCTAssertEqual(try attempt.submitAll(), [])
    }

    func testReadingBatchUsesOnePassageAndValidatesEachOriginalAnswer() throws {
        let markdown = """
        ```paper
        {"schemaVersion":1,"id":"reading-demo","revision":1,"title":"Reading","mode":"practice",
        "materials":[{"id":"article","markdown":"There is a garden behind the library."}],
        "sections":[{"id":"open","title":"Open questions","materialID":"article","items":[
        {"id":"one","kind":"readingResponse","prompt":"Should the garden expand?","points":2,"skills":["reading.argument"],"rubric":[{"id":"argument","label":"Argument","points":2,"criteria":"A defensible view"}]},
        {"id":"two","kind":"readingResponse","prompt":"Who should care for the garden?","points":2,"skills":["reading.argument"],"rubric":[{"id":"argument","label":"Argument","points":2,"criteria":"A defensible view"}]}
        ]}]}
        ```
        """
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: markdown))
        XCTAssertThrowsError(try EnglishPaper.read(markdown: markdown.replacingOccurrences(of: #""materialID":"article","#, with: "")))
        var attempt = EnglishAttempt(courseKey: "course", paper: paper)
        try attempt.answer("A bigger garden helps students.", to: "one")
        try attempt.answer("Volunteers can help.", to: "two")
        XCTAssertEqual(try attempt.submitAll(), ["one", "two"])
        let batch = try XCTUnwrap(attempt.readingBatch(materialID: "article"))
        let encoded = String(decoding: try JSONEncoder().encode(batch), as: UTF8.self)
        XCTAssertEqual(encoded.components(separatedBy: "There is a garden").count, 2)
        let grade = EnglishGrade(dimensions: [.init(id: "argument", score: 2, quote: "bigger garden", feedback: "用课文论证。")], nextStep: "加一句依据。")
        XCTAssertThrowsError(try batch.validate([.init(questionID: "one", grade: grade), .init(questionID: "two", grade: grade)]))
        XCTAssertThrowsError(try batch.validate([.init(questionID: "one", grade: grade), .init(questionID: "one", grade: grade)]))
        let other = EnglishGrade(dimensions: [.init(id: "argument", score: 1, quote: "Volunteers", feedback: "还可以举例。")], nextStep: "补充理由。")
        let result = try batch.validate([.init(questionID: "one", grade: grade), .init(questionID: "two", grade: other)])
        for value in result { try attempt.record(value.grade, for: value.questionID) }
        XCTAssertEqual(attempt.results.map(\.earned), [2, 1])
        XCTAssertNil(attempt.readingBatch(materialID: "article"))
    }
    func testPersonalSyncMergesDifferentDraftAnswersAndKeepsPhotosLocal() throws {
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: fixture))
        let original = EnglishAttempt(courseKey: "course", paper: paper)
        var phone = original
        var tablet = original
        try phone.answer("p-b", to: "q1")
        try tablet.answer("p-a", to: "q2")
        let photoID = UUID()
        try phone.setPages([photoID], for: "q4")
        var merged = try phone.merging(tablet.syncCopy)
        XCTAssertEqual(merged.responses, ["q1": "p-b", "q2": "p-a"])
        XCTAssertEqual(merged.pageIDs["q4"], [photoID])
        XCTAssertTrue(merged.syncCopy.pageIDs.isEmpty)
        try merged.answer("", to: "q2")
        XCTAssertNil(try merged.merging(tablet.syncCopy).responses["q2"])
    }
    func testRoundTripAndIndependentSectionSubmission() throws {
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: fixture))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = EnglishAttemptStore(directory: folder)
        var attempt = EnglishAttempt(courseKey: "english-course", paper: paper)
        let began = Date(timeIntervalSince1970: 100)
        try attempt.answer("p-b", to: "q1", now: began)
        try attempt.answer("  TRaveled  ", to: "q3", now: began)
        try attempt.visit("q3", now: began)
        try attempt.markGuess("q1", true)
        try attempt.submit("reading", now: began.addingTimeInterval(10))
        XCTAssertThrowsError(try attempt.answer("A", to: "q1"))
        try store.save(attempt)
        let restored = try XCTUnwrap(store.load(attempt.id))
        XCTAssertEqual(restored.responses, attempt.responses)
        XCTAssertEqual(restored.selectedQuestionID, "q3")
        XCTAssertEqual(restored.parts["reading"]?.seconds, 10)
        XCTAssertEqual(restored.results.map(\.status), [.correct, .unanswered, .correct, .draft])
        XCTAssertEqual(restored.results.filter(\.guessed).map(\.questionID), ["q1"])
        XCTAssertFalse(restored.isComplete)
    }

    func testBankReuseIsEnforcedAndChangesDoNotEraseAnotherAnswer() throws {
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: fixture))
        var attempt = EnglishAttempt(courseKey: "course", paper: paper)
        try attempt.answer("p-a", to: "q1")
        XCTAssertThrowsError(try attempt.answer("p-a", to: "q2"))
        try attempt.answer("", to: "q1")
        try attempt.answer("p-a", to: "q2")
        XCTAssertEqual(attempt.responses["q2"], "p-a")
    }

    func testEssayGradeRequiresRealEvidenceAndBoundedDimensions() throws {
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: fixture))
        var attempt = EnglishAttempt(courseKey: "course", paper: paper)
        try attempt.setPages([UUID()], for: "q4")
        XCTAssertThrowsError(try attempt.submit("writing"))
        try attempt.answer("We kept the library open.", to: "q4")
        try attempt.submit("writing")
        XCTAssertEqual(attempt.results.last?.status, .pending)
        let grade = EnglishGrade(dimensions: [.init(id: "task", score: 2, quote: "library open", feedback: "任务完整。")], nextStep: "补足理由。")
        try attempt.record(grade, for: "q4")
        XCTAssertEqual(attempt.results.last?.earned, 2)
        let report = EnglishReport(attempts: [attempt])
        XCTAssertTrue(report.markdown.contains("library open"))
        XCTAssertFalse(report.markdown(includeWritingDetails: false).contains("library open"))
        XCTAssertTrue(report.markdown(includeWritingDetails: false).contains("2 / 2 分"))
        let invalid = EnglishGrade(dimensions: [.init(id: "task", score: 3, quote: "fabricated", feedback: "无依据。")], nextStep: "重写。")
        XCTAssertThrowsError(try attempt.record(invalid, for: "q4"))
    }

    func testGradeRetainsOriginalQuotationAcrossLineWraps() throws {
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: fixture))
        let item = try XCTUnwrap(paper.questions.last?.item)
        let answer = "We kept the library\nopen during the storm."
        let grade = EnglishGrade(dimensions: [.init(id: "task", score: 2, quote: "library open", feedback: "回答清楚。")], nextStep: "补充理由。")
        let validated = try grade.validated(item: item, response: answer)
        XCTAssertEqual(validated.dimensions.first?.quote, "library\nopen")

        let wrong = EnglishGrade(dimensions: [.init(id: "task", score: 2, quote: "library opens", feedback: "回答清楚。")], nextStep: "补充理由。")
        XCTAssertThrowsError(try wrong.validated(item: item, response: answer)) {
            XCTAssertEqual($0 as? EnglishGrade.ValidationIssue, .quote("task"))
        }
    }

    func testPracticeModeAllowsBlankSubmissionAndReopening() throws {
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: fixture))
        var attempt = EnglishAttempt(courseKey: "english", paper: paper)
        XCTAssertEqual(attempt.runMode, .exam)
        attempt.setMode(.practice)
        XCTAssertEqual(attempt.runMode, .practice)
        try attempt.answer("p-b", to: "q1")
        try attempt.submitAll()
        XCTAssertTrue(attempt.isComplete)
        XCTAssertEqual(attempt.results.map(\.status), [.correct, .unanswered, .unanswered, .unanswered])

        let decoded = try JSONDecoder().decode(EnglishAttempt.self, from: JSONEncoder().encode(attempt))
        XCTAssertEqual(decoded.runMode, .practice)
        try attempt.reopen("reading")
        XCTAssertNil(attempt.parts["reading"])
        XCTAssertNil(attempt.responses["q1"])
        XCTAssertEqual(attempt.runMode, .practice)
        XCTAssertTrue(attempt.editable(paper.questions[0]))
    }

    func testResetClearsProgressButKeepsModeAndIdentity() throws {
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: fixture))
        var attempt = EnglishAttempt(courseKey: "english", paper: paper)
        attempt.setMode(.debug)
        let id = attempt.id
        try attempt.answer("p-b", to: "q1")
        try attempt.submit("reading")
        XCTAssertNotNil(attempt.parts["reading"]?.submittedAt)
        attempt.reset()
        XCTAssertEqual(attempt.id, id)
        XCTAssertEqual(attempt.courseKey, "english")
        XCTAssertEqual(attempt.paper, paper)
        XCTAssertEqual(attempt.runMode, .debug)
        XCTAssertTrue(attempt.responses.isEmpty)
        XCTAssertTrue(attempt.parts.isEmpty)
        XCTAssertTrue(attempt.guesses.isEmpty)
        XCTAssertEqual(attempt.selectedQuestionID, paper.questions.first?.id)
        XCTAssertTrue(attempt.editable(paper.questions[0]))
    }

    func testRejectsConflictingKeysAndDoesNotParseNestedExamples() throws {
        XCTAssertThrowsError(try EnglishPaper.read(markdown: fixture.replacingOccurrences(of: #""correctChoiceID":"p-a""#, with: #""correctChoiceID":"p-b""#)))
        XCTAssertThrowsError(try EnglishPaper.read(markdown: fixture + "\n" + fixture))
        XCTAssertNil(try EnglishPaper.read(markdown: "````markdown\n" + fixture + "\n````"))
    }

    func testUntimedPracticeChecksAWholeWordBankAndKeepsOtherQuestionsEditable() throws {
        let document = fixture.replacingOccurrences(of: #""schemaVersion":1"#, with: #""schemaVersion":1,"mode":"practice""#)
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: document))
        let bank = paper.questions[0]
        XCTAssertEqual(paper.mode, .practice)
        XCTAssertEqual(paper.part(for: bank)?.id, paper.part(for: paper.questions[1])?.id)
        var attempt = EnglishAttempt(courseKey: "english", paper: paper)
        try attempt.visit(bank.id)
        try attempt.answer("p-b", to: bank.id)
        XCTAssertTrue(attempt.parts.isEmpty)
        try attempt.answer("p-a", to: paper.questions[1].id)
        let scope = try XCTUnwrap(paper.part(for: bank))
        try attempt.submit(scope.id)
        XCTAssertNil(attempt.parts[scope.id]?.seconds)
        XCTAssertEqual(attempt.results.map(\.status), [.correct, .correct, .draft, .draft])
        XCTAssertTrue(attempt.editable(paper.questions[2]))
        let roundtrip = try JSONDecoder().decode(EnglishAttempt.self, from: JSONEncoder().encode(attempt))
        XCTAssertEqual(try roundtrip.merging(attempt).results, attempt.results)
        XCTAssertFalse(EnglishReport(attempts: [attempt]).markdown.contains(" 秒"))
    }

    private let fixture = #"""
    # Sample

    ```paper
    {"schemaVersion":1,"id":"sample","revision":1,"title":"Sample","materials":[{"id":"text","markdown":"A line with {{q1}} and {{q2}}."}],"sections":[
    {"id":"cloze","title":"Cloze","instructions":"Use each entry once.","materialID":"text","reuseChoices":false,
       "choices":[{"id":"p-a","label":"A","text":"watched"},{"id":"p-b","label":"B","text":"heard"}],"items":[
          {"id":"q1","kind":"bankChoice","prompt":"First blank","correctChoiceID":"p-b","points":1,"skills":["reading.context"],"explanation":"A sound."},
          {"id":"q2","kind":"bankChoice","prompt":"Second blank","correctChoiceID":"p-a","points":1,"skills":["reading.context"],"explanation":"They saw it."}]},
    {"id":"words","title":"Word form","items":[
          {"id":"q3","kind":"textEntry","prompt":"They ____ last week.","accepted":["traveled","travelled"],"ignoreCase":true,"points":1,"skills":["language.word-form"],"explanation":"Past tense."}]},
    {"id":"essay","title":"Writing","items":[
          {"id":"q4","kind":"writing","prompt":"Explain your position.","points":2,"skills":["writing.task"],"rubric":[{"id":"task","label":"Task","points":2,"criteria":"Supports a relevant position."}]}]}
    ],"parts":[{"id":"reading","title":"Reading","sectionIDs":["cloze","words"],"minutes":20},
                {"id":"writing","title":"Writing","sectionIDs":["essay"],"minutes":25}]}
    ```
    """#
}
