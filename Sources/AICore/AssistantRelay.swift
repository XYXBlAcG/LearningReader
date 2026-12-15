import Foundation

/// A single question handed from the iPhone assistant to the Mac.
///
/// The relay is deliberately answer-only: the Mac receives text and returns
/// Markdown. It never reads the iPhone's course library, notes or API keys.
public struct AssistantRelayTask: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var createdAt: Date
    public var deviceID: String
    public var prompt: String
    public var document: String?
    public var title: String?
    public var mode: String
    /// Mode-specific values. `cet-import` uses band/year/month/set plus
    /// paperPath, answerPath, audioPath and paperID.
    public var payload: [String: String]?

    public init(id: UUID = UUID(), createdAt: Date = Date(), deviceID: String,
                prompt: String, document: String? = nil, title: String? = nil,
                mode: String = "answer", payload: [String: String]? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.deviceID = deviceID
        self.prompt = prompt
        self.document = document
        self.title = title
        self.mode = mode
        self.payload = payload
    }
}

public struct AssistantRelayResult: Codable, Equatable, Sendable, Identifiable {
    public enum Status: String, Codable, Sendable {
        case done
        case failed
    }

    public var taskID: UUID
    public var status: Status
    public var markdown: String?
    public var error: String?
    public var completedAt: Date
    /// Echoed from the task so the iPhone can show the original question even
    /// after the task file has been removed.
    public var deviceID: String?
    public var prompt: String?
    public var title: String?
    /// Relative paths under `<root>/agent/artifacts/<taskID>/`.
    public var artifacts: [String: String]?
    public var summary: String?
    /// Echoed from the task for CET imports so the iPhone can rebuild the paper input.
    public var payload: [String: String]?
    /// True when the iPhone must show the result before importing it.
    public var requiresApproval: Bool?

    public var id: UUID { taskID }

    public init(taskID: UUID, status: Status, markdown: String? = nil, error: String? = nil,
                completedAt: Date = Date(), deviceID: String? = nil,
                prompt: String? = nil, title: String? = nil,
                artifacts: [String: String]? = nil, summary: String? = nil,
                payload: [String: String]? = nil,
                requiresApproval: Bool? = nil) {
        self.taskID = taskID
        self.status = status
        self.markdown = markdown
        self.error = error
        self.completedAt = completedAt
        self.deviceID = deviceID
        self.prompt = prompt
        self.title = title
        self.artifacts = artifacts
        self.summary = summary
        self.payload = payload
        self.requiresApproval = requiresApproval
    }
}

/// File protocol shared by iPhone and Mac:
/// `<root>/agent/tasks/<id>.json` and `<root>/agent/results/<id>.json`.
/// Writes are atomic, so a reader never sees half a JSON document.
public struct AssistantRelayStore: Sendable {
    public static let tasksPath = "agent/tasks"
    public static let resultsPath = "agent/results"

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public var tasksDirectory: URL {
        root.appendingPathComponent(Self.tasksPath, isDirectory: true)
    }

    public var resultsDirectory: URL {
        root.appendingPathComponent(Self.resultsPath, isDirectory: true)
    }

    public var artifactsDirectory: URL {
        root.appendingPathComponent("agent/artifacts", isDirectory: true)
    }

    public func artifactDirectory(taskID: UUID) -> URL {
        artifactsDirectory.appendingPathComponent(taskID.uuidString.lowercased(), isDirectory: true)
    }

    public func artifactURL(taskID: UUID, name: String) -> URL? {
        guard Self.validArtifactName(name) else { return nil }
        return artifactDirectory(taskID: taskID).appendingPathComponent(name)
    }

    public func prepare() throws {
        try FileManager.default.createDirectory(at: tasksDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: resultsDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: artifactsDirectory, withIntermediateDirectories: true)
    }

    /// Writes an artifact next to the result. `name` must be a single file name.
    @discardableResult
    public func writeArtifact(data: Data, name: String, taskID: UUID) throws -> URL {
        guard Self.validArtifactName(name) else {
            throw AssistantRelayStoreError.invalidArtifactName(name)
        }
        try prepare()
        let directory = artifactDirectory(taskID: taskID)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try data.write(to: url, options: [.atomic])
        return url
    }

    private static func validArtifactName(_ name: String) -> Bool {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\"),
              name != ".", name != ".." else { return false }
        return URL(fileURLWithPath: name).lastPathComponent == name
    }

    @discardableResult
    public func enqueue(_ task: AssistantRelayTask) throws -> URL {
        try prepare()
        let url = tasksDirectory.appendingPathComponent(task.id.uuidString.lowercased() + ".json")
        try Self.encoder.encode(task).write(to: url, options: [.atomic])
        return url
    }

    public func loadTasks() throws -> [AssistantRelayTask] {
        try load(AssistantRelayTask.self, from: tasksDirectory)
            .sorted { $0.createdAt < $1.createdAt }
    }

    @discardableResult
    public func writeResult(_ result: AssistantRelayResult) throws -> URL {
        try prepare()
        let url = resultsDirectory.appendingPathComponent(result.taskID.uuidString.lowercased() + ".json")
        try Self.encoder.encode(result).write(to: url, options: [.atomic])
        return url
    }

    public func loadResults() throws -> [AssistantRelayResult] {
        try load(AssistantRelayResult.self, from: resultsDirectory)
            .sorted { $0.completedAt < $1.completedAt }
    }

    public func removeTask(id: UUID) throws {
        let url = tasksDirectory.appendingPathComponent(id.uuidString.lowercased() + ".json")
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    public func removeResult(id: UUID) throws {
        let url = resultsDirectory.appendingPathComponent(id.uuidString.lowercased() + ".json")
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    private func load<T: Decodable>(_ type: T.Type, from directory: URL) throws -> [T] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )
        .filter { $0.pathExtension.lowercased() == "json" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var values: [T] = []
        for url in urls {
            guard let data = try? Data(contentsOf: url) else { continue }
            guard let value = try? Self.decoder.decode(type, from: data) else { continue }
            values.append(value)
        }
        return values
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

public enum AssistantRelayStoreError: LocalizedError {
    case invalidArtifactName(String)

    public var errorDescription: String? {
        switch self {
        case .invalidArtifactName(let name):
            return "接力产物文件名无效：\(name)"
        }
    }
}
