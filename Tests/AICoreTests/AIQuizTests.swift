import XCTest
@testable import AICore

final class AIQuizTests: XCTestCase {
    func testSeparatesQuestionsFromStreamingAndCompletedProse() {
        let raw = """
        试试看。
        ```zhixu-quiz
        {"questions":[{"stem":"$x^2$ 的导数是？","options":["$2x$","$x$"],"correct":[0],"explanation":"使用幂函数求导法则。"}]}
        ```
        """
        XCTAssertEqual(AIQuiz.parse(raw, complete: false).body, "试试看。")
        XCTAssertNil(AIQuiz.parse(raw, complete: false).quiz)
        let result = AIQuiz.parse(raw, complete: true)
        XCTAssertEqual(result.quiz?.questions.first?.correct, [0])
        XCTAssertEqual(result.quiz?.questions.first?.stem, "$x^2$ 的导数是？")
        XCTAssertFalse(result.invalid)
    }

    func testInvalidAnswerAndIncompletePayloadAreRecognized() {
        let raw = """
        ```zhixu-quiz
        {"questions":[{"stem":"Q","options":["A","B"],"correct":[3],"explanation":"解析"}]}
        ```
        """
        XCTAssertTrue(AIQuiz.parse(raw, complete: true).invalid)
        XCTAssertTrue(AIQuiz.parse(String(raw.dropLast(3)), complete: true).invalid)
        XCTAssertFalse(AIQuiz.parse("A. 普通 Markdown", complete: true).invalid)
    }
}
