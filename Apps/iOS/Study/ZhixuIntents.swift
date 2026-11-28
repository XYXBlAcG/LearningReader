import AppIntents
import Foundation
import PracticeCore

@MainActor
enum ZhixuStudyServices {
    static let model = ReaderModel()
    static let ai = AIWorkspace()
    static let journal = LearningJournal()
}

enum ZhixuIntentBridge {
    static let commandKey = "zhixu.pendingAgentCommand"
    static let commandNotification = Notification.Name("zhixu.agent.command")

    static func deliver(_ command: String) {
        UserDefaults.standard.set(command, forKey: commandKey)
        NotificationCenter.default.post(name: commandNotification, object: command)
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
        ZhixuIntentBridge.deliver(command)
        return .result(dialog: "已打开知序 Agent。")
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
    }
}
