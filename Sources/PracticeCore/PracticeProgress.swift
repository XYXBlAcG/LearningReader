import Foundation

public struct PracticeProgress: Equatable, Sendable {
    public enum Outcome: String, Equatable, Sendable {
        case improved, maintained, needsWork
    }

    public let before: QuestionAssessment
    public let after: QuestionAssessment
    public let outcome: Outcome
    public let headline: String

    public init?(before: QuestionAssessment, after: QuestionAssessment) {
        guard before.id != after.id else { return nil }
        self.before = before
        self.after = after
        let beforeRank = Self.rank(before.mastery), afterRank = Self.rank(after.mastery)
        if afterRank > beforeRank {
            outcome = .improved
            headline = after.mastery == .independent ? "这次独立完成了" : "比上次有进展"
        } else if afterRank == beforeRank, after.mastery == .independent {
            outcome = .maintained
            headline = "保持独立完成"
        } else {
            outcome = .needsWork
            if let obstacle = after.obstacle { headline = "这次仍卡在「\(obstacle.title)」" }
            else { headline = "这次仍需继续练习" }
        }
    }

    public var beforeLine: String { Self.label(before) }
    public var afterLine: String { Self.label(after) }

    public static func label(_ record: QuestionAssessment) -> String {
        var parts = [masteryTitle(record.mastery)]
        if let obstacle = record.obstacle { parts.append(obstacle.title) }
        if let hint = record.evidence.hintLevel, hint > 0, hint < 4 { parts.append("提示 \(hint) 级") }
        if record.evidence.answerRevealed == true { parts.append("看过答案") }
        return parts.joined(separator: " · ")
    }

    private static func masteryTitle(_ mastery: QuestionAssessment.Mastery) -> String {
        switch mastery {
        case .independent: "独立完成"
        case .developing: "提示后完成"
        case .unable: "仍不会"
        }
    }

    private static func rank(_ mastery: QuestionAssessment.Mastery) -> Int {
        switch mastery {
        case .unable: 0
        case .developing: 1
        case .independent: 2
        }
    }
}

public struct PracticeFollowUpCandidate: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let reason: String
    public let followUp: PracticeFollowUp

    public init(followUp: PracticeFollowUp) {
        id = followUp.lineageKey + ":" + followUp.day
        title = followUp.basis.title
        let detail = followUp.error?.trimmingCharacters(in: .whitespacesAndNewlines)
        reason = "昨天卡在「\(followUp.obstacle.title)」"
            + (detail.map { "：\($0)" } ?? (followUp.reflection.map { "：\($0)" } ?? "")) + "，今天换一道题"
        self.followUp = followUp
    }
}

public enum PracticeFollowUpPlanner {
    public static func next(runs: [WeeklyPracticeRun], assessments: QuestionAssessmentArchive,
                            now: Date = Date(), calendar: Calendar = .current) -> PracticeFollowUpCandidate? {
        let completedLineages = Set(runs.filter { $0.followUp != nil && $0.state != .skipped }
            .compactMap { $0.followUp?.lineageKey })
        let recordsByID = Dictionary(uniqueKeysWithValues: assessments.records.map { ($0.id, $0) })
        let today = calendar.startOfDay(for: now)
        let ready = runs.filter { $0.state == .ready && !$0.kind.isEnglish && !$0.visibleQuestions.isEmpty }
            .sorted { lhs, rhs in
                let left = lhs.finishedAt ?? .distantPast, right = rhs.finishedAt ?? .distantPast
                if left != right { return left > right }
                return lhs.day > rhs.day
            }
        var found: (PracticeFollowUp, Date, Int)?
        for run in ready {
            for (index, item) in run.visibleQuestions.enumerated() {
                guard let reference = run.assessmentReference(for: item) else { continue }
                let lineage = item.source?.basis?.questionKey ?? item.source?.questionKey ?? reference.basis?.questionKey ?? reference.questionKey
                guard !completedLineages.contains(lineage) else { continue }
                let lineageAttempts = assessments.records.filter { record in
                    let key = record.reference.basis?.questionKey ?? record.reference.questionKey
                    return key == lineage || record.reference.questionKey == reference.questionKey
                }.compactMap { record in recordsByID[record.id] ?? record }
                guard let latest = lineageAttempts.max(by: { lhs, rhs in
                    if lhs.date != rhs.date { return lhs.date < rhs.date }
                    return lhs.updatedAt < rhs.updatedAt
                }), latest.mastery != .independent, let obstacle = latest.obstacle else { continue }
                guard let dueDate = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: latest.date)),
                      dueDate <= today, latest.date < today else { continue }
                // A newer assessment for the same lineage must not resurrect a resolved obstacle.
                let current = latest.mastery
                let isCurrentWeak = current != .independent
                guard isCurrentWeak else { continue }
                let basisSource = item.source ?? reference
                let basis = WeeklyPracticeQuestion(
                    title: item.title, question: item.question, answer: item.answer,
                    reason: "针对上次卡点「\(obstacle.title)」",
                    source: basisSource,
                    evidenceIDs: Array(Set(item.evidenceIDs + [latest.id])),
                    target: PracticeTarget(obstacle: obstacle, firstStep: latest.firstStep,
                                           hintLevel: latest.evidence.hintLevel,
                                           error: latest.evidence.error,
                                           reflection: latest.reflection,
                                           evidenceIDs: Array(Set(item.evidenceIDs + [latest.id]))))
                let followUp = PracticeFollowUp(id: UUID(), source: basisSource, lineageKey: lineage,
                    obstacle: obstacle, error: latest.evidence.error, reflection: latest.reflection,
                    hintLevel: latest.evidence.hintLevel, firstStep: latest.firstStep,
                    evidenceIDs: basis.evidenceIDs, originRunID: run.id, originDay: run.day,
                    day: dayKey(dueDate, calendar: calendar), createdAt: now, basis: basis)
                if found == nil || latest.date > found!.1 { found = (followUp, latest.date, index) }
            }
        }
        return found.map { PracticeFollowUpCandidate(followUp: $0.0) }
    }

    private static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
