import XCTest
import PDFKit
import AICore
import PracticeCore
@testable import LearningReader

@MainActor
final class WeeklyPracticeIntegrationTests: XCTestCase {
    func testCourseQuestionsComposeAPrintablePaperWithSeparateAnswers() async throws {
        let renderer = ExercisePDFRenderer()
        let source = #"""
        # 一致连续练习

        ## 题目

        ### 第 1 题

        证明 $f(x)=x^2$ 在 $[0,1]$ 上一致连续。

        ## 参考答案

        ### 第 1 题

        利用 $|x^2-y^2|\leq 2|x-y|$ 得证。
        """#
        let items = try await renderer.questions(in: source)
        let question = try XCTUnwrap(items.first)
        XCTAssertEqual(items.count, 1)
        XCTAssertTrue(question.answer.contains("得证"))
        XCTAssertFalse(question.question.contains("得证"))
        let basis = WeeklyPracticeQuestion(title: question.label, question: question.question, answer: question.answer,
                                           reason: "复习一致连续", source: nil)
        let plan = try WeeklyPracticePlan(count: 3, bases: [basis])
        let variant = try plan.accept(.init(slotID: plan.slots[0].id, skill: "一致连续与复合",
            change: "改用奇偶对称的分段函数", question: "证明 $f(x)=|x|$ 在整个实数轴上一致连续。",
            answer: "由反三角不等式，有 $|f(x)-f(y)|\\leq|x-y|$，因此一致连续。",
            check: "取 $\\delta=\\varepsilon$ 检验定义。"), excluding: [])
        let compiled = try await renderer.compose([variant], title: "每周自习卷", answers: true)
        let pdf = try await renderer.export(compiled, header: false, footer: false)
        let document = try XCTUnwrap(PDFDocument(data: pdf))
        XCTAssertEqual(compiled.questionCount, 1)
        XCTAssertGreaterThanOrEqual(document.pageCount, 2)
        let first = try XCTUnwrap(document.page(at: 0)?.string).precomposedStringWithCompatibilityMapping
        XCTAssertTrue(first.contains("实数轴"))
        XCTAssertFalse(first.contains("不等式"))
        let appendix = (1..<document.pageCount).compactMap { document.page(at: $0)?.string }
            .joined(separator: "\n").precomposedStringWithCompatibilityMapping
        XCTAssertTrue(appendix.contains("不等式"), appendix)
        XCTAssertTrue(appendix.contains("检验"), appendix)
    }

    func testSyncFileIsScopedAndPreservesTwoDeviceAttempts() throws {
        let course = "github:42:main:"
        let source = StudySource(courseID: "phone", kind: "exercise", path: "limits.md", anchor: "study-1", courseKey: course)
        let ref = try XCTUnwrap(QuestionAssessmentReference(source: source, title: "极限", question: "计算极限"))
        var attempt = QuestionAssessment(reference: ref, mastery: .developing)
        attempt.reflection = "先找到等价无穷小，再检查误差阶数。"
        let deviceA = QuestionAssessmentArchive(records: [attempt])
        let deviceB = QuestionAssessmentArchive(records: [.init(reference: ref, mastery: .independent)])
        let wire = try QuestionAssessmentSyncFile.encode(deviceA.merged(with: deviceB), courseKey: course)
        let restored = try QuestionAssessmentSyncFile.decode(wire, courseKey: course)
        XCTAssertEqual(Set(restored.records.map(\.mastery)), [.developing, .independent])
        XCTAssertEqual(restored.records.first { $0.id == attempt.id }?.reflection, attempt.reflection)
        XCTAssertThrowsError(try QuestionAssessmentSyncFile.decode(wire, courseKey: "another-course"))
        XCTAssertFalse(String(decoding: wire, as: UTF8.self).contains("计算极限"))
    }

    func testReaderStatusMatchesTheSavedQuestionVersion() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = QuestionAssessmentWorkspace(url: directory.appendingPathComponent("records.json"))
        let source = StudySource(courseID: "course", kind: "exercise", path: "A.md", anchor: "one", courseKey: "github:1")
        let reference = try XCTUnwrap(QuestionAssessmentReference(source: source, title: "极限", question: "原题"))
        let item = QuestionAssessment(reference: reference, mastery: .developing)
        try workspace.save(item)
        let questions = [
            ReaderAssessmentQuery(id: "saved", label: "极限", request: "原题", anchor: "one"),
            ReaderAssessmentQuery(id: "changed", label: "极限", request: "新版题干", anchor: "one")
        ]
        XCTAssertEqual(workspace.states(courseID: "course", courseKey: "github:1", path: "A.md", questions: questions),
                       ["saved": "部分掌握"])
        try workspace.delete(item.id)
        XCTAssertTrue(workspace.states(courseID: "course", courseKey: "github:1", path: "A.md", questions: questions).isEmpty)
    }
}
