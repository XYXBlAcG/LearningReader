import AppIntents
import Foundation
import AICore
import PracticeCore

@MainActor
enum ZhixuStudyServices {
    static let model = ReaderModel()
    static let ai = AIWorkspace()
    static let journal = LearningJournal()
}

enum ZhixuIntentRoute: String, Sendable {
    case review, classroomOrganize
}

enum ZhixuIntentBridge {
    static let commandKey = "zhixu.pendingAgentCommand"
    static let commandNotification = Notification.Name("zhixu.agent.command")
    static let routeKey = "zhixu.pendingRoute"
    static let routeNotification = Notification.Name("zhixu.route")

    static func deliver(_ command: String) {
        UserDefaults.standard.set(command, forKey: commandKey)
        NotificationCenter.default.post(name: commandNotification, object: command)
    }

    static func request(_ route: ZhixuIntentRoute) {
        UserDefaults.standard.set(route.rawValue, forKey: routeKey)
        NotificationCenter.default.post(name: routeNotification, object: route.rawValue)
    }

    static func takePendingRoute() -> ZhixuIntentRoute? {
        guard let value = UserDefaults.standard.string(forKey: routeKey) else { return nil }
        UserDefaults.standard.removeObject(forKey: routeKey)
        return ZhixuIntentRoute(rawValue: value)
    }
}

struct CreateAgentNoteIntent: AppIntent {
    static var title: LocalizedStringResource = "创建知序笔记"
    static var description = IntentDescription("在知序中创建一条 AI 笔记。")

    @Parameter(title: "标题")
    var title: String

    @Parameter(title: "正文")
    var body: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try BetaConsent.requireAcceptance()
        let now = Date().timeIntervalSince1970
        var dates = (UserDefaults.standard.array(forKey: "agentIntentCreateDates") as? [Double] ?? []).filter { now - $0 < 60 }
        if dates.count >= 5 {
            let approved = await ApprovalCenter.shared.request(.init(kind: .bulkCreate, title: "批量创建笔记", detail: "一分钟内已通过 App Intents 创建 \(dates.count) 条笔记，是否继续？", count: dates.count + 1))
            guard approved else { return .result(dialog: "需要批准，请在知序中操作。") }
            dates = []
        }
        dates.append(now)
        UserDefaults.standard.set(dates, forKey: "agentIntentCreateDates")
        guard let note = AgentNoteStore.shared.create(title: title, body: body) else{return .result(dialog:"保存失败，请在知序中查看错误") }
        return .result(dialog: "已创建笔记：\(note.title)\nID：\(note.id.uuidString)")
    }
}

struct AppendAgentNoteIntent: AppIntent {
    static var title: LocalizedStringResource = "追加知序笔记"
    static var description = IntentDescription("向一条知序 AI 笔记追加 Markdown 内容。")

    @Parameter(title: "笔记 ID 或标题")
    var note: String

    @Parameter(title: "追加内容")
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try BetaConsent.requireAcceptance()
        guard let target = AgentNoteStore.shared.find(note) else {
            return .result(dialog: "没有找到笔记：\(note)")
        }
        let approved = await ApprovalCenter.shared.request(.init(kind: .modify, title: "追加知序笔记", detail: "\(target.title)\n\(String(text.prefix(500)))", count: 1))
        guard approved else { return .result(dialog: "需要批准，请在知序中操作。") }
        let updated = AgentNoteStore.shared.append(id: target.id, text: text)
        return .result(dialog: updated == nil ? "追加失败" : "已追加到：\(updated!.title)\nID：\(updated!.id.uuidString)")
    }
}

struct SearchAgentNotesIntent: AppIntent {
    static var title: LocalizedStringResource = "搜索知序笔记"
    static var description = IntentDescription("搜索知序中的 AI 笔记。")

