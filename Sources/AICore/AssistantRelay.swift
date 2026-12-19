import Foundation

/// A single task handed from the iPhone assistant to the Mac.
///
/// Tasks never contain API keys or Mac filesystem paths. The answer mode asks
/// the Mac to reply using the Mac's own configured AI profile; `course-task`
/// points at a Mac-local course published in presence; `cet-import` stages CET
/// files in the shared relay folder for the iPhone to approve.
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
    /// iPhone conversation that should receive the Mac answer.
    public var conversationID: String?
    /// Selected hint tier raw value. The Mac puts its instruction in the
    /// system prompt, never in the user message.
    public var hintTier: String?
    /// Earlier turns of the iPhone conversation, without the current prompt.
    public var history: [AssistantRelayMessage]?
    /// Mac-local course ID published through presence for `course-task`.
    public var courseID: String?
    public var courseTitle: String?
    /// Optional CLI preference (`codex` or `claude`).
    public var cli: String?

    public init(id: UUID = UUID(), createdAt: Date = Date(), deviceID: String,
                prompt: String, document: String? = nil, title: String? = nil,
                mode: String = "answer", payload: [String: String]? = nil,
                conversationID: String? = nil, hintTier: String? = nil,
                history: [AssistantRelayMessage]? = nil,
                courseID: String? = nil, courseTitle: String? = nil, cli: String? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.deviceID = deviceID
        self.prompt = prompt
        self.document = document
        self.title = title
        self.mode = mode
        self.payload = payload
        self.conversationID = conversationID
        self.hintTier = hintTier
        self.history = history
        self.courseID = courseID
        self.courseTitle = courseTitle
        self.cli = cli
    }
}

public struct AssistantRelayMessage: Codable, Equatable, Sendable {
    public var role: String
    public var text: String

    public init(role: String, text: String) {
        self.role = role
        self.text = text
    }
}

public struct AssistantRelayResult: Codable, Equatable, Sendable, Identifiable {
    public enum Status: String, Codable, Sendable {
        case done
        case failed
        case cancelled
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
    /// Echoed from answer/course tasks so the iPhone can return the answer to
    /// the original conversation and show the original hint tier.
    public var conversationID: String?
    public var hintTier: String?
    public var cli: String?
    public var changedFiles: [String]?
    public var log: String?
    public var mode: String?
    public var document: String?
    public var history: [AssistantRelayMessage]?

    public var id: UUID { taskID }

    public init(taskID: UUID, status: Status, markdown: String? = nil, error: String? = nil,
                completedAt: Date = Date(), deviceID: String? = nil,
                prompt: String? = nil, title: String? = nil,
                artifacts: [String: String]? = nil, summary: String? = nil,
                payload: [String: String]? = nil,
                requiresApproval: Bool? = nil,
                conversationID: String? = nil, hintTier: String? = nil,
                cli: String? = nil, changedFiles: [String]? = nil,
                log: String? = nil, mode: String? = nil,
                document: String? = nil, history: [AssistantRelayMessage]? = nil) {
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
        self.conversationID = conversationID
        self.hintTier = hintTier
        self.cli = cli
        self.changedFiles = changedFiles
        self.log = log
        self.mode = mode
        self.document = document
        self.history = history
    }
}

/// Live progress written by the Mac while a task is queued, thinking or
/// running an external CLI. Updated files are atomically replaced.
public struct AssistantRelayProgress: Codable, Equatable, Sendable {
    public enum Phase: String, Codable, Sendable {
        case queued
        case accepted
        case thinking
        case running
        case completed
        case failed
        case cancelled
    }

    public var taskID: UUID
    public var phase: Phase
    public var partialMarkdown: String?
    public var steps: [String]?
    public var summary: String?
    public var changedFiles: [String]?
    public var log: String?
    public var updatedAt: Date

    public init(taskID: UUID, phase: Phase, partialMarkdown: String? = nil,
                steps: [String]? = nil, summary: String? = nil,
                changedFiles: [String]? = nil, log: String? = nil,
                updatedAt: Date = Date()) {
        self.taskID = taskID
        self.phase = phase
        self.partialMarkdown = partialMarkdown
        self.steps = steps
        self.summary = summary
        self.changedFiles = changedFiles
        self.log = log
        self.updatedAt = updatedAt
    }
}

public struct AssistantRelayCourse: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

public struct AssistantRelayCLI: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var version: String?
    public var available: Bool
    public var detail: String?

