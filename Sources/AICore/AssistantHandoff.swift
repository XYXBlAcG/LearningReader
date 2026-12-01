import Foundation

public enum AssistantHandoff {
    public static func agentCommand(question: String, answer: String, maximumCharacters: Int = 1600) -> String {
        let topic = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return "" }
        let limit = max(200, maximumCharacters)
        let clipped = body.count > limit
            ? String(body.prefix(limit)) + "\n\n（回答较长，已截断；需要时可让 Agent 重新读取这段对话。）"
            : body
        let heading = topic.isEmpty ? "下面的 AI 回答" : "下面的问题和 AI 回答"
        return """
        请把\(heading)整理成一条知序 AI 笔记：保留公式、关键步骤和例子，删除寒暄，不确定的内容标注待核实。

        问题：
        \(topic.isEmpty ? "（未记录，按回答内容推断主题）" : topic)

        回答：
        \(clipped)
        """
    }
}
