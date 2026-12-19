import Foundation
import AICore

struct MacTaskRecord: Codable, Identifiable, Equatable, Sendable {
    enum Source: String, Codable, Sendable {
        case relay
        case local

        var title: String {
            switch self {
            case .relay: return "来自 iPhone"
            case .local: return "本机任务"
            }
        }
    }

    enum Status: String, Codable, Sendable {
        case queued
        case running
        case completed
        case failed
        case cancelled

        var title: String {
            switch self {
            case .queued: return "排队中"
            case .running: return "处理中"
            case .completed: return "已完成"
            case .failed: return "失败"
            case .cancelled: return "已取消"
            }
        }

        var isActive: Bool { self == .queued || self == .running }
    }

    var id: UUID
    var source: Source
    var mode: String
    var title: String
    var prompt: String
    var courseID: String?
    var courseTitle: String?
    var cli: String?
    var conversationID: String?
    var hintTier: String?
    var status: Status
    var phaseText: String
    var partialMarkdown: String
    var summary: String
    var log: String
    var steps: [String]
    var changedFiles: [String]
    var error: String?
    var deviceID: String?
    var createdAt: Date
    var updatedAt: Date
    var completedAt: Date?

    init(id: UUID, source: Source, mode: String, title: String, prompt: String,
         courseID: String? = nil, courseTitle: String? = nil, cli: String? = nil,
         conversationID: String? = nil, hintTier: String? = nil, deviceID: String? = nil,
         createdAt: Date = Date()) {
        self.id = id
        self.source = source
        self.mode = mode
        self.title = title
        self.prompt = prompt
        self.courseID = courseID
        self.courseTitle = courseTitle
        self.cli = cli
        self.conversationID = conversationID
        self.hintTier = hintTier
        self.status = .queued
        self.phaseText = "等待处理"
        self.partialMarkdown = ""
        self.summary = ""
        self.log = ""
        self.steps = []
        self.changedFiles = []
        self.error = nil
        self.deviceID = deviceID
        self.createdAt = createdAt
        self.updatedAt = createdAt
        self.completedAt = nil
    }

    init(task: AssistantRelayTask, source: Source, title: String? = nil, cli: String? = nil) {
        let fallback: String
        switch task.mode {
        case "course-task":
            fallback = task.courseTitle?.isEmpty == false ? "课程任务：\(task.courseTitle ?? "")" : "课程任务"
        case "cet-import":
            fallback = task.title?.isEmpty == false ? task.title ?? "准备真题" : "准备真题"
        default:
            fallback = task.title?.isEmpty == false ? task.title ?? "问 AI" : String(task.prompt.prefix(40))
        }
        self.init(id: task.id, source: source, mode: task.mode,
                  title: title ?? fallback, prompt: task.prompt,
                  courseID: task.courseID, courseTitle: task.courseTitle,
                  cli: cli ?? task.cli, conversationID: task.conversationID,
                  hintTier: task.hintTier, deviceID: task.deviceID,
                  createdAt: task.createdAt)
    }

    var modeTitle: String {
        switch mode {
        case "answer": return "Ask AI"
        case "course-task": return "课程任务"
        case "cet-import": return "真题准备"
        default: return mode
        }
    }

    var statusTitle: String {
        if status == .running, !phaseText.isEmpty { return phaseText }
        return status.title
    }
}

struct MacTaskHistoryStore: Sendable {
    let url: URL

    init(url: URL? = nil) {
        if let url {
            self.url = url
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.url = support.appendingPathComponent("LearningReader/MacTasks/history.json")
        }
    }

    func load() -> [MacTaskRecord] {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let records = try? JSONDecoder().decode([MacTaskRecord].self, from: data) else {
            return []
        }
        return records
    }

    func save(_ records: [MacTaskRecord]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(records).write(to: url, options: [.atomic])
    }
}