    public init(id: String, name: String, version: String? = nil,
                available: Bool, detail: String? = nil) {
        self.id = id
        self.name = name
        self.version = version
        self.available = available
        self.detail = detail
    }
}

/// Heartbeat and capability snapshot published to the shared relay folder.
/// Contains no API keys, credentials or absolute local paths.
public struct AssistantRelayPresence: Codable, Equatable, Sendable, Identifiable {
    public static let macKind = "mac"
    public static let iphoneKind = "iphone"
    public static let onlineWindow: TimeInterval = 15

    public var deviceID: String
    public var kind: String
    public var updatedAt: Date
    public var version: String?
    public var supportedModes: [String]?
    public var courses: [AssistantRelayCourse]?
    public var clis: [AssistantRelayCLI]?

    public var id: String { deviceID }

    public init(deviceID: String, kind: String, updatedAt: Date = Date(),
                version: String? = nil, supportedModes: [String]? = nil,
                courses: [AssistantRelayCourse]? = nil,
                clis: [AssistantRelayCLI]? = nil) {
        self.deviceID = deviceID
        self.kind = kind
        self.updatedAt = updatedAt
        self.version = version
        self.supportedModes = supportedModes
        self.courses = courses
        self.clis = clis
    }

    public func isOnline(at date: Date = Date()) -> Bool {
        date.timeIntervalSince(updatedAt) <= Self.onlineWindow
    }
}

public struct AssistantRelayCancellation: Codable, Equatable, Sendable {
    public var taskID: UUID
    public var requestedAt: Date
    public var deviceID: String?

    public init(taskID: UUID, requestedAt: Date = Date(), deviceID: String? = nil) {
        self.taskID = taskID
        self.requestedAt = requestedAt
        self.deviceID = deviceID
    }
}

/// Human-readable classification of the folder selected for relay. Both
/// devices display the location so mismatched folders (for example an iPhone
/// local Documents folder versus iCloud Drive) are visible before sending.
public struct AssistantRelayFolderLocation: Equatable, Sendable {
    public enum Storage: Equatable, Sendable {
        case iCloudDrive
        case localDevice
        case other
    }

    public let storage: Storage
    public let displayName: String
    public let relativePath: String

    public var isOnDeviceOnly: Bool { storage == .localDevice }
    public var isICloudDrive: Bool { storage == .iCloudDrive }
}

public enum AssistantRelayFolder {
    public static func locate(_ url: URL, localContainer: URL? = nil) -> AssistantRelayFolderLocation {
        let path = normalizedPath(url)
        if let range = path.range(of: "/com~apple~CloudDocs") {
            let relative = trimmedRelative(String(path[range.upperBound...]))
            let parts = relative.split(separator: "/").map(String.init)
            let suffix = parts.isEmpty ? "" : " › " + parts.joined(separator: " › ")
            return AssistantRelayFolderLocation(storage: .iCloudDrive,
                                                displayName: "iCloud 云盘" + suffix,
                                                relativePath: relative)
        }
        if let localContainer {
            let base = normalizedPath(localContainer)
            if path == base || path.hasPrefix(base + "/") {
                let relative = path == base ? "" : String(path.dropFirst(base.count + 1))
                let cleaned = relative.hasPrefix("Documents/")
                    ? String(relative.dropFirst("Documents/".count))
                    : relative
                let parts = cleaned.split(separator: "/").map(String.init)
                let shown = parts.isEmpty ? [url.lastPathComponent] : parts
                return AssistantRelayFolderLocation(storage: .localDevice,
                                                    displayName: (["此设备本机"] + shown).joined(separator: " › "),
                                                    relativePath: relative)
            }
        }
        if path.contains("/var/mobile/Containers/") {
            let name = url.lastPathComponent
            return AssistantRelayFolderLocation(storage: .localDevice,
                                                displayName: "此设备本机 › " + name,
                                                relativePath: name)
        }
        let name = url.lastPathComponent
        return AssistantRelayFolderLocation(storage: .other,
                                            displayName: "其他位置 › " + name,
                                            relativePath: name)
    }

