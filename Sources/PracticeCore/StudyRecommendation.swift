import Foundation
import AICore

public struct StudyDocumentRef: Equatable, Sendable {
    public let courseID: String
    public let kind: String
    public let path: String
    public let title: String
    /// Estimated reading or review time for this document. Nil keeps the
    /// engine's historical fallback.
    public let minutes: Int?

    public init(courseID: String, kind: String, path: String, title: String, minutes: Int? = nil) {
        self.courseID = courseID
        self.kind = kind
        self.path = path
        self.title = title
        self.minutes = minutes
    }

    public var key: String { courseID + ":" + kind + ":" + path }
}

public struct StudyFollowUpPrompt: Equatable, Sendable {
    public let id: String
    public let title: String
    public let reason: String
    public let minutes: Int

    public init(id: String, title: String, reason: String, minutes: Int = 8) {
        self.id = id
        self.title = title
        self.reason = reason
        self.minutes = minutes
    }
}

public struct StudyRecommendation: Identifiable, Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case review(UUID)
        case openDocument(StudyDocumentRef)
        case englishReview
        case classroom
        case browseCourses
        case followUp(String)
    }

    public let id: String
    public let title: String
    public let reason: String
    public let minutes: Int
    public let action: Action
}

public struct StudyRecommendationContext: Sendable {
    public var items: [PracticeItem]
    public var documents: [StudyDocumentRef]
    public var recentDocumentKeys: Set<String>
    public var chaptersDue: [StudyDocumentRef]
    public var englishDue: Int
    public var classroomDrafts: Int
    public var availableMinutes: Int?
    public var seed: UInt64
    public var now: Date
    public var rotation: Int
    public var currentDocumentKey: String?
    public var followUp: StudyFollowUpPrompt?

    public init(items: [PracticeItem] = [], documents: [StudyDocumentRef] = [],
                recentDocumentKeys: Set<String> = [], chaptersDue: [StudyDocumentRef] = [],
                englishDue: Int = 0, classroomDrafts: Int = 0, availableMinutes: Int? = nil,
                seed: UInt64 = 0, now: Date = Date(), rotation: Int = 0,
                currentDocumentKey: String? = nil, followUp: StudyFollowUpPrompt? = nil) {
        self.items = items
        self.documents = documents
        self.recentDocumentKeys = recentDocumentKeys
        self.chaptersDue = chaptersDue
        self.englishDue = englishDue
        self.classroomDrafts = classroomDrafts
        self.availableMinutes = availableMinutes
        self.seed = seed
        self.now = now
        self.rotation = rotation
        self.currentDocumentKey = currentDocumentKey
        self.followUp = followUp
    }
}

