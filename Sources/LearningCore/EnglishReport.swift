import Foundation

public enum EnglishWordCount {
    public static func count(_ value: String) -> Int {
        let pattern = #"[\p{L}\p{N}]+(?:['’\-][\p{L}\p{N}]+)*"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return 0 }
        return expression.numberOfMatches(in: value, range: NSRange(value.startIndex..., in: value))
    }
}

public struct EnglishReport: Sendable {
    public struct Skill: Identifiable, Sendable {
        public let id: String
        public let evidence: [Evidence]
        public var incorrect: Int { evidence.count { $0.status == .incorrect } }
        public var papersWithErrors: Int { Set(evidence.filter { $0.status == .incorrect }.map(\.attemptID)).count }
    }

    public struct Evidence: Identifiable, Sendable {
        public let attemptID: UUID
        public let paperTitle: String
        public let questionID: String
        public let number: Int
        public let status: EnglishAttempt.Result.Status
        public var id: String { attemptID.uuidString + ":" + questionID }
    }

    public let attempts: [EnglishAttempt]
    public let independent: [EnglishAttempt]
    public let skills: [Skill]

    public init(attempts: [EnglishAttempt]) {
        self.attempts = attempts.filter { $0.parts.values.contains { $0.submittedAt != nil } }
        var seen = Set<[String]>()
        independent = self.attempts.sorted { $0.createdAt < $1.createdAt }.filter {
            seen.insert([$0.courseKey, $0.paper.id]).inserted
        }
        var grouped: [String: [Evidence]] = [:]
        for attempt in independent {
            let results = Dictionary(uniqueKeysWithValues: attempt.results.map { ($0.questionID, $0) })
            for question in attempt.paper.questions {
                guard let result = results[question.id], result.status == .correct || result.status == .incorrect || result.status == .graded else { continue }
                let evidence = Evidence(attemptID: attempt.id, paperTitle: attempt.paper.title, questionID: question.id,
                                        number: question.number, status: result.status)
                for skill in question.item.skills { grouped[skill, default: []].append(evidence) }
            }
        }
        skills = grouped.map { Skill(id: $0.key, evidence: $0.value) }.sorted {
            if $0.papersWithErrors != $1.papersWithErrors { return $0.papersWithErrors > $1.papersWithErrors }
            if $0.incorrect != $1.incorrect { return $0.incorrect > $1.incorrect }
            return $0.id < $1.id
        }
    }

    public static func skillTitle(_ id: String) -> String {
        switch id {
        case "reading.detail": "细节定位"
        case "reading.inference": "推断"
        case "reading.main-idea": "主旨概括"
        case "reading.context": "上下文选词"
        case "reading.textbook": "课文理解"
        case "listening": "听力理解"
        case "language.vocabulary": "词义与搭配"
        case "language.word-form": "词形变化"
        case "language.phrase": "短语补全"
        case "translation.meaning": "译文语义"
        case "writing.task": "写作任务完成"
        case "writing.organization": "写作结构"
        case "writing.language": "写作语言"
        default: id
        }
    }

