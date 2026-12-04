import Foundation
import AICore
import LearningCore

struct DesktopAgentReference: Codable, Equatable, Identifiable, Sendable {
    let target: ReaderDocumentTarget
    let label: String
    let excerpt: String
    var id: String { target.id }
}

struct DesktopAgentDraft: Codable, Identifiable, Sendable {
    let id: UUID
    let title: String
    let targetPath: String
    var applied = false
    var refreshIssue: String?
}

struct DesktopAgentToolOutcome: Sendable {
    let result: AgentToolResult
    var references: [DesktopAgentReference] = []
    var draft: DesktopAgentDraft?
}

struct DesktopAgentTools: Sendable {
    static let definitions = [
        AgentToolDefinition("list_files", "列出本课程文件，可按标题筛选", ["query", "offset", "limit"]),
        .init("search_course", "搜索课程正文，返回带锚点的出处", ["query", "offset", "limit"], required: ["query"]),
        .init("read_file", "分页阅读指定课程文件", ["path", "offset", "limit"], required: ["path"]),
        .init("read_tool_result", "读取本轮已执行工具的详细结果", ["id", "offset", "limit"], required: ["id"], scope: .context),
        .init("propose_exercise", "暂存一份待审习题 Markdown，包含题目与参考答案。targetPath 用课程内练习目录的相对路径", ["title", "targetPath", "body"], required: ["title", "targetPath", "body"], effect: .write)
    ]

    let source: CourseSource
    let snapshot: CourseSnapshot
    let staging: AgentStagingStore
    private let navigation: CourseNavigationIndex
    private let search: CourseSearchIndex

    init(source: CourseSource, snapshot: CourseSnapshot, staging: AgentStagingStore) throws {
        self.source = source
        self.snapshot = snapshot
        self.staging = staging
        guard let entries = snapshot.course.indices["index.json"],
              let index = snapshot.course.indices["search-index.json"] else { throw ReaderError.invalidIndex }
        navigation = try CourseNavigationIndex(data: entries)
        search = try CourseSearchIndex(data: index, documents: snapshot.course.documents)
    }

    func execute(_ call: AgentToolCall, task: DesktopAgentTask, callID: String) throws -> DesktopAgentToolOutcome {
        try AgentToolDefinition.validate(name: call.tool, arguments: call.arguments, using: Self.definitions)
        guard task.courseID == source.id, let context = task.context else { throw ReaderError.invalidPath }
        let offset = Int(call.arguments["offset"] ?? "") ?? 0
        let limit = Int(call.arguments["limit"] ?? "")
        switch call.tool {
        case "list_files":
            let query = call.arguments["query"] ?? ""
            let matches = navigation.items.filter {
                query.isEmpty || $0.label.localizedStandardContains(query) || $0.target.path.localizedStandardContains(query)
            }
            let size = min(limit ?? 24, 40)
            let items = matches.dropFirst(offset).prefix(size).map { ["path": $0.target.path, "label": $0.label] }
            return .init(result: .ok(try Self.json(["items": items, "total": matches.count,
                                                   "nextOffset": offset + items.count < matches.count ? offset + items.count as Any : NSNull()])))
        case "search_course":
            let matches = search.results(for: call.arguments["query"] ?? "", limit: navigation.items.count)
            let size = min(limit ?? 12, 24)
            let references = matches.dropFirst(offset).prefix(size).map {
                DesktopAgentReference(target: .init(kind: $0.kind, path: $0.path, anchor: $0.anchor ?? ""),
                                      label: [$0.documentLabel, $0.heading].compactMap { $0 }.joined(separator: " · "), excerpt: $0.snippet ?? "")
            }
            let items = references.map { ["label": $0.label, "path": $0.target.path, "anchor": $0.target.anchor, "excerpt": $0.excerpt] }
            return .init(result: .ok(try Self.json(["items": items, "total": matches.count,
                                                   "nextOffset": offset + items.count < matches.count ? offset + items.count as Any : NSNull()])), references: references)
        case "read_file":
            guard let path = call.arguments["path"], let document = snapshot.course.documents.first(where: { $0.path == path }) else {
                throw ReaderError.invalidPath
            }
            let text = String(document.source.dropFirst(offset).prefix(min(limit ?? 5200, 8000)))
            let count = document.source.count
            let target = task.document.flatMap { $0.path == path ? $0 : nil } ?? .init(kind: document.kind, path: path)
            let label = navigation.items.first { $0.target.path == path }?.label ?? path
            let reference = DesktopAgentReference(target: target, label: label, excerpt: String(text.prefix(180)))
            return .init(result: .ok(try Self.json(["path": path, "anchor": target.anchor, "text": text,
                "totalCharacters": count, "nextOffset": offset + text.count < count ? offset + text.count as Any : NSNull()])), references: [reference])
        case "read_tool_result":
            return .init(result: .ok(try context.readResult(id: call.arguments["id"] ?? "", offset: offset, limit: limit ?? 4600)))
        case "propose_exercise":
            guard task.draft?.applied != false else { throw ReaderError.course("当前已有待审草稿。请先完成这轮会话。") }
            guard let title = call.arguments["title"], let path = call.arguments["targetPath"], let body = call.arguments["body"],
                  title.count <= 120, body.utf8.count <= 256_000, body.contains("## 参考答案") else {
                throw ReaderError.course("请提供习题标题、完整 Markdown 和“参考答案”章节。")
            }
            try CourseFileWriter.validate(path: path, manifest: snapshot.course.manifest, excluding: source.configuration.excluding)
            guard !snapshot.course.documents.contains(where: { $0.path.caseInsensitiveCompare(path) == .orderedSame }) else {
                throw ReaderError.course("目标文件已存在，请为练习选择新路径。")
            }
            let id = AgentOperationID.uuid(taskID: context.id, callID: callID)
            let output = try staging.stage(id: id, title: title, body: body)
            return .init(result: .ok(try Self.json(["artifactID": output.id.uuidString, "targetPath": path, "status": "待用户审阅"])),
                         draft: .init(id: output.id, title: title, targetPath: path))
        default:
            throw ReaderError.course("此工具不可用。")
        }
    }

    private static func json(_ payload: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), as: UTF8.self)
    }
}
