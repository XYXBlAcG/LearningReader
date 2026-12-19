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
    public var courseTitles: [String: String]
    public var documentTitles: [String: String]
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
                courseTitles: [String: String] = [:], documentTitles: [String: String] = [:],
                recentDocumentKeys: Set<String> = [], chaptersDue: [StudyDocumentRef] = [],
                englishDue: Int = 0, classroomDrafts: Int = 0, availableMinutes: Int? = nil,
                seed: UInt64 = 0, now: Date = Date(), rotation: Int = 0,
                currentDocumentKey: String? = nil, followUp: StudyFollowUpPrompt? = nil) {
        self.items = items
        self.documents = documents
        self.courseTitles = courseTitles
        self.documentTitles = documentTitles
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
            let detail = cue.map { "上次卡在：\($0)" } ?? "今天到期"
            candidates.append((.init(id: "review:" + item.id.uuidString,
                                     title: "复习：" + titledItem(item),
                                     reason: joinedReason([sourceContext(for: item, context: context), detail]),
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
            let detail = cue.map { "上次卡在：\($0)" } ?? "上次没做对，再练一遍"
            candidates.append((.init(id: "weak:" + item.id.uuidString,
                                     title: "重做：" + titledItem(item),
                                     reason: joinedReason([sourceContext(for: item, context: context), detail]),
                                     minutes: estimatedMinutes(for: item), action: .review(item.id)), 70 - offset * 10))
        }

        if let followUp = context.followUp {
            candidates.append((.init(id: "followup:" + followUp.id,
                                     title: "再练一题：\(followUp.title)",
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

    private static func titledItem(_ item: PracticeItem) -> String {
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let number = item.source?.questionNumber ?? questionNumber(in: title)
        let snippet = questionSnippet(item.question)
        if isGenericTitle(title) {
            if let number {
                if snippet.isEmpty { return "第 \(number) 题" }
                let prefix = "第 \(number) 题"
                return snippet.hasPrefix(prefix) ? snippet : prefix + "：" + snippet
            }
            if !snippet.isEmpty { return snippet }
            return title.isEmpty ? "未命名题目" : title
        }
        return title
    }

    private static func sourceContext(for item: PracticeItem, context: StudyRecommendationContext) -> String? {
        guard let source = item.source else { return nil }
        let location = [courseTitle(for: source, context: context), documentTitle(for: source, context: context)]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "：")
        return location.isEmpty ? nil : location
    }

    private static func joinedReason(_ parts: [String?]) -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "；")
    }

    private static func courseTitle(for source: StudySource, context: StudyRecommendationContext) -> String? {
        let value = context.courseTitles[source.courseID]
            ?? (source.courseKey.isEmpty ? nil : context.courseTitles[source.courseKey])
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func documentTitle(for source: StudySource, context: StudyRecommendationContext) -> String? {
        let key = [source.courseID, source.kind, source.path].joined(separator: ":")
        if let title = context.documentTitles[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return title
        }
        if let title = context.documents.first(where: {
            $0.courseID == source.courseID && $0.kind == source.kind && $0.path == source.path
        })?.title.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return title
        }
        let name = source.path.split(separator: "/").last.map(String.init) ?? source.path
        guard !name.isEmpty else { return nil }
        let stem = name.hasSuffix(".md") ? String(name.dropLast(3)) : name
        let stripped = stem.replacingOccurrences(of: #"^\d+(?:-\d+)*[-.]?"#, with: "", options: .regularExpression)
        return stripped.isEmpty ? stem : stripped
    }

    private static func isGenericTitle(_ title: String) -> Bool {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty || text == "选择题" || text == "题目" || text == "题" { return true }
        if text.allSatisfy(\.isNumber) { return true }
        if let number = questionNumber(in: text), text.count <= String(number).count + 4 { return true }
        return text.hasPrefix("第") && text.contains("题") && text.allSatisfy { $0.isNumber || "第题 ".contains($0) }
    }

    private static func questionNumber(in raw: String) -> Int? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("第") {
            let rest = text.dropFirst().drop(while: \.isWhitespace)
            let digits = rest.prefix(while: \.isNumber)
            guard !digits.isEmpty, let number = Int(digits) else { return nil }
            let after = rest.dropFirst(digits.count).drop(while: \.isWhitespace)
            return after.first == "题" ? number : nil
        }
        let digits = text.prefix(while: \.isNumber)
        guard !digits.isEmpty, let number = Int(digits) else { return nil }
        let after = text.dropFirst(digits.count).drop(while: \.isWhitespace)
        guard let first = after.first, ".．、:：)）".contains(first) else { return nil }
        return number
    }

    private static func questionSnippet(_ raw: String) -> String {
        var text = raw
            .replacingOccurrences(of: #"!\[[^\]]*\]\([^)]*\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"来源编号\s*[:：]?\s*[A-Za-z]?\d+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\$\$[\s\S]*?\$\$"#, with: "…", options: .regularExpression)
            .replacingOccurrences(of: #"\$[^$\n]*?\$"#, with: "…", options: .regularExpression)
            .replacingOccurrences(of: #"\\\([\s\S]*?\\\)"#, with: "…", options: .regularExpression)
            .replacingOccurrences(of: #"\\\[[\s\S]*?\\\]"#, with: "…", options: .regularExpression)
            .replacingOccurrences(of: #"[*_`#>]+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\\[a-zA-Z]+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[$\\{}^]+"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let number = questionNumber(in: text) {
            if text.hasPrefix("第") {
                let digits = text.dropFirst().drop(while: \.isWhitespace).prefix(while: \.isNumber)
                let afterDigits = text.dropFirst().drop(while: \.isWhitespace).dropFirst(digits.count)
                    .drop(while: \.isWhitespace)
                if afterDigits.hasPrefix("题") {
                    text = String(afterDigits.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            } else {
                let prefix = "\(number)."
                if let range = text.range(of: prefix) { text.removeSubrange(range) }
            }
        }
        text = text
            .replacingOccurrences(of: #"…+"#, with: "…", options: .regularExpression)
            .replacingOccurrences(of: #"\s*…\s*"#, with: "…", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ·•-—:：;；,，、"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.contains(where: { $0.isLetter || $0.isNumber }) else { return "" }
        let limit = 26
        return text.count > limit ? String(text.prefix(limit)) + "…" : text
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
                           title: "做一道旧题：" + titledItem(item),
                           reason: joinedReason([sourceContext(for: item, context: context), "时间不多，先做一道小题热热身"]),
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