public enum StudyRecommendationEngine {
    public static func make(_ context: StudyRecommendationContext, limit: Int = 3,
                            excluding: Set<String> = []) -> [StudyRecommendation] {
        var candidates: [(recommendation: StudyRecommendation, score: Int)] = []
        let general = context.items.filter { $0.subject == .general }

        let due = general.filter { !$0.isRemoved && $0.scheduled && $0.card.due <= context.now }
            .sorted { $0.card.due < $1.card.due }
        let rotation = max(0, context.rotation)
        let duePool = due.filter { fits($0, context.availableMinutes) }
        for (offset, item) in rotated(duePool, by: rotation).prefix(2).enumerated() {
            let overdueDays = max(0, Calendar.current.dateComponents([.day], from: item.card.due, to: context.now).day ?? 0)
            let cue = item.reviews.last?.evidence?.error?.trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = cue.map { "上次卡在：\($0)" } ?? "今天到期，趁记忆还在"
            candidates.append((.init(id: "review:" + item.id.uuidString,
                                     title: "复习：\(item.title)",
                                     reason: due.count > 1 ? "今天有 \(due.count) 道到期题，可以做这一道；\(detail)" : detail,
                                     minutes: estimatedMinutes(for: item), action: .review(item.id)),
                               100 - offset * 10 + min(10, overdueDays)))
        }

        let weak = general.filter { item in
            !item.isRemoved && !due.contains(where: { $0.id == item.id })
                && (item.mistake || item.reviews.last?.grade == 1 || item.reviews.last?.evidence?.resultCorrect == false)
        }
        let weakPool = weak.filter { fits($0, context.availableMinutes) }
        for (offset, item) in rotated(weakPool, by: rotation).prefix(2).enumerated() {
            let cue = item.reviews.last?.evidence?.error?.trimmingCharacters(in: .whitespacesAndNewlines)
            let reason = cue.map { "最近一次评为不会或有错题，上次卡在：\($0)" }
                ?? "最近一次评为不会或有错题，先把它弄懂"
            candidates.append((.init(id: "weak:" + item.id.uuidString,
                                     title: "重做：\(item.title)",
                                     reason: reason,
                                     minutes: estimatedMinutes(for: item), action: .review(item.id)), 70 - offset * 10))
        }

        if let followUp = context.followUp {
            candidates.append((.init(id: "followup:" + followUp.id,
                                     title: "针对卡点再练一题：\(followUp.title)",
                                     reason: followUp.reason,
                                     minutes: followUp.minutes,
                                     action: .followUp(followUp.id)), 76))
        }

        if !context.chaptersDue.isEmpty {
            for (offset, chapter) in rotated(context.chaptersDue, by: rotation).prefix(2).enumerated() {
                candidates.append((.init(id: "chapter:" + chapter.key,
                                         title: "回顾：\(chapter.title)",
                                         reason: "章节回顾到期，花几分钟重新过一遍",
                                         minutes: chapter.minutes ?? 20, action: .openDocument(chapter)), 62 - offset * 10))
            }
        }

        if context.englishDue > 0 {
            candidates.append((.init(id: "english",
                                     title: "英语词卡",
                                     reason: "有 \(context.englishDue) 个词条到期，轮完这一轮只需几分钟",
                                     minutes: 10, action: .englishReview), 66))
        }

        if context.classroomDrafts > 0 {
            candidates.append((.init(id: "classroom",
                                     title: "确认课堂草稿",
                                     reason: "有 \(context.classroomDrafts) 份整理草稿待确认",
                                     minutes: 5, action: .classroom), 58))
        }

        let documentPool = context.documents
        if let next = nextDocument(in: documentPool, currentKey: context.currentDocumentKey,
                                   recent: context.recentDocumentKeys) {
            candidates.append((.init(id: "next:" + next.key,
                                     title: "继续读：\(next.title)",
                                     reason: "接着当前进度往下走一点",
                                     minutes: next.minutes ?? 20, action: .openDocument(next)), 42))
        }

        if context.documents.isEmpty && due.isEmpty && weak.isEmpty {
            candidates.append((.init(id: "browse",
                                     title: "添加一门课程",
                                     reason: "还没有可学习的课程，先导入课程仓库",
                                     minutes: 1, action: .browseCourses), 10))
        }

        let filtered = candidates.filter { candidate in
            guard !excluding.contains(candidate.recommendation.id) else { return false }
            guard let available = context.availableMinutes else { return true }
            return candidate.recommendation.minutes <= available
        }
        let pool = filtered.isEmpty ? fallback(context).filter { !excluding.contains($0.recommendation.id) } : filtered
        return pool.sorted { lhs, rhs in
            let left = lhs.score + jitter(lhs.recommendation.id, seed: context.seed)
            let right = rhs.score + jitter(rhs.recommendation.id, seed: context.seed)
            if left != right { return left > right }
            return lhs.recommendation.id < rhs.recommendation.id
        }.prefix(limit).map(\.recommendation)
    }

    private static func nextDocument(in documents: [StudyDocumentRef], currentKey: String?,
                                     recent: Set<String>) -> StudyDocumentRef? {
        guard !documents.isEmpty else { return nil }
        if let currentKey, let index = documents.firstIndex(where: { $0.key == currentKey }) {
            let after = Array(documents[(index + 1)...])
            if let unread = after.first(where: { !recent.contains($0.key) }) { return unread }
            if let unread = documents.first(where: { !recent.contains($0.key) }) { return unread }
            return nil
        }
        return documents.first { !recent.contains($0.key) }
    }

    private static func rotated<T>(_ values: [T], by offset: Int) -> [T] {
        guard !values.isEmpty else { return [] }
        let start = max(0, offset) % values.count
        return Array(values[start...]) + Array(values[..<start])
    }

    private static func estimatedMinutes(for item: PracticeItem, fallback: Int = 5) -> Int {
        let values = item.reviews.compactMap { $0.evidence?.minutes }.filter { $0 > 0 }.sorted()
        guard !values.isEmpty else { return fallback }
        let median = values[values.count / 2]
        return Int(min(30, max(1, median)).rounded())
    }

    private static func fits(_ item: PracticeItem, _ availableMinutes: Int?) -> Bool {
        guard let availableMinutes else { return true }
        return estimatedMinutes(for: item) <= availableMinutes
    }

    private static func fallback(_ context: StudyRecommendationContext) -> [(recommendation: StudyRecommendation, score: Int)] {
        let active = context.items.filter { !$0.isRemoved && $0.subject == .general }
        if let item = active.filter({ fits($0, context.availableMinutes) })
            .min(by: { estimatedMinutes(for: $0) < estimatedMinutes(for: $1) }) {
            return [(.init(id: "fallback:" + item.id.uuidString,
                           title: "做一道旧题：\(item.title)",
                           reason: "时间不多，先做一道小题热热身",
                           minutes: estimatedMinutes(for: item), action: .review(item.id)), 5)]
        }
        return [(.init(id: "fallback-browse", title: "浏览课程目录",
                       reason: "随便翻一翻，看到感兴趣的再开始",
                       minutes: 1, action: .browseCourses), 5)]
    }

    private static func jitter(_ id: String, seed: UInt64) -> Int {
        var hash = seed &+ 0x9e3779b97f4a7c15
        for byte in id.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100000001b3
        }
        return Int(hash % 9)
    }
}
