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
        let compiled = try await renderer.compose([.init(title: question.label, question: question.question, answer: question.answer,
                                                          reason: "复习一致连续", source: nil)], title: "周日自习卷", answers: true)
        let pdf = try await renderer.export(compiled, header: false, footer: false)
        let document = try XCTUnwrap(PDFDocument(data: pdf))
        XCTAssertEqual(compiled.questionCount, 1)
        XCTAssertGreaterThanOrEqual(document.pageCount, 2)
        XCTAssertFalse(try XCTUnwrap(document.page(at: 0)?.string).contains("得证"))
        XCTAssertTrue((1..<document.pageCount).contains { document.page(at: $0)?.string?.contains("得证") == true })
    }

    func testSyncFileIsScopedAndPreservesTwoDeviceAttempts() throws {
        let course = "github:42:main:"
        let source = StudySource(courseID: "phone", kind: "exercise", path: "limits.md", anchor: "study-1", courseKey: course)
        let ref = try XCTUnwrap(QuestionAssessmentReference(source: source, title: "极限", question: "计算极限"))
        let deviceA = QuestionAssessmentArchive(records: [.init(reference: ref, mastery: .developing)])
        let deviceB = QuestionAssessmentArchive(records: [.init(reference: ref, mastery: .independent)])
        let wire = try QuestionAssessmentSyncFile.encode(deviceA.merged(with: deviceB), courseKey: course)
        let restored = try QuestionAssessmentSyncFile.decode(wire, courseKey: course)
        XCTAssertEqual(Set(restored.records.map(\.mastery)), [.developing, .independent])
        XCTAssertThrowsError(try QuestionAssessmentSyncFile.decode(wire, courseKey: "another-course"))
        XCTAssertFalse(String(decoding: wire, as: UTF8.self).contains("计算极限"))
    }
}
