import XCTest
import AICore
import PracticeCore
@testable import LearningReader

@MainActor
final class IntegralCASTests: XCTestCase {
    func testBundledSymPyComputesWithoutRemoteRequests() async throws {
        let engine = IntegralCAS()
        let start = ContinuousClock.now
        for (candidate, status) in [(#"\frac{3}{2}\ln(x^2)+e^x+C"#, "correct"),
                                    (#"3\ln x+e^x+C"#, "domainMismatch"),
                                    (#"2\ln|x|+e^x+C"#, "derivativeMismatch")] {
            let data = try await engine.run(["target": #"\frac{3}{x}+e^x"#, "candidate": candidate, "variable": "x"])
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(object["status"] as? String, status, String(decoding: data, as: UTF8.self))
        }
        let ratio = #"\frac{x+\sqrt{x^2+x+1}-1}{x+\sqrt{x^2+x+1}+1}"#
        let data = try await engine.run(["target": #"\frac{1}{x\sqrt{x^2+x+1}}"#,
                                         "candidate": #"\ln("# + ratio + ")", "variable": "x"])
        let result = try JSONDecoder().decode(IntegralSymbolicResult.self, from: data)
        XCTAssertEqual(result.status, .domainMismatch)
        XCTAssertEqual(result.verified, #"\left(0, \infty\right)"#)
        XCTAssertEqual(result.missing, #"\left(-\infty, 0\right)"#)
        let solved = try await engine.run(["operation": "integrate", "target": "2*x", "variable": "x"])
        let output = try XCTUnwrap(JSONSerialization.jsonObject(with: solved) as? [String: Any])
        XCTAssertEqual(output["formula"] as? String, "x^{2}")
        print("Offline integral runtime elapsed \(start.duration(to: .now))")
    }
}

extension IntegralCASTests {
    func testRecognitionSeparatesMissingContentFromMalformedJSON() throws {
        let fenced = """
        ```json
        {"candidates":["$x^2+C$","x^2+C","t^2+C"]}
        ```
        """
        XCTAssertEqual(try IntegralVerificationAI.recognizedFormulas(fenced), ["x^2+C", "t^2+C"])
        XCTAssertThrowsError(try IntegralVerificationAI.recognizedFormulas(#"{"candidates":[]}"#)) {
            XCTAssertEqual($0 as? IntegralVerificationAI.ReplyError, .noFormula)
        }
        XCTAssertThrowsError(try IntegralVerificationAI.recognizedFormulas(#"{"candidates":["\frac{1}{x}"]}"#)) {
            XCTAssertEqual($0 as? IntegralVerificationAI.ReplyError, .format)
        }
    }

    func testIntegralDraftRestoresIndependentSubproblemsAndKeepsPreviousRevision() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = StudySource(courseID: "test", kind: "exercise", path: "练习.md", anchor: "2", courseKey: "test")
        let stem = #"求 $\int x\,dx$ 与 $\int t\,dt$。"#
        let reference = try XCTUnwrap(QuestionAssessmentReference(source: source, title: "第 2 题", question: stem))
        let context = IntegralQuestionContext(title: reference.title, stem: stem, referenceAnswer: "", assessment: reference)
        let workspace = IntegralVerificationWorkspace(directory: directory)
        let id = workspace.open(context)
        workspace.select(0, in: id)
        workspace.update(id) { $0.input.candidate = "x^2/2" }
        workspace.select(1, in: id)
        workspace.update(id) { $0.input.candidate = "t^2/2+C" }
        let restored = IntegralVerificationWorkspace(directory: directory)
        XCTAssertEqual(restored.open(context), id)
        XCTAssertEqual(restored.drafts[id]?.entry.input.candidate, "t^2/2+C")
        restored.select(0, in: id)
        XCTAssertEqual(restored.drafts[id]?.entry.input.candidate, "x^2/2")
        let updated = IntegralQuestionContext(title: reference.title, stem: stem + "写出过程。", referenceAnswer: "", assessment: reference)
        let updatedID = restored.open(updated)
        XCTAssertNotEqual(updatedID, id)
        XCTAssertEqual(restored.previousDraft(for: updatedID)?.id, id)
    }

    func testLateRecognitionRetainsCandidatesWithoutRestoringClearedAnswer() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = IntegralVerificationWorkspace(directory: directory)
        let id = workspace.open(.init(title: "练习", stem: #"求 $\int x\,dx$。"#, referenceAnswer: "", assessment: nil))
        let revision = try XCTUnwrap(workspace.drafts[id]?.entry.inputRevision)
        workspace.update(id) { $0.input.candidate = "x^2" }
        workspace.update(id) { $0.input.candidate = "" }
        workspace.update(id) { $0.addTranscription(["x^2/2+C"], run: UUID(), revision: revision) }
        XCTAssertEqual(workspace.drafts[id]?.entry.input.candidate, "")
        XCTAssertEqual(workspace.drafts[id]?.entry.candidates, ["x^2/2+C"])
    }

    func testDifferentialInsideFractionAndRomanDifferential() {
        let context = IntegralQuestionContext(title: "第 2 题",
            stem: #"求 $\int\frac{dx}{x\sqrt{x^2+x+1}}$、$\int\frac{t^2\,\mathrm{d}t}{1+t^2}$ 和 $\int_0^1 \frac{dx}{1+x}$。"#,
            referenceAnswer: "", assessment: nil)
        XCTAssertEqual(context.problems.map(\.integrand), [#"\frac{1}{x\sqrt{x^2+x+1}}"#, #"\frac{t^2}{1+t^2}"#])
        XCTAssertEqual(context.problems.map(\.variable), ["x", "t"])
        let pasted = IntegralVerificationInput(target: #"\int\frac{dx}{x\sqrt{x^2+x+1}}"#, candidate: "x",
                                                variable: "x", interval: "", mode: .integrand)
        XCTAssertEqual(pasted.normalized.target, context.problems.first?.integrand)
    }

    func testCourseProblemExtractionRequiresExplicitSelectionForSeveralIntegrals() {
        let context = IntegralQuestionContext(title: "求下面的不定积分",
            stem: #"求 $\int \frac{3}{x}\,dx$（$x>0$）和 $\int t^2\,dt$。另求 $\int_0^1 x\,dx$。"#,
            referenceAnswer: #"答案 $G(x)=3\ln(x)+C$。"#, assessment: nil)
        XCTAssertEqual(context.problems.map(\.variable), ["x", "t"])
        XCTAssertEqual(context.problems.first?.interval, #"(0,\infty)"#)
        XCTAssertEqual(context.referenceCandidates, [#"3\ln(x)+C"#])
        XCTAssertEqual(IntegralQuestionContext.clean(#"$F(x)=x^2+C$"#), "x^2+C")
        XCTAssertEqual(IntegralQuestionContext.clean("$x$ + $y$"), "x$ + $y")
    }
}


extension IntegralCASTests {
    func testAttachedVerificationRoundTripsWithoutChangingSelfAssessment() throws {
        let source = StudySource(courseID: "local", kind: "exercise", path: "斜率.md", anchor: "2", courseKey: "local:local")
        let reference = try XCTUnwrap(QuestionAssessmentReference(source: source, title: "第 2 题", question: "求不定积分"))
        var assessment = QuestionAssessment(reference: reference, mastery: .developing)
        assessment.verification = .init(method: .symbolic, basis: .integrand, verdict: .domainMismatch,
                                        target: "1/x", formula: #"\ln(x)"#, variable: "x", checkedInterval: "", detail: "漏掉负半轴")
        let archive = QuestionAssessmentArchive(records: [assessment])
        let data = try QuestionAssessmentSyncFile.encode(archive, courseKey: reference.courseKey)
        let restored = try QuestionAssessmentSyncFile.decode(data, courseKey: reference.courseKey)
        XCTAssertEqual(restored.records.first?.verification, assessment.verification)
        XCTAssertEqual(restored.records.first?.mastery, .developing)
        XCTAssertNil(restored.records.first?.evidence.resultCorrect)
    }
}
