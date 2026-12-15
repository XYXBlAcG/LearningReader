import XCTest
@testable import AICore

final class AIHintTierTests: XCTestCase {
    func testHintTiersHaveDistinctIDsAndTitles() {
        let actions = AIHintTier.allCases.map(\.action)
        XCTAssertEqual(Set(actions.map(\.id)).count, AIHintTier.allCases.count)
        XCTAssertEqual(Set(actions.map(\.title)).count, AIHintTier.allCases.count)
        XCTAssertEqual(actions.map(\.title), ["检查我的思路", "给一点提示", "再提示一步", "帮我起手", "完整讲解"])
    }

    func testHintTierRoundTripsThroughActionCodable() throws {
        for tier in AIHintTier.allCases {
            let data = try JSONEncoder().encode(tier.action)
            let decoded = try JSONDecoder().decode(AISelectionAction.self, from: data)
            XCTAssertEqual(decoded.hintTier, tier)
            XCTAssertEqual(decoded.prompt, tier.prompt)
        }
    }

    func testOnlyCheckTierRequestsTheLearnersThought() {
        XCTAssertTrue(AIHintTier.check.requestsComment)
        XCTAssertTrue(AIHintTier.check.prompt.contains("不要直接写出完整解答"))
        for tier in AIHintTier.allCases where tier != .check {
            XCTAssertFalse(tier.requestsComment)
        }
        XCTAssertTrue(AIHintTier.nudge.prompt.contains("只给一点提示"))
        XCTAssertTrue(AIHintTier.step.prompt.contains("只再提示一步"))
        XCTAssertTrue(AIHintTier.start.prompt.contains("起手式"))
        XCTAssertTrue(AIHintTier.full.prompt.contains("完整讲解"))
        XCTAssertNil(AISelectionAction.explain.hintTier)
    }

    func testHintInstructionMatchesLegacyFormatAndIsLastAfterCitations() {
        for tier in AIHintTier.allCases {
            let instruction = AIContextBuilder.hintInstruction(for: tier)
            XCTAssertEqual(instruction, "\n\n当前提示层级：\(tier.title)。\(tier.prompt)")
            XCTAssertEqual(AIContextBuilder.detectedHintLevel(in: "教学" + instruction), tier)
        }

        let material = AIMaterial(title: "题目", text: "求导", document: "# 定义\n内容")
        let context = AIContextBuilder.build(settings: AISettings(), material: material, action: AIHintTier.step.action,
                                             includeDocument: true, learningMemory: LearningMemory(),
                                             socratic: false, compact: true, hintLevel: .step)
        XCTAssertEqual(context.citations.count, 1)
        let citationInstruction = AICitationBuilder.instruction(context.citations)
        XCTAssertTrue(context.system.contains(citationInstruction))
        XCTAssertTrue(context.system.hasSuffix(AIContextBuilder.hintInstruction(for: .step)))
        XCTAssertEqual(context.system.components(separatedBy: AIHintTier.step.prompt).count - 1, 1)
        XCTAssertEqual(AIContextBuilder.detectedHintLevel(in: context.system), .step)

        let stripped = AIContextBuilder.strippingHintInstruction(from: context.system)
        XCTAssertFalse(stripped.contains("当前提示层级"))
        XCTAssertFalse(stripped.contains(AIHintTier.step.prompt))
        XCTAssertTrue(stripped.contains(citationInstruction))
        XCTAssertEqual(AIContextBuilder.applyingHintLevel(.full, to: context.system),
                       stripped + AIContextBuilder.hintInstruction(for: .full))
        XCTAssertEqual(AIContextBuilder.applyingHintLevel(nil, to: context.system), stripped)
    }

    func testHintActionPromptIsReplacedWhenActionTierIsUsedWithoutExplicitHintLevel() {
        let material = AIMaterial(title: "题目", text: "求导")
        let context = AIContextBuilder.build(settings: AISettings(), material: material,
                                             action: AIHintTier.nudge.action,
                                             includeDocument: false, learningMemory: LearningMemory(),
                                             socratic: false)
        XCTAssertEqual(AIContextBuilder.detectedHintLevel(in: context.system), .nudge)
        XCTAssertEqual(context.system.components(separatedBy: AIHintTier.nudge.prompt).count - 1, 1)
        let upgraded = AIContextBuilder.applyingHintLevel(.full, to: context.system)
        XCTAssertFalse(upgraded.contains(AIHintTier.nudge.prompt))
        XCTAssertTrue(upgraded.contains(AIHintTier.full.prompt))
        XCTAssertEqual(upgraded.components(separatedBy: AIHintTier.full.prompt).count - 1, 1)
    }

    func testStripAndApplyHandleLegacyHintInstructionBeforeCitations() {
        let base = "教学\n\n" + AIHintTier.nudge.prompt + "\n\n末尾说明"
        let citations = "\n\n来源引用：旧引用说明"
        let legacy = base + AIContextBuilder.hintInstruction(for: .nudge) + citations
        XCTAssertEqual(AIContextBuilder.detectedHintLevel(in: legacy), .nudge)
        let stripped = AIContextBuilder.strippingPrompt(AIHintTier.nudge.prompt,
                                                        from: AIContextBuilder.strippingHintInstruction(from: legacy))
        XCTAssertEqual(stripped, "教学\n\n末尾说明\n\n来源引用：旧引用说明")
        XCTAssertFalse(stripped.contains(AIHintTier.nudge.prompt))
        XCTAssertEqual(AIContextBuilder.applyingHintLevel(.full, to: stripped),
                       stripped + AIContextBuilder.hintInstruction(for: .full))
        XCTAssertEqual(AIContextBuilder.detectedHintLevel(in: stripped), nil)
    }
}
