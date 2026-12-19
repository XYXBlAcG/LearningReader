import Foundation
import AICore
import LearningCore
import PracticeCore

enum WeeklyPracticeAsk {
    static func suggestions(hasFocus: Bool) -> [String] {
        if hasFocus {
            return ["重点讲讲我标出的这一段", "这一步是怎么想到的？", "这里为什么可以这样做？", "我看不懂这段答案"]
        }
        return ["我看不懂答案是什么意思", "这一步是怎么想到的？", "为什么这里可以这样做？", "我卡在第一步"]
    }

    static func material(title: String, item: WeeklyPracticeQuestion, index: Int, includeAnswer: Bool,
                         focus: String?, source: StudySource?) -> AIMaterial {
        var sections: [String] = []
        if let focus = focus?.trimmingCharacters(in: .whitespacesAndNewlines), !focus.isEmpty {
            let quoted = focus.components(separatedBy: .newlines).map { "> " + $0 }.joined(separator: "\n")
            sections.append("**重点段落（请优先讲解）**\n\n" + quoted)
        }
        sections.append("**题目**\n\n" + item.questionWithOptions)
        if includeAnswer, !item.answerWithCorrect.isEmpty {
            sections.append("**参考答案**\n\n" + item.answerWithCorrect)
        }
        return AIMaterial(title: title + " 第 \(index) 题",
                          text: sections.joined(separator: "\n\n---\n\n"), source: source)
    }
}

struct WeeklyPracticeReport {
    struct Entry: Identifiable {
        let index: Int
        let item: WeeklyPracticeQuestion
        let reference: QuestionAssessmentReference?
        let attempts: [QuestionAssessment]
        let baseline: QuestionAssessment?

        var id: UUID { item.id }
        var latest: QuestionAssessment? {
            attempts.max { lhs, rhs in
                if lhs.date != rhs.date { return lhs.date < rhs.date }
                return lhs.updatedAt < rhs.updatedAt
            }
        }
        var mastery: QuestionAssessment.Mastery? { latest?.mastery }
        var progress: PracticeProgress? {
            guard let baseline, let latest else { return nil }
            return PracticeProgress(before: baseline, after: latest)
        }
    }

    struct ObstacleCount: Identifiable {
        let obstacle: QuestionAssessment.Obstacle
        let count: Int
        var id: QuestionAssessment.Obstacle { obstacle }
    }

    let entries: [Entry]
    let linked: [UUID: [QuestionAssessment]]

    init(run: WeeklyPracticeRun, assessments: QuestionAssessmentArchive) {
        let references = run.visibleQuestions.enumerated().map { index, item in
            (index + 1, item, run.assessmentReference(for: item))
        }
        let attempts = Dictionary(uniqueKeysWithValues: references.map { entry in
            (entry.1.id, entry.2.map { assessments.attempts(for: $0).sorted { $0.date < $1.date } } ?? [])
        })
        let currentIDs = Set(attempts.values.flatMap { $0.map(\.id) })
        let recordsByID = Dictionary(uniqueKeysWithValues: assessments.records.map { ($0.id, $0) })
        let computedLinked = Dictionary(uniqueKeysWithValues: references.map { (_, item, _) in
            (item.id, item.evidenceIDs.compactMap { recordsByID[$0] }
                .filter { !currentIDs.contains($0.id) }
                .sorted { $0.date < $1.date })
        })
        linked = computedLinked
        entries = references.map { (index, item, reference) in
            let current = attempts[item.id] ?? []
            var baseline: QuestionAssessment? = nil
            if item.generated {
                if let linkedLast = computedLinked[item.id]?.last {
                    baseline = linkedLast
                } else if let source = item.source {
                    let sourceAttempts = assessments.attempts(for: source)
                    baseline = sourceAttempts.last { record in
                        !currentIDs.contains(record.id) && !current.contains { $0.id == record.id }
                    }
                }
            }
            return Entry(index: index, item: item, reference: reference, attempts: current, baseline: baseline)
        }
    }