    @Parameter(title: "关键词")
    var query: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try BetaConsent.requireAcceptance()
        let matches = AgentNoteStore.shared.search(query)
        guard !matches.isEmpty else { return .result(dialog: "没有匹配的笔记。") }
        let text = matches.prefix(10).map { "\($0.title)（\($0.id.uuidString)）" }.joined(separator: "\n")
        return .result(dialog: "\(text)")
    }
}

struct RunAgentIntent: AppIntent {
    static var title: LocalizedStringResource = "运行知序 Agent"
    static var description = IntentDescription("打开知序 Agent，并带入一条任务命令。")
    static var openAppWhenRun = true

    @Parameter(title: "任务")
    var command: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try BetaConsent.requireAcceptance()
        ZhixuIntentBridge.deliver(command)
        return .result(dialog: "已打开知序 Agent。")
    }
}


struct StartTodayReviewIntent: AppIntent {
    static var title: LocalizedStringResource = "开始今日复习"
    static var description = IntentDescription("打开知序并进入今天的到期复习；没有到期内容时给出提示。")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try BetaConsent.requireAcceptance()
        ZhixuIntentBridge.request(.review)
        return .result(dialog: "正在打开今日复习。")
    }
}

private actor IntentTextBuffer {
    private var text = ""
    func set(_ value: String) { text = value }
    func value() -> String { text }
}

struct AskZhixuIntent: AppIntent {
    static var title: LocalizedStringResource = "问知序"
    static var description = IntentDescription("向知序的 AI 助手提问并返回简短回答，不打开 App、不执行工具。")
    static var openAppWhenRun = false

    @Parameter(title: "问题")
    var question: String

    static var parameterSummary: some ParameterSummary {
        Summary("问知序 \(\.$question)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try BetaConsent.requireAcceptance()
        let workspace = ZhixuStudyServices.ai
        let value = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return .result(dialog: "请先填写问题。") }
        guard let profile = workspace.settings.profile(forImage: false) else {
            return .result(dialog: "还没有可用的文字模型，请先在知序的 AI 设置中配置。")
        }
        let system = "你是知序学习助手。只回答用户当前的问题，不执行工具操作，不输出 JSON，不重复整篇正文。\n\n"
            + workspace.settings.teachingRules + "\n\n" + workspace.settings.formulaRules
        let sessionID = UUID()
        let request = AIRequest(profile: profile, key: try workspace.key(for: profile), system: system,
                                messages: [.init(role: .user, text: value)], sessionID: sessionID.uuidString)
        let buffer = IntentTextBuffer()
        do {
            let usage = try await AIClient().generate(request, onText: { text in await buffer.set(text) })
            if let usage { workspace.recordUsage(usage, profile: profile, sessionID: sessionID, versionID: UUID()) }
            let answer = await buffer.value().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !answer.isEmpty else { return .result(dialog: "没有获得回答，请稍后再试。") }
            return .result(dialog: "\(String(answer.prefix(1200)))")
        } catch {
            return .result(dialog: "提问失败：\(error.localizedDescription)")
        }
    }
}

struct OrganizeTodayClassroomIntent: AppIntent {
    static var title: LocalizedStringResource = "整理今日课堂"
    static var description = IntentDescription("打开知序并开始整理今天的课堂资料，完成后可导出课堂压缩包。")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try BetaConsent.requireAcceptance()
        ZhixuIntentBridge.request(.classroomOrganize)
        return .result(dialog: "已打开知序，开始整理今天的课堂资料。")
    }
}

struct ScheduledStudyEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "知序定时任务"
    static let defaultQuery = ScheduledStudyQuery()

    let id: UUID
    let title: String
    let detail: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(detail)")
    }
}

