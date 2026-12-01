import XCTest
@testable import AICore

final class AssistantHandoffTests: XCTestCase {
    func testBuildsAgentCommandWithQuestionAndAnswer() {
        let command = AssistantHandoff.agentCommand(question: "为什么中值定理要求闭区间连续？", answer: "因为需要函数取得最大最小值。")
        XCTAssertTrue(command.contains("为什么中值定理要求闭区间连续？"))
        XCTAssertTrue(command.contains("因为需要函数取得最大最小值。"))
        XCTAssertTrue(command.contains("整理成一条知序 AI 笔记"))
    }

    func testTruncatesLongAnswersAndKeepsHandoffInstruction() {
        let answer = String(repeating: "推导", count: 1200)
        let command = AssistantHandoff.agentCommand(question: "题目", answer: answer, maximumCharacters: 300)
        XCTAssertLessThan(command.count, answer.count)
        XCTAssertTrue(command.contains("已截断"))
        XCTAssertTrue(command.contains("题目"))
    }

    func testEmptyAnswerProducesNoCommand() {
        XCTAssertEqual(AssistantHandoff.agentCommand(question: "问题", answer: "   "), "")
    }
}
