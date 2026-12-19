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

    func testQuickQuestionNumbersComeFromReliableExerciseStructure() {
        let review = """
        # 每日复盘
        ## 1. 第一题
        ## 2. 第二题
        ## 3.（第 3 题已掌握，跳过）
        ## 4. 第四题
        """
        XCTAssertEqual(AIQuickQuestions.questionNumbers(in: review, title: "每日复盘"), [1, 2, 3, 4])

        let sectioned = """
        # 自检
        ## 题目
        1. 第一题
        2. 第二题
        ## 参考答案
        1. 第一题答案
        2. 第二题答案
        ## 知识连接
        3. 不是题目
        """
        XCTAssertEqual(AIQuickQuestions.questionNumbers(in: sectioned, title: "线性回归自检"), [1, 2])

        let notes = """
        # 导数笔记
        ## 1. 定义
        ## 2. 求导法则
        ## 3. 例题
        """
        XCTAssertEqual(AIQuickQuestions.questionNumbers(in: notes, title: "导数笔记"), [])
    }

    func testQuickQuestionNumbersFallBackForRepeatedOrExplicitHeadings() {
        let repeated = """
        # 每日练习
        ## 微积分
        ### 题目
        1. 第一题
        2. 第二题
        ## 线性代数
        ### 题目
        1. 第一题
        2. 第二题
        """
        XCTAssertEqual(AIQuickQuestions.questionNumbers(in: repeated, title: "每日练习"), [])

        let explicit = """
        # 专题测验
        ## 第 2 题
        题干
        ## 第 4 题
        题干
        """
        XCTAssertEqual(AIQuickQuestions.questionNumbers(in: explicit, title: "专题"), [2, 4])
    }

    func testQuickQuestionSuggestionsPointAtSelectedNumber() {
        let section = AIQuickQuestions.suggestions(questionNumbers: [1, 2, 3], selected: nil)
        XCTAssertTrue(section.contains { $0.contains("这一节") })
        XCTAssertFalse(section.contains { $0.contains("这道题") })
        let selected = AIQuickQuestions.suggestions(questionNumbers: [1, 2, 3], selected: 2)
        XCTAssertEqual(selected.count, 4)
        XCTAssertTrue(selected.allSatisfy { $0.contains("第 2 题") })
        let ordinary = AIQuickQuestions.suggestions(questionNumbers: [], selected: nil)
        XCTAssertTrue(ordinary.contains("这道题应该从哪里开始？"))
    }
}
