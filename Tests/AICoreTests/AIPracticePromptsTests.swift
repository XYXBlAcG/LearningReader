import XCTest
@testable import AICore

final class AIPracticePromptsTests: XCTestCase {
    func testChoiceReviewListsWrongQuestionsAndSelectedAnswers() {
        let prompt = AIPracticePrompts.choiceReview(
            title: "习概练习",
            total: 5,
            items: [ChoiceReviewItem(request: "第一题题干", selected: ["A"], correct: ["D"], attempts: 2)]
        )
        XCTAssertTrue(prompt.contains("习概练习"))
        XCTAssertTrue(prompt.contains("共 5 题"))
        XCTAssertTrue(prompt.contains("第一题题干"))
        XCTAssertTrue(prompt.contains("我选了 A"))
        XCTAssertTrue(prompt.contains("正确答案是 D"))
        XCTAssertTrue(prompt.contains("变式题"))
    }

    func testChoiceReviewHandlesAllCorrect() {
        let prompt = AIPracticePrompts.choiceReview(title: "练习", total: 5, items: [])
        XCTAssertTrue(prompt.contains("全对"))
        XCTAssertTrue(prompt.contains("变式题"))
    }

    func testPracticeRequestAsksForQuestionsWithoutAnswers() {
        XCTAssertTrue(AIPracticePrompts.practiceQuestions.contains("两道"))
        XCTAssertTrue(AIPracticePrompts.practiceQuestions.contains("先只给题目和选项"))
    }
}
