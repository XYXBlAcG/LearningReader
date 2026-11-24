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
        print("Offline integral runtime elapsed \(start.duration(to: .now))")
    }
}

extension IntegralCASTests {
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
