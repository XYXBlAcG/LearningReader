import Foundation

public enum AIHintTier: String, CaseIterable, Codable, Identifiable, Sendable {
    case check, nudge, step, start, full

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .check: return "检查我的思路"
        case .nudge: return "给一点提示"
        case .step: return "再提示一步"
        case .start: return "帮我起手"
        case .full: return "完整讲解"
        }
    }

    public var prompt: String {
        switch self {
        case .check:
            return "只检查学习者提供的思路是否正确：指出成立的部分、第一个错误或缺口，并给出最小修正建议；不要直接写出完整解答或最终答案。如果学习者没有提供思路，先请对方简要写出目前的想法。"
        case .nudge:
            return "只给一点提示：指出题目或材料中值得关注的条件、关键观察或可尝试的方向，不给出具体步骤、完整推导或最终答案。"
        case .step:
            return "只再提示一步：在已有讨论基础上指出下一步可使用的定理、方法或关键构造及其适用理由，只推进一小步，不给出完整解答或全部后续步骤。"
        case .start:
            return "只给出起手式：写出第一步关键构造或第一个关键等式，并说明为什么从这里开始；不要展开后续推导或给出最终答案。"
        case .full:
            return "请完整讲解这道题或这段材料：说明它在解决什么问题、为什么这样做，以及怎样一步步完成，包含必要推导、结论和易错点。"
        }
    }

    public var requestsComment: Bool { self == .check }

    public var action: AISelectionAction {
        AISelectionAction(id: id(for: self), title: title, prompt: prompt, enabled: true)
    }

    private func id(for tier: AIHintTier) -> UUID {
        switch tier {
        case .check: return UUID(uuidString: "B5A87E9B-305D-4E48-9241-7B47B4D8EA11")!
        case .nudge: return UUID(uuidString: "B5A87E9B-305D-4E48-9241-7B47B4D8EA12")!
        case .step: return UUID(uuidString: "B5A87E9B-305D-4E48-9241-7B47B4D8EA13")!
        case .start: return UUID(uuidString: "B5A87E9B-305D-4E48-9241-7B47B4D8EA14")!
        case .full: return UUID(uuidString: "B5A87E9B-305D-4E48-9241-7B47B4D8EA15")!
        }
    }

    public init?(actionID: UUID) {
        guard let tier = Self.allCases.first(where: { $0.action.id == actionID }) else { return nil }
        self = tier
    }
}

public struct AISelectionAction: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var prompt: String
    public var enabled: Bool
    public init(id: UUID = UUID(), title: String = "", prompt: String = "", enabled: Bool = true) { self.id=id; self.title=title; self.prompt=prompt; self.enabled=enabled }
    public static let explainID = UUID(uuidString:"B5A87E9B-305D-4E48-9241-7B47B4D8EA01")!
    public static let contextualID = UUID(uuidString:"B5A87E9B-305D-4E48-9241-7B47B4D8EA21")!
    public static var explain: Self { .init(id:explainID,title:"讲一讲",prompt:AIPrompts.text) }
    public static var contextual: Self { .init(id:contextualID,title:"语境理解",prompt:AIPrompts.contextual) }
    public static var variation: Self { .init(title:"出一道变式",prompt:"结合提供的材料，为所选题目出一道条件完整、方法相关的变式；先只给题目，暂不展示答案。") }
    public static var home: Self { .init(title:"问 AI",prompt:"回答用户的问题。若提供了章节上下文，结合上下文回答；不要假装读过未提供的材料。") }
    public static var paper: Self { .init(title:"问 AI",prompt:"这是数学试卷中的一道题。结合题面和已提供的参考解答回答用户的问题；未提供参考解答时，不要假装看过答案。若提供了重点段落，优先解释该段落的含义、依据和推导来源，不要只复述答案。") }
    public static var keywords: Self { .init(title:"关键词解读",prompt:"只做关键词解读：找出材料中最影响理解的关键词、条件词和指代关系，逐条用一句话说明含义与作用。不要展开完整解答，回答保持简短。") }
    public static var translate: Self { .init(title:"翻译",prompt:"这是翻译或通读任务。材料主要为英文时翻译成准确、通顺的中文；主要为中文时改写成更通俗的中文。保留公式、符号和题号，不擅自补充条件，不展开解题。") }
    public static var terminology: Self { .init(title:"术语解读",prompt:"只做术语解读：列出材料中的专业术语、符号和记号，说明各自含义、适用条件和常见误解。用短句，不展开完整解答。") }

    public var hintTier: AIHintTier? { AIHintTier(actionID: id) }
}

public enum AISelectionError: LocalizedError {
    case noSelection, documentChanged, bridgeUnavailable, timeout, invalidPayload
    public var errorDescription: String? {
        switch self {
        case .noSelection: return "没有取得选中文字，请重新选中后再试。（选区读取）"
        case .documentChanged: return "原文已切换，请在当前页面重新选择。（文档校验）"
        case .bridgeUnavailable: return "阅读器尚未准备就绪，请稍后重试。（阅读器桥接）"
        case .timeout: return "读取选区超时，请重试或刷新页面。（选区读取）"
        case .invalidPayload: return "阅读器返回的材料格式无效。（材料解码）"
        }
    }
}