    public static func feedback(_ attempt: EnglishAttempt) -> [String] {
        let results = attempt.results
        let scores = results.filter { $0.earned != nil }
        let scored = scores.reduce(0) { $0 + ($1.earned ?? 0) }
        let applicable = scores.reduce(0) { $0 + $1.possible }
        let pending = results.filter { $0.status == .pending }
        let guesses = results.filter { $0.guessed && [.correct, .incorrect].contains($0.status) }
        let correct = results.count { $0.status == .correct }
        let incorrect = results.count { $0.status == .incorrect }
        var lines: [String] = []
        if applicable > 0 {
            lines.append("得分 \(scored) / \(applicable)，正确率 \(Int((Double(scored) / Double(applicable) * 100).rounded()))%")
        } else {
            lines.append("已评分 \(scored) 分")
        }
        if correct + incorrect > 0 { lines.append("客观题：答对 \(correct) 题，答错 \(incorrect) 题") }
        if !guesses.isEmpty {
            lines.append("其中猜答 \(guesses.count) 题：猜对 \(guesses.count { $0.status == .correct }) 题 · 猜错 \(guesses.count { $0.status == .incorrect }) 题")
        }
        if pending.isEmpty {
            lines.append("未答 \(results.count { $0.status == .unanswered }) 题 · 未交 \(results.count { $0.status == .draft }) 题")
        } else {
            lines.append("待批 \(pending.count) 题（\(pending.reduce(0) { $0 + $1.possible }) 分）· 未答 \(results.count { $0.status == .unanswered }) 题")
        }
        let bySkill = Dictionary(grouping: results.compactMap { result in
            attempt.paper.questions.first { $0.id == result.questionID }.map { (result, $0) }
        }, by: { $0.1.item.skills.first ?? "" })
        if let weakest = bySkill
            .filter({ !$0.key.isEmpty && $0.value.contains { $0.0.status == .incorrect } })
            .max(by: { $0.value.count < $1.value.count }) {
            lines.append("优先回看：\(Self.skillTitle(weakest.key))")
        }
        return lines
    }

    public var markdown: String { markdown(includeWritingDetails: true) }

    public func markdown(includeWritingDetails: Bool) -> String {
        var lines = ["# 英语练习报告", "", "共 \(attempts.count) 次交卷 · \(independent.count) 份试卷的首做已纳入能力统计。", ""]
        for attempt in attempts {
            lines += ["## " + attempt.paper.title, "", attempt.createdAt.formatted(date: .abbreviated, time: .omitted)]
            lines += Self.feedback(attempt).map { "- " + $0 }
            for part in attempt.paper.submissionParts where attempt.paper.contentMode == .exam {
                if let seconds = attempt.parts[part.id]?.seconds {
                    let label = attempt.onPaper ? part.title + "录入用时" : part.title
                    lines.append("- \(label)：\(seconds / 60) 分 \(seconds % 60) 秒")
                }
                let scoped = Set(attempt.paper.questions.filter { attempt.paper.part(for: $0)?.id == part.id }.map(\.id))
                let marked = attempt.results.filter { scoped.contains($0.questionID) && $0.earned != nil }
                if !marked.isEmpty {
                    let earned = marked.reduce(0) { $0 + ($1.earned ?? 0) }
                    lines.append("- \(part.title)已评分：\(earned) / \(marked.reduce(0) { $0 + $1.possible }) 分")
                }
            }
            for question in attempt.paper.questions where includeWritingDetails {
                if let grade = attempt.grades[question.id]?.last {
                    lines.append("\n### 第 \(question.number) 题 · AI 练习批改 \(grade.points) / \(question.item.points)")
                    lines += grade.dimensions.map { rating in
                        let label = question.item.rubric?.first(where: { $0.id == rating.id })?.label ?? rating.id
                        let quote = rating.quote.map { "「" + $0 + "」" } ?? ""
                        return "- \(label) \(rating.score) 分 \(quote) \(rating.feedback)"
                    }
                    lines.append("- 下一步：" + grade.nextStep)
                }
            }
            lines.append("")
        }
        if !skills.isEmpty {
            lines += ["## 能力证据", ""]
            lines += skills.map { skill in
                "- \(Self.skillTitle(skill.id)) · \(skill.evidence.count) 道已作答 · \(skill.incorrect) 道客观题答错。"
            }
        }
        let priorities = skills.filter { $0.incorrect > 0 }.prefix(3)
        if !priorities.isEmpty {
            lines += ["", "## 下一步", ""]
            for skill in priorities {
                let examples = skill.evidence.filter { $0.status == .incorrect }.prefix(2).map { "\($0.paperTitle)第 \($0.number) 题" }.joined(separator: "、")
                let frequency = skill.papersWithErrors > 1 ? "在 \(skill.papersWithErrors) 份试卷出现" : "单份试卷记录"
                lines.append("- \(Self.skillTitle(skill.id))（\(frequency)）：复做 \(examples)，再核对依据。")
            }
        }
        return lines.joined(separator: "\n")
    }
}
