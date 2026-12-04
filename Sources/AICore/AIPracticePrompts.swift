import Foundation

public struct ChoiceReviewItem: Sendable, Equatable {
    public let request: String
    public let selected: [String]
    public let correct: [String]
    public let attempts: Int

    public init(request: String, selected: [String], correct: [String], attempts: Int) {
        self.request = request
        self.selected = selected
        self.correct = correct
        self.attempts = attempts
    }
}

public enum AIPracticePrompts {
    public static let interactiveChoices = #"""
    当用户要求出可以现场回答的选择题、练手题或变式选择题，在正文末尾输出一个 zhixu-quiz 代码块，每次 1 到 10 题。其他对话继续正常用 Markdown。
    ```zhixu-quiz
    {"questions":[{"stem":"题干，可用 Markdown 数学公式","options":["选项内容","选项内容"],"correct":[0],"explanation":"说明正确原因与易错点"}]}
    ```
    每题 2 到 6 个不同的选项，不要加字母前缀。correct 是从 0 开始的选项索引，单选一个，多选多个，索引不可重复。JSON 字符串里的 LaTeX 反斜线需要转义。题干、选项、解析需完整。作答前只在此代码块内提供答案，正文不重复题目或提前泄露答案。
    """#

    public static let practiceQuestions = "请根据当前内容出两道难度递进的选择题。正文先只给题目和选项，不公开答案，按约定生成可以直接在对话里做的题。"
    public static let repairChoices = "上一条回复的选择题格式有误。按 zhixu-quiz 协议修正原题，只返回一个完整代码块，保留原来的考点。"

    public static func choiceReview(title: String, total: Int, items: [ChoiceReviewItem]) -> String {
        var lines = ["我刚做完《\(title)》的一套选择题，共 \(total) 题。"]
        if items.isEmpty {
            lines.append("这套题全对。请先提炼这套题里最容易混淆的知识点，再出两道变式题检验我是否真的掌握；题目先只给题干和选项，我作答后再批改。")
        } else {
            lines.append("做错了 \(items.count) 题：")
            for (index, item) in items.enumerated() {
                let request = item.request.trimmingCharacters(in: .whitespacesAndNewlines)
                let question = request.isEmpty ? "第 \(index + 1) 题" : String(request.prefix(800))
                lines.append("\(index + 1). \(question)")
                lines.append("我选了 \(item.selected.joined(separator: "、"))，正确答案是 \(item.correct.joined(separator: "、"))。")
            }
            lines.append("请按以下顺序带我复盘：先用一句话点出这套题的核心考点；再逐题讲清我错在哪、正确选项为什么对、其他选项为什么错；然后总结易混点；最后出两道变式题让我当场做，先不要给答案，等我作答后再批改。")
        }
        return lines.joined(separator: "\n")
    }
}