    var questionCount: Int { entries.count }
    var generatedCount: Int { entries.filter(\.item.generated).count }
    var attemptCount: Int { entries.reduce(0) { $0 + $1.attempts.count } }
    var assessedCount: Int { entries.filter { $0.latest != nil }.count }
    var weakEntries: [Entry] {
        entries.filter { $0.latest.map { $0.mastery != .independent } ?? false }
            .sorted { lhs, rhs in
                let left = weaknessRank(lhs.mastery), right = weaknessRank(rhs.mastery)
                return left == right ? lhs.index < rhs.index : left < right
            }
    }
    var unassessedEntries: [Entry] { entries.filter { $0.latest == nil } }
    private func weaknessRank(_ mastery: QuestionAssessment.Mastery?) -> Int {
        switch mastery {
        case .unable: 0
        case .developing: 1
        case .independent: 2
        case nil: 3
        }
    }
    var masteryCounts: [QuestionAssessment.Mastery: Int] {
        Dictionary(grouping: entries.compactMap(\.mastery), by: { $0 }).mapValues(\.count)
    }
    func masteryCount(_ mastery: QuestionAssessment.Mastery) -> Int { masteryCounts[mastery] ?? 0 }
    var obstacleCounts: [ObstacleCount] {
        let counts = Dictionary(grouping: weakEntries.compactMap { $0.latest?.obstacle }, by: { $0 }).mapValues(\.count)
        let order = Dictionary(uniqueKeysWithValues: QuestionAssessment.Obstacle.allCases.enumerated().map { ($1, $0) })
        return QuestionAssessment.Obstacle.allCases.compactMap { obstacle in
            counts[obstacle].map { ObstacleCount(obstacle: obstacle, count: $0) }
        }.sorted { lhs, rhs in
            lhs.count == rhs.count ? (order[lhs.obstacle] ?? 0) < (order[rhs.obstacle] ?? 0) : lhs.count > rhs.count
        }
    }
    var linkedCount: Int { Set(linked.values.flatMap { $0.map(\.id) }).count }
}

