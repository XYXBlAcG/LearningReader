import Foundation
import AICore
import LearningCore
import PracticeCore

struct LearningEvidence: Encodable {
    struct Explanation: Encodable {
        let title: String
        let question: String
        let answer: String
        let courseName: String?
    }

    let date: String
    let practice: [String]
    let english: [String]
    let assessments: [String]
    let explanations: [Explanation]

    var hasContent: Bool {
        !practice.isEmpty || !english.isEmpty || !assessments.isEmpty || !explanations.isEmpty
    }

    var signature: String {
        [practice.joined(separator: "|"), english.joined(separator: "|"),
         assessments.joined(separator: "|"), explanations.map(\.title).joined(separator: "|")]
            .joined(separator: "#")
    }
}

@MainActor
enum LearningEvidenceBuilder {
    static func make(ai: AIWorkspace, memory: LearningMemory, now: Date = Date()) -> LearningEvidence {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd"
        return LearningEvidence(date: formatter.string(from: now),
                                practice: memory.collectPractice ? practiceLines(ai.practice.items, memory: memory, now: now) : [],
                                english: memory.collectEnglish ? englishLines() : [],
                                assessments: memory.collectAssessments ? assessmentLines(ai.assessments.archive.records, memory: memory) : [],
                                explanations: memory.collectExplanations ? explanationDigests(ai.study, memory: memory) : [])
    }

    private static func practiceLines(_ items: [PracticeItem], memory: LearningMemory, now: Date) -> [String] {
        let general = items.filter { $0.subject == .general && !$0.isRemoved && memory.collects(courseID: $0.source?.courseID) }
        guard !general.isEmpty else { return [] }
        var lines: [String] = []
        let due = general.filter { $0.scheduled && $0.card.due <= now }
        if !due.isEmpty { lines.append("到期复习 \(due.count) 道：" + due.prefix(6).map(\.title).joined(separator: "；")) }
        let mistakes = general.filter { $0.mistake }.prefix(6)
        if !mistakes.isEmpty {
            lines.append("错题：" + mistakes.map { item in
                let grade = item.reviews.last.flatMap { ReviewConfidence(rawValue: $0.grade)?.title } ?? "未复习"
                return item.title + "（" + grade + "）"
            }.joined(separator: "；"))
        }
        let recent = general
            .flatMap { item in item.reviews.map { (item, $0) } }
            .filter { $0.1.date > now.addingTimeInterval(-3 * 86_400) }
            .sorted { $0.1.date > $1.1.date }
            .prefix(8)
        if !recent.isEmpty {
            lines.append("近三天评分：" + recent.map { item, review in
                let grade = ReviewConfidence(rawValue: review.grade)?.title ?? String(review.grade)
                return item.title + " · " + grade
            }.joined(separator: "；"))
        }
        let favorites = general.filter(\.favorite).prefix(4)
        if !favorites.isEmpty { lines.append("收藏：" + favorites.map(\.title).joined(separator: "；")) }
        return lines
    }

    private static func englishLines() -> [String] {
        let attempts = EnglishPaperWorkspace.shared.attempts
        guard !attempts.isEmpty else { return [] }
        let report = EnglishReport(attempts: attempts)
        var lines: [String] = []
        if !report.attempts.isEmpty { lines.append("已交卷 \(report.attempts.count) 次") }
        let weak = report.skills.filter { $0.incorrect > 0 }.prefix(8)
        if !weak.isEmpty {
            lines.append("薄弱技能：" + weak.map { skill in
                EnglishReport.skillTitle(skill.id) + "（错 \(skill.incorrect) 题，涉及 \(skill.evidence.count) 题）"
            }.joined(separator: "；"))
        }
        let strong = report.skills.filter { $0.incorrect == 0 && $0.evidence.count >= 2 }.prefix(4)
        if !strong.isEmpty {
            lines.append("稳定技能：" + strong.map { EnglishReport.skillTitle($0.id) }.joined(separator: "、"))
        }
        return lines
    }

    private static func assessmentLines(_ records: [QuestionAssessment], memory: LearningMemory) -> [String] {
        let recent = records
            .filter { memory.collects(courseID: $0.reference.source.courseID) }
            .sorted { $0.date > $1.date }.prefix(10)
        guard !recent.isEmpty else { return [] }
        return recent.map { record in
            var line = record.date.formatted(date: .abbreviated, time: .omitted) + " " + record.reference.title + "：" + record.mastery.title
            if let first = record.firstStep { line += "，起手 " + first.title }
            if let obstacle = record.obstacle { line += "，卡点 " + obstacle.title }
            return line
        }
    }

    private static func explanationDigests(_ study: StudyWorkspace, memory: LearningMemory) -> [LearningEvidence.Explanation] {
        let summaries = study.records
            .filter { memory.collects(courseID: $0.source?.courseID) }
            .sorted { $0.updatedAt > $1.updatedAt }.prefix(4)
        return summaries.compactMap { summary in
            guard let record = study.record(summary.id) else { return nil }
            let answer = record.versions.last?.answer ?? ""
            guard !answer.isEmpty else { return nil }
            return .init(title: record.title,
                         question: String(record.question.prefix(300)),
                         answer: String(answer.prefix(700)),
                         courseName: record.initial.chapter?.title)
        }
    }
}
