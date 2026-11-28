import Foundation
import LearningCore

struct EnglishGenerationTopic: Hashable, Sendable {
    let id: String
    let title: String
    let english: String
    let minimumLevel: Int
    let supportsPassage: Bool

    static let catalog: [Self] = [
        ("campus-library", "校园图书馆开放时间", "campus library opening hours", 0, true),
        ("bike-parking", "校园自行车停车", "campus bicycle parking", 0, true),
        ("campus-club", "新生社团报名", "joining a student club", 0, true),
        ("food-labels", "食品标签", "food labels", 0, false),
        ("train-signs", "火车站指引", "train station signs", 0, false),
        ("lost-property", "失物招领", "lost and found", 0, false),
        ("neighborhood-gardens", "社区菜园", "community gardens", 0, true),
        ("museum-volunteers", "博物馆志愿者", "museum volunteers", 0, true),
        ("repair-cafes", "社区维修咖啡馆", "repair cafés", 0, true),
        ("city-night-buses", "城市夜间公交", "night buses", 0, true),
        ("canteen-waste", "食堂减少食物浪费", "canteen food waste", 0, true),
        ("student-budget", "大学生每月预算", "student budgeting", 0, true),
        ("micro-habits", "建立日常微习惯", "building micro habits", 0, true),
        ("morning-light", "晨间光照与睡眠", "morning light and sleep", 0, true),
        ("urban-birds", "城市鸟类观察", "urban birdwatching", 0, true),
        ("public-signs", "公共场所标识设计", "public sign design", 0, false),
        ("bilingual-books", "社区双语读物", "bilingual community books", 0, true),
        ("podcast-translation", "播客字幕与翻译", "podcast subtitles", 0, true),
        ("rain-gardens", "雨水花园与城市排水", "rain gardens", 1, true),
        ("citizen-science", "公众参与科学调查", "citizen science", 1, true),
        ("food-packaging", "可循环使用的食品包装", "reusable food packaging", 1, true),
        ("urban-heat", "街道树荫与城市热岛", "urban heat islands", 1, true),
        ("hybrid-teams", "混合办公团队沟通", "hybrid team communication", 1, true),
        ("theater-access", "剧院无障碍设计", "accessible theaters", 1, true),
        ("quiet-cities", "城市公共空间的噪声治理", "public noise management", 1, true),
        ("seed-banks", "种子库与生物多样性", "seed banks", 1, true),
        ("public-wifi", "公共 Wi-Fi 与数字接入", "public Wi-Fi access", 1, true),
        ("pollinator-corridors", "城市传粉昆虫走廊", "pollinator corridors", 1, true),
        ("local-journalism", "社区新闻的生存方式", "local journalism", 1, true),
        ("apprenticeships", "青年学徒制", "youth apprenticeships", 1, true),
        ("digital-archives", "地方档案数字化", "digital local archives", 1, true),
        ("recruiting-bias", "招聘中的算法偏差", "algorithmic hiring bias", 2, true),
        ("right-to-repair", "电子产品的维修权", "right to repair", 2, true),
        ("open-science", "科研复现与开放数据", "research reproducibility", 2, true),
        ("dynamic-pricing", "公共服务的动态定价", "dynamic pricing in public services", 2, true),
        ("attention-economy", "注意力经济与媒体设计", "attention economy", 2, true),
        ("language-revival", "濒危语言的复兴", "endangered language revitalization", 2, true),
        ("care-economy", "照护劳动的社会价值", "social value of care work", 2, true)
    ].map { Self(id: $0.0, title: $0.1, english: $0.2, minimumLevel: $0.3, supportsPassage: $0.4) }

    static func candidates(difficulty: String, counts: [String: Int]) -> [Self] {
        let level = difficulty == "基础" ? 0 : ["六级", "提高", "较难"].contains(difficulty) ? 2 : 1
        let requiresPassage = ["bankChoice", "readingResponse"].contains { counts[$0, default: 0] > 0 }
        return catalog.filter { $0.minimumLevel <= level && (!requiresPassage || $0.supportsPassage) }
    }

    static func identified(in texts: [String]) -> Set<String> {
        Set(catalog.filter { topic in
            texts.contains { $0.localizedStandardContains(topic.title) || $0.localizedStandardContains(topic.english) }
        }.map(\.id))
    }
}

@MainActor
struct EnglishThemeHistory {
    private struct Entry: Codable {
        let course: String
        let topic: String
        var finished: Date?
    }

    static let shared = Self(url: URL.applicationSupportDirectory.appendingPathComponent("LearningReader/EnglishGeneration/themes.json"))
    let url: URL

    func reserve(id: UUID, course: String, candidates: [EnglishGenerationTopic], usedInCourse: Set<String>) throws -> EnglishGenerationTopic {
        var entries = try load()
        if let entry = entries[id], let topic = EnglishGenerationTopic.catalog.first(where: { $0.id == entry.topic }) {
            return topic
        }
        let previous = entries.values.filter { $0.course == course }
        let occupied = Set(previous.filter { $0.finished == nil }.map(\.topic))
        let available = candidates.filter { !occupied.contains($0.id) }
        let dates = Dictionary(previous.compactMap { entry in entry.finished.map { (entry.topic, $0) } },
                               uniquingKeysWith: { max($0, $1) })
        let unseen = candidates.filter { dates[$0.id] == nil && !usedInCourse.contains($0.id) }
        let choice = unseen.isEmpty ? available.min(by: {
            (dates[$0.id] ?? .distantPast) < (dates[$1.id] ?? .distantPast)
        }) : unseen.filter { !occupied.contains($0.id) }.randomElement()
        guard let topic = choice else { throw ReaderError.course("适合这套题的主题都在生成中，请稍后再试。") }
        entries[id] = Entry(course: course, topic: topic.id, finished: nil)
        try save(entries)
        return topic
    }

    func finish(_ id: UUID, date: Date = .now) throws {
        var entries = try load()
        guard let entry = entries[id], entry.finished == nil else { return }
        entries[id]?.finished = date
        try save(entries)
    }

    func discardReservation(_ id: UUID) throws {
        var entries = try load()
        guard let entry = entries[id], entry.finished == nil else { return }
        entries[id] = nil
        try save(entries)
    }

    private func load() throws -> [UUID: Entry] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        return try JSONDecoder().decode([UUID: Entry].self, from: Data(contentsOf: url))
    }

    private func save(_ entries: [UUID: Entry]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(entries).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
