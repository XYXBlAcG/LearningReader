import Foundation

public struct ChoiceReviewItem: Sendable, Equatable {
    public let request: String
    public let selected: [String]
    public let correct: [String]
    public let attempts: Int
    public let comparison: String?

    public init(request: String, selected: [String], correct: [String], attempts: Int, comparison: String? = nil) {
        self.request = request
        self.selected = selected
        self.correct = correct
        self.attempts = attempts
        self.comparison = comparison
    }
}

public enum AIQuickQuestions {
    public static func questionNumbers(in source: String, title: String = "", path: String = "") -> [Int] {
        guard !source.isEmpty else { return [] }
        let hint = (title + " " + path).lowercased()
        let numberedHeadingsReliable = hint.range(of: #"题|练习|作业|自检|复盘|测验|测试|习题|exam|exercise|practice|homework|quiz"#, options: .regularExpression) != nil
        let lines = source.components(separatedBy: .newlines)
        var counts: [Int: Int] = [:]
        var section: (mode: SectionMode, level: Int) = (.none, 0)

        for raw in lines {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("#") {
                let level = trimmed.prefix { $0 == "#" }.count
                guard level <= 6 else { continue }
                let heading = String(trimmed.dropFirst(level)).trimmingCharacters(in: .whitespaces)
                if section.mode != .none, level <= section.level { section = (.none, 0) }
                if isQuestionSection(heading) {
                    section = (.questions, level)
                    continue
                }
                if isAnswerSection(heading) {
                    section = (.answers, level)
                    continue
                }
                if section.mode != .answers, let number = headingNumber(heading, allowsPlainNumber: numberedHeadingsReliable) {
                    counts[number, default: 0] += 1
                }
                continue
            }
            if section.mode == .questions, let number = capture(#"^\s*(\d+)\s*[.、．)]\s+\S"#, in: raw) {
                counts[number, default: 0] += 1
            }
        }
        guard counts.values.allSatisfy({ $0 == 1 }) else { return [] }
        let numbers = counts.keys.sorted()
        return numbers.count >= 2 ? numbers : []
    }

    public static func suggestions(questionNumbers: [Int], selected: Int?) -> [String] {
        if let selected, questionNumbers.contains(selected) {
            return [
                "第 \(selected) 题应该从哪里开始？",
                "讲解第 \(selected) 题的思路",
                "第 \(selected) 题容易错在哪里？",
                "出两道和第 \(selected) 题类似的题让我练手"
            ]
        }
        return [
            "解释这一节的核心概念",
            "给我一个具体例子",
            questionNumbers.count >= 2 ? "帮我梳理这一节的解题方法" : "这道题应该从哪里开始？",
            "出两道题让我练手"
        ]
    }

    private enum SectionMode { case none, questions, answers }

    private static func isQuestionSection(_ title: String) -> Bool {
        title.range(of: #"^(题目|问题|练习题?|试题|例题|习题)"#, options: .regularExpression) != nil
    }

    private static func isAnswerSection(_ title: String) -> Bool {
        title.range(of: #"^(参考答案|答案|解析|解答|参考解答|提示|知识连接|总结|说明)"#, options: .regularExpression) != nil
    }

    private static func headingNumber(_ title: String, allowsPlainNumber: Bool) -> Int? {
        if let number = capture(#"第\s*(\d+)\s*题"#, in: title) { return number }
        if let number = capture(#"^[（(](\d+)[）)]"#, in: title) { return number }
        guard allowsPlainNumber else { return nil }
        return capture(#"^(\d+)\s*(?:[.．]\s*(?!\d)|、)\s*\S"#, in: title)
    }

    private static func capture(_ pattern: String, in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return Int(text[range])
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
                if let comparison = item.comparison?.trimmingCharacters(in: .whitespacesAndNewlines), !comparison.isEmpty {
                    lines.append("最近两次作答对比：\(comparison)")
                }
            }
            lines.append("请按以下顺序带我复盘：先用一句话点出这套题的核心考点；再逐题讲清我错在哪、正确选项为什么对、其他选项为什么错；然后总结易混点；最后出两道变式题让我当场做，先不要给答案，等我作答后再批改。")
        }
        return lines.joined(separator: "\n")
    }
}
