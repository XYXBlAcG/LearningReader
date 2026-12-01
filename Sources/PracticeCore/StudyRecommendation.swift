import Foundation
import AICore

public struct StudyDocumentRef: Equatable, Sendable {
    public let courseID: String
    public let kind: String
    public let path: String
    public let title: String

    public init(courseID: String, kind: String, path: String, title: String) {
        self.courseID = courseID
        self.kind = kind
        self.path = path
        self.title = title
    }

    public var key: String { courseID + ":" + kind + ":" + path }
}

public struct StudyRecommendation: Identifiable, Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case review(UUID)
        case openDocument(StudyDocumentRef)
        case englishReview
        case classroom
        case focus(StudyDocumentRef, minutes: Int)
        case browseCourses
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
    public var bored: Bool
    public var seed: UInt64
    public var now: Date

    public init(items: [PracticeItem] = [], documents: [StudyDocumentRef] = [],
                recentDocumentKeys: Set<String> = [], chaptersDue: [StudyDocumentRef] = [],
                englishDue: Int = 0, classroomDrafts: Int = 0, availableMinutes: Int? = nil,
                bored: Bool = false, seed: UInt64 = 0, now: Date = Date()) {
        self.items = items
        self.documents = documents
        self.recentDocumentKeys = recentDocumentKeys
        self.chaptersDue = chaptersDue
        self.englishDue = englishDue
        self.classroomDrafts = classroomDrafts
        self.availableMinutes = availableMinutes
        self.bored = bored
        self.seed = seed
        self.now = now
    }
}

public enum StudyRecommendationEngine {
    public static func make(_ context: StudyRecommendationContext, limit: Int = 3) -> [StudyRecommendation] {
        var candidates: [(recommendation: StudyRecommendation, score: Int)] = []
        let general = context.items.filter { $0.subject == .general }

        let due = general.filter { !$0.isRemoved && $0.scheduled && $0.card.due <= context.now }
            .sorted { $0.card.due < $1.card.due }
        var duePaths = Set<String>()
        for item in due where duePaths.insert(item.source?.path ?? item.id.uuidString).inserted && duePaths.count <= 1 {
            let overdueDays = max(0, Calendar.current.dateComponents([.day], from: item.card.due, to: context.now).day ?? 0)
            candidates.append((.init(id: "review:" + item.id.uuidString,
                                     title: "复习：\(item.title)",
                                     reason: due.count > 1 ? "今天有 \(due.count) 道到期题，先做这一道" : "今天到期，趁记忆还在",
                                     minutes: 5, action: .review(item.id)),
                               100 + min(10, overdueDays)))
        }

        let weak = general.filter { item in
            !item.isRemoved && !due.contains(where: { $0.id == item.id })
                && (item.mistake || item.reviews.last?.grade == 1 || item.reviews.last?.evidence?.resultCorrect == false)
        }
        if let item = weak.first {
            candidates.append((.init(id: "weak:" + item.id.uuidString,
                                     title: "重做：\(item.title)",
                                     reason: "最近一次评为不会或有错题，先把它弄懂",
                                     minutes: 5, action: .review(item.id)), 70))
        }

        if let chapter = context.chaptersDue.first {
            candidates.append((.init(id: "chapter:" + chapter.key,
                                     title: "回顾：\(chapter.title)",
                                     reason: "章节回顾到期，花几分钟重新过一遍",
                                     minutes: 20, action: .openDocument(chapter)), 62))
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

        let notes = context.documents.filter { $0.kind == "note" }
        let next = notes.first { !context.recentDocumentKeys.contains($0.key) }
            ?? context.documents.first { !context.recentDocumentKeys.contains($0.key) }
        if let next {
            candidates.append((.init(id: "next:" + next.key,
                                     title: "继续读：\(next.title)",
                                     reason: "最近没读这一节，接着往下走一点",
                                     minutes: 20, action: .openDocument(next)), 42))
            candidates.append((.init(id: "focus:" + next.key,
                                     title: "专注读 25 分钟：\(next.title)",
                                     reason: "开一个 25 分钟专注，读完再离开",
                                     minutes: 25, action: .focus(next, minutes: 25)), 48))
        }

        let unexplored = notes.isEmpty ? context.documents : notes
        if !unexplored.isEmpty {
            let random = unexplored[Int(context.seed % UInt64(unexplored.count))]
            candidates.append((.init(id: "random:" + random.key,
                                     title: "随机翻一节：\(random.title)",
                                     reason: "不知道做什么时，随机换一个主题",
                                     minutes: 15, action: .openDocument(random)),
                               context.bored ? 88 : 18))
        }

        if context.documents.isEmpty && due.isEmpty && weak.isEmpty {
            candidates.append((.init(id: "browse",
                                     title: "添加一门课程",
                                     reason: "还没有可学习的课程，先导入课程仓库",
                                     minutes: 1, action: .browseCourses), 10))
        }

        let filtered = candidates.filter { candidate in
            guard let available = context.availableMinutes else { return true }
            return candidate.recommendation.minutes <= available
        }
        let pool = filtered.isEmpty ? fallback(context) : filtered
        return pool.sorted { lhs, rhs in
            let left = lhs.score + jitter(lhs.recommendation.id, seed: context.seed)
            let right = rhs.score + jitter(rhs.recommendation.id, seed: context.seed)
            if left != right { return left > right }
            return lhs.recommendation.id < rhs.recommendation.id
        }.prefix(limit).map(\.recommendation)
    }

    private static func fallback(_ context: StudyRecommendationContext) -> [(recommendation: StudyRecommendation, score: Int)] {
        if let item = context.items.first(where: { $0.subject == .general }) {
            return [(.init(id: "fallback:" + item.id.uuidString,
                           title: "做一道旧题：\(item.title)",
                           reason: "时间不多，先做一道小题热热身",
                           minutes: 1, action: .review(item.id)), 5)]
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