    private static func normalizedPath(_ url: URL) -> String {
        var path = url.standardizedFileURL.path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    private static func trimmedRelative(_ value: String) -> String {
        value.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}

/// File protocol shared by iPhone and Mac:
/// `<root>/agent/tasks/<id>.json`, `results/<id>.json`, `progress/<id>.json`,
/// `cancel/<id>.json` and `presence/<device>.json`.
/// Writes are atomic, so a reader never sees half a JSON document.
public struct AssistantRelayStore: Sendable {
    public static let tasksPath = "agent/tasks"
    public static let resultsPath = "agent/results"
    public static let progressPath = "agent/progress"
    public static let cancelPath = "agent/cancel"
    public static let presencePath = "agent/presence"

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

    public var progressDirectory: URL {
        root.appendingPathComponent(Self.progressPath, isDirectory: true)
    }

    public var cancelDirectory: URL {
        root.appendingPathComponent(Self.cancelPath, isDirectory: true)
    }

    public var presenceDirectory: URL {
        root.appendingPathComponent(Self.presencePath, isDirectory: true)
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
        let manager = FileManager.default
        for directory in [tasksDirectory, resultsDirectory, progressDirectory,
                          cancelDirectory, presenceDirectory, artifactsDirectory] {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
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

    private func itemURL(_ directory: URL, id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString.lowercased() + ".json")
    }

    private func presenceURL(deviceID: String) -> URL {
        let safe = deviceID.unicodeScalars.map { scalar -> String in
            let allowed = (scalar >= "a" && scalar <= "z") || (scalar >= "A" && scalar <= "Z")
                || (scalar >= "0" && scalar <= "9") || scalar == "-" || scalar == "_" || scalar == "."
            return allowed ? String(scalar) : "_"
        }.joined()
        return presenceDirectory.appendingPathComponent((safe.isEmpty ? "_" : safe) + ".json")
    }

    @discardableResult
    public func enqueue(_ task: AssistantRelayTask) throws -> URL {
        try prepare()
        let url = itemURL(tasksDirectory, id: task.id)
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
        let url = itemURL(resultsDirectory, id: result.taskID)
        try Self.encoder.encode(result).write(to: url, options: [.atomic])
        return url
    }

    public func loadResults() throws -> [AssistantRelayResult] {
        try load(AssistantRelayResult.self, from: resultsDirectory)
            .sorted { $0.completedAt < $1.completedAt }
    }

    @discardableResult
    public func writeProgress(_ progress: AssistantRelayProgress) throws -> URL {
        try prepare()
        let url = itemURL(progressDirectory, id: progress.taskID)
        try Self.encoder.encode(progress).write(to: url, options: [.atomic])
        return url
    }

    public func loadProgress() throws -> [AssistantRelayProgress] {
        try load(AssistantRelayProgress.self, from: progressDirectory)
            .sorted { $0.updatedAt < $1.updatedAt }
    }

    public func removeProgress(id: UUID) throws {
        try remove(itemURL(progressDirectory, id: id))
    }

    @discardableResult
    public func requestCancel(taskID: UUID, deviceID: String? = nil,
                              at date: Date = Date()) throws -> URL {
        try prepare()
        let url = itemURL(cancelDirectory, id: taskID)
        let cancellation = AssistantRelayCancellation(taskID: taskID, requestedAt: date, deviceID: deviceID)
        try Self.encoder.encode(cancellation).write(to: url, options: [.atomic])
        return url
    }

    public func cancellation(for taskID: UUID) -> AssistantRelayCancellation? {
        let url = itemURL(cancelDirectory, id: taskID)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? Self.decoder.decode(AssistantRelayCancellation.self, from: data)
    }

    public func isCancellationRequested(for taskID: UUID) -> Bool {
        cancellation(for: taskID) != nil
    }

    public func removeCancel(id: UUID) throws {
        try remove(itemURL(cancelDirectory, id: id))
    }

    @discardableResult
    public func writePresence(_ presence: AssistantRelayPresence) throws -> URL {
        try prepare()
        let url = presenceURL(deviceID: presence.deviceID)
        try Self.encoder.encode(presence).write(to: url, options: [.atomic])
        return url
    }

    public func loadPresences() throws -> [AssistantRelayPresence] {
        try load(AssistantRelayPresence.self, from: presenceDirectory)
            .sorted { $0.updatedAt < $1.updatedAt }
    }

    public func removeTask(id: UUID) throws {
        try remove(itemURL(tasksDirectory, id: id))
    }

    public func removeResult(id: UUID) throws {
        try remove(itemURL(resultsDirectory, id: id))
    }

    private func remove(_ url: URL) throws {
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
