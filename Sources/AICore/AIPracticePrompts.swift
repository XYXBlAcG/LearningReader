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
    public static let practiceQuestions = "请根据当前内容出两道难度递进的选择题，先只给题目和选项，不要给答案；我回答后请批改并讲解考点，再按我的薄弱点追问一道。"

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
