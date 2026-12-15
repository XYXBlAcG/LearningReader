import XCTest
import AICore
import LearningCore
import PracticeCore
@testable import LearningReader

@MainActor
final class QuestionAssessmentFormTests: XCTestCase {
    private func makeReference() throws -> QuestionAssessmentReference {
        let source = StudySource(courseID: "math", kind: "exercise", path: "连续函数.md", anchor: "one", courseKey: "math")
        return try XCTUnwrap(QuestionAssessmentReference(
            source: source, title: "一致连续", question: "证明 $x^2$ 在 $[0,1]$ 上一致连续。"))
    }

    private func makePreviousAssessment(reference: QuestionAssessmentReference) -> QuestionAssessment {
        var item = QuestionAssessment(reference: reference, mastery: .unable, firstStep: .stuck,
                                      obstacle: .method, date: Date(timeIntervalSince1970: 1_795_000_000))
        item.duration = .over30
        item.evidence = ReviewEvidence(firstStepIndependent: false, hintLevel: 4, resultCorrect: false,
                                       proofComplete: false, minutes: 35, error: "没想到用平方差分解",
                                       answerRevealed: true)
        item.reflection = "全程没有思路，最后看了答案。"
        item.verification = QuestionVerification(
            method: .symbolic, basis: .integrand, verdict: .correct,
            target: "x^2", formula: "x^3/3", variable: "x", checkedInterval: "[0,1]",
            detail: "核验通过", date: Date(timeIntervalSince1970: 1_794_000_000))
        item.updatedAt = Date(timeIntervalSince1970: 1_795_100_000)
        return item
    }

    func testBlankFormStartsEmptyAndMaterializesWithoutPreviousAttemptFields() throws {
        let reference = try makeReference()
        let previous = makePreviousAssessment(reference: reference)
        let form = QuestionAssessmentForm()
        XCTAssertNil(form.mastery)
        XCTAssertNil(form.firstStep)
        XCTAssertNil(form.obstacle)
        XCTAssertNil(form.duration)
        XCTAssertEqual(form.evidence, ReviewEvidence())
        XCTAssertEqual(form.reflection, "")
        XCTAssertNil(form.materialize(editing: nil, reference: reference, verification: nil))

        var newForm = form
        newForm.mastery = .independent
        let item = try XCTUnwrap(newForm.materialize(editing: nil, reference: reference, verification: nil))
        XCTAssertNotEqual(item.id, previous.id)
        XCTAssertEqual(item.reference, reference)
        XCTAssertEqual(item.mastery, .independent)
        XCTAssertNil(item.firstStep)
        XCTAssertNil(item.obstacle)
        XCTAssertNil(item.duration)
        XCTAssertEqual(item.evidence, ReviewEvidence())
        XCTAssertNil(item.reflection)
        XCTAssertNil(item.verification)
        XCTAssertFalse(QuestionAssessmentForm.sameContent(item, previous))
    }

    func testEditingInitializerPreservesAllFields() throws {
        let reference = try makeReference()
        let previous = makePreviousAssessment(reference: reference)
        let form = QuestionAssessmentForm(editing: previous)
        XCTAssertEqual(form.mastery, previous.mastery)
        XCTAssertEqual(form.firstStep, previous.firstStep)
        XCTAssertEqual(form.obstacle, previous.obstacle)
        XCTAssertEqual(form.duration, previous.duration)
        XCTAssertEqual(form.evidence, previous.evidence)
        XCTAssertEqual(form.reflection, previous.reflection)

        let materialized = try XCTUnwrap(form.materialize(
            editing: previous, reference: reference, verification: previous.verification))
        XCTAssertEqual(materialized, previous)
        XCTAssertTrue(QuestionAssessmentForm.sameContent(materialized, previous))
    }

    func testMaterializeTrimsBlankReflectionToNil() throws {
        let reference = try makeReference()
        var form = QuestionAssessmentForm()
        form.mastery = .independent
        form.reflection = "  \n\t "
        let item = try XCTUnwrap(form.materialize(editing: nil, reference: reference, verification: nil))
        XCTAssertNil(item.reflection)

        form.reflection = "  独立完成，注意先验证定义域。  "
        let trimmed = try XCTUnwrap(form.materialize(editing: nil, reference: reference, verification: nil))
        XCTAssertEqual(trimmed.reflection, "独立完成，注意先验证定义域。")
    }

    func testWorkspaceSaveOfNewIndependentAssessmentDoesNotInheritHistoricalFields() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = QuestionAssessmentWorkspace(url: directory.appendingPathComponent("records.json"))
        let reference = try makeReference()
        try workspace.save(makePreviousAssessment(reference: reference))

        var form = QuestionAssessmentForm()
        form.mastery = .independent
        let item = try XCTUnwrap(form.materialize(editing: nil, reference: reference, verification: nil))
        try workspace.save(item)

        let saved = try XCTUnwrap(workspace.latest(for: reference))
        XCTAssertEqual(saved.id, item.id)
        XCTAssertEqual(saved.mastery, .independent)
        XCTAssertNil(saved.firstStep)
        XCTAssertNil(saved.obstacle)
        XCTAssertNil(saved.duration)
        XCTAssertEqual(saved.evidence, ReviewEvidence())
        XCTAssertNil(saved.reflection)
        XCTAssertNil(saved.verification)
        XCTAssertEqual(workspace.archive.attempts(for: reference).count, 2)
    }
}