struct ScheduledStudyQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [ScheduledStudyEntity] {
        let values = try await suggestedEntities()
        return identifiers.compactMap { id in values.first { $0.id == id } }
    }

    @MainActor
    func suggestedEntities() async throws -> [ScheduledStudyEntity] {
        let courses = try ZhixuStudyServices.model.installedCourses()
        let titles = Dictionary(courses.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "zh_CN")
        let weekdayNames = calendar.shortWeekdaySymbols
        return WeeklyPracticeWorkspace.shared.schedules.filter(\.enabled).map { schedule in
            let weekdays = schedule.weekdays.count == 7 ? "每天" : weekdayNames.enumerated().compactMap {
                schedule.weekdays.contains($0.offset + 1) ? $0.element : nil
            }.joined(separator: "、")
            let time = String(format: "%02d:%02d", schedule.hour, schedule.minute)
            let topic = schedule.randomEnglishTheme == true ? "随机不重复" : schedule.scope
            let title = [schedule.kind.title, titles[schedule.courseID] ?? "", topic].filter { !$0.isEmpty }.joined(separator: " · ")
            return .init(id: schedule.id, title: title, detail: "\(weekdays) \(time) · \(schedule.timeZoneID)")
        }
    }
}

struct RunScheduledStudyIntent: AppIntent {
    static let title: LocalizedStringResource = "运行指定的定时任务"
    static let description = IntentDescription("运行所选知序定时任务。同一期已有结果时沿用结果，生成中断时继续已有进度。")

    @Parameter(title: "定时任务")
    var schedule: ScheduledStudyEntity

    static var parameterSummary: some ParameterSummary { Summary("运行 \(\.$schedule)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try BetaConsent.requireAcceptance()
        let message = try await WeeklyPracticeWorkspace.shared.runShortcut(schedule.id, model: ZhixuStudyServices.model,
                                                                            ai: ZhixuStudyServices.ai, journal: ZhixuStudyServices.journal)
        return .result(dialog: "\(message)")
    }
}

struct OpenLatestGeneratedStudyIntent: AppIntent {
    static let title: LocalizedStringResource = "打开最新生成的练习"
    static let description = IntentDescription("在知序中打开最近生成完成的数学或英语练习、试卷。")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try BetaConsent.requireAcceptance()
        let tasks = AssistantBackgroundTasks.shared
        guard let result = GeneratedStudyResult.latest(runs: WeeklyPracticeWorkspace.shared.runs, activities: tasks.activities) else {
            return .result(dialog: "还没有已完成的练习或试卷。")
        }
        tasks.notificationDestination = result.destination
        return .result(dialog: "已打开最新生成的练习。")
    }
}

struct ZhixuShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CreateAgentNoteIntent(),
            phrases: ["用\(.applicationName)创建笔记", "在\(.applicationName)新建笔记"],
            shortTitle: "创建笔记",
            systemImageName: "note.text"
        )
        AppShortcut(
            intent: SearchAgentNotesIntent(),
            phrases: ["在\(.applicationName)搜索笔记"],
            shortTitle: "搜索笔记",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: RunAgentIntent(),
            phrases: ["让\(.applicationName)整理笔记", "运行\(.applicationName) Agent"],
            shortTitle: "运行 Agent",
            systemImageName: "sparkles"
        )
        AppShortcut(
            intent: RunScheduledStudyIntent(),
            phrases: ["用\(.applicationName)运行定时任务"],
            shortTitle: "运行指定的定时任务",
            systemImageName: "clock.arrow.circlepath"
        )
        AppShortcut(
            intent: OpenLatestGeneratedStudyIntent(),
            phrases: ["打开\(.applicationName)最新生成的练习"],
            shortTitle: "打开最新生成的练习",
            systemImageName: "doc.text"
        )
        AppShortcut(
            intent: StartTodayReviewIntent(),
            phrases: ["开始\(.applicationName)今日复习", "用\(.applicationName)复习"],
            shortTitle: "开始今日复习",
            systemImageName: "star"
        )
        AppShortcut(
            intent: AskZhixuIntent(),
            phrases: ["问\(.applicationName)一个问题", "问\(.applicationName)"],
            shortTitle: "问知序",
            systemImageName: "sparkles"
        )
        AppShortcut(
            intent: OrganizeTodayClassroomIntent(),
            phrases: ["用\(.applicationName)整理今日课堂"],
            shortTitle: "整理今日课堂",
            systemImageName: "text.book.closed"
        )
    }
}