enum WeeklyPracticeAnalysis {
    static func markdown(run: WeeklyPracticeRun, title: String, assessments: QuestionAssessmentArchive) -> String {
        let report = WeeklyPracticeReport(run: run, assessments: assessments)
        let entries = report.entries
        let linked = report.linked

        var lines: [String] = [
            "# \(title)与作答自评",
            "",
            "> 本文件由知序导出，包含整份试卷、参考答案和每次作答自评。公式使用 LaTeX。未写出的自评字段表示当时没有记录。",
            "",
            "- 日期：\(run.day)",
            "- 课程：`\(run.courseID)`",
        ]
        if let finishedAt = run.finishedAt {
            lines.append("- 完成时间：\(timestamp(finishedAt))")
        }
        lines.append("- 题量：\(entries.count)")
        lines.append("- 题目构成：AI 生成变式 \(report.generatedCount) 题，课程原题 \(entries.count - report.generatedCount) 题")
        lines.append("- 自评覆盖：\(report.assessedCount)/\(entries.count) 题，共 \(report.attemptCount) 次记录")
        lines.append("- 导出时间：\(timestamp(.now))")
        lines.append("")
        lines.append("## 自评概览")
        lines.append("")

        let mastery = QuestionAssessment.Mastery.allCases.map { value in
            "\(value.title) \(report.masteryCount(value))"
        }
        lines.append("- 掌握分布：" + mastery.joined(separator: "，"))
        let obstacles = report.obstacleCounts.map { "\($0.obstacle.title) \($0.count)" }
        if !obstacles.isEmpty {
            lines.append("- 最近卡点：" + obstacles.joined(separator: "，"))
        }
        if report.linkedCount > 0 {
            lines.append("- 另有 \(report.linkedCount) 条原题自评用于选题，附在对应题目下。")
        }
        lines.append("")
        for entry in entries {
            if let record = entry.latest {
                var parts = [record.mastery.title]
                if let value = record.firstStep { parts.append("起手：" + value.title) }
                if let value = record.obstacle { parts.append("卡点：" + value.title) }
                if let value = record.duration { parts.append("用时：" + value.title) }
                lines.append("- 第 \(entry.index) 题（\(inline(entry.item.title))）：\(parts.joined(separator: "；"))")
            } else {
                lines.append("- 第 \(entry.index) 题（\(inline(entry.item.title))）：未自评")
            }
        }
        lines.append("")

        for entry in entries {
            lines.append("## 第 \(entry.index) 题：\(entry.item.title)")
            lines.append("")
            lines.append("- 类型：\(entry.item.generated ? "AI 生成变式" : "课程原题")")
            if let kind = entry.item.mathKind {
                lines.append("- 题型：\(kind.title)题")
            }
            if let correct = entry.item.correct, !correct.isEmpty {
                lines.append("- 正确选项：\(correct.joined(separator: "、"))")
            }
            if let variant = entry.item.variant {
                lines.append("- 变式重点：\(variant.focus.title)")
                lines.append("- 变式改动：\(inline(variant.change))")
            }
            if !entry.item.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append("- 命题理由：\(inline(entry.item.reason))")
            }
            if let source = entry.item.source {
                lines.append("- 题目来源：\(inline(source.title))（`\(source.source.path)`）")
            }
            if let related = entry.item.variant?.relatedSource {
                lines.append("- 关联原题：\(inline(related.title))（`\(related.source.path)`）")
            }
            lines.append("")
            lines.append("### 题目")
            lines.append("")
            lines.append(entry.item.questionWithOptions)
            lines.append("")
            lines.append("### 参考答案")
            lines.append("")
            lines.append(entry.item.answer.isEmpty ? "原课程未提供参考答案。" : entry.item.answer)
            lines.append("")
            lines.append("### 自评记录")
            lines.append("")
            let records = entry.attempts
            if records.isEmpty {
                lines.append("未记录。")
                lines.append("")
            } else {
                lines.append("共 \(records.count) 次，按时间顺序。")
                lines.append("")
                for (index, record) in records.enumerated() {
                    lines.append("#### 第 \(index + 1) 次（\(timestamp(record.date))）")
                    lines.append("")
                    lines.append(contentsOf: assessmentLines(record))
                    lines.append("")
                }
            }
            let linkedRecords = linked[entry.item.id] ?? []
            if !linkedRecords.isEmpty {
                lines.append("### 选题依据自评")
                lines.append("")
                lines.append("以下记录来自原题，是本题进入试卷的参考依据。")
                lines.append("")
                for record in linkedRecords {
                    lines.append("#### \(inline(record.reference.title))（\(timestamp(record.date))）")
                    lines.append("")
                    lines.append("- 原题来源：`\(record.reference.source.path)`")
                    lines.append(contentsOf: assessmentLines(record))
                    lines.append("")
                }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func assessmentLines(_ record: QuestionAssessment) -> [String] {
        var lines = ["- 掌握情况：\(record.mastery.title)"]
        if let value = record.firstStep { lines.append("- 起手情况：\(value.title)") }
        if let value = record.obstacle { lines.append("- 首个卡点：\(value.title)") }
        if let value = record.duration { lines.append("- 用时：\(value.title)") }
        if let value = record.evidence.firstStepIndependent { lines.append("- 首步独立：\(value ? "是" : "否")") }
        if let value = record.evidence.hintLevel {
            let labels = ["无提示", "澄清条件", "指出原理", "给关键构造", "已看答案"]
            if labels.indices.contains(value) { lines.append("- 提示程度：\(labels[value])") }
        }
        if let value = record.evidence.resultCorrect { lines.append("- 结论正确：\(value ? "是" : "否")") }
        if let value = record.evidence.proofComplete { lines.append("- 证明完整：\(value ? "是" : "否")") }
        if let value = record.evidence.minutes { lines.append("- 记录用时：\(minutes(value)) 分钟") }
        if let error = record.evidence.error?.trimmingCharacters(in: .whitespacesAndNewlines), !error.isEmpty {
            lines.append("- 错误记录：\(inline(error))")
        }
        if let reflection = record.reflection?.trimmingCharacters(in: .whitespacesAndNewlines), !reflection.isEmpty {
            lines.append("- 复盘：")
            lines.append(blockquote(reflection))
        }
        if let verification = record.verification {
            lines.append("- 答案核验：\(verification.title)")
            if !verification.target.isEmpty { lines.append("  - 目标：\(inline(verification.target))") }
            if !verification.formula.isEmpty { lines.append("  - 公式：\(inline(verification.formula))") }
            if !verification.variable.isEmpty { lines.append("  - 变量：\(verification.variable)") }
            if !verification.checkedInterval.isEmpty { lines.append("  - 区间：\(inline(verification.checkedInterval))") }
            if !verification.detail.isEmpty {
                lines.append("  - 详情：")
                lines.append(blockquote(verification.detail, prefix: "  "))
            }
        }
        if record.updatedAt > record.date {
            lines.append("- 最后修改：\(timestamp(record.updatedAt))")
        }
        return lines
    }

    private static func inline(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func blockquote(_ text: String, prefix: String = "") -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .newlines)
            .map { prefix + "> " + $0 }
            .joined(separator: "\n")
    }

    private static func minutes(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
