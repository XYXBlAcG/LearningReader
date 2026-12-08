import Foundation

public struct AITaskDebugEntry: Codable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case request, failure, replay
    }

    public var id = UUID()
    public var date = Date()
    public var kind: Kind
    public var model: String
    public var system: String
    public var input: String
    public var output: String
    public var reasoning: String
    public var duration: Double
    public var error: String?
    public var usage: String?

    public init(kind: Kind, model: String, system: String, input: String, output: String, reasoning: String,
                duration: Double, error: String? = nil, usage: String? = nil) {
        self.kind = kind
        self.model = model
        self.system = system
        self.input = input
        self.output = output
        self.reasoning = reasoning
        self.duration = duration
        self.error = error
        self.usage = usage
    }
}

public final class AITaskDebugStore: @unchecked Sendable {
    public static let shared = AITaskDebugStore(
        root: URL.applicationSupportDirectory.appendingPathComponent("LearningReader/AI/Debug"))
    public static let enableKey = "aiTaskDebugEnabled"
    public static let maximumEntries = 24

    let rootURL: URL
    private var root: URL { rootURL }
    private let lock = NSLock()
    private let limits = (system: 12_000, input: 24_000, output: 60_000, reasoning: 30_000)

    public init(root: URL) { rootURL = root }

    public var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: Self.enableKey)
    }

    public func record(_ entry: AITaskDebugEntry, session: String) {
        guard isEnabled else { return }
        let key = Self.key(session)
        lock.lock()
        defer { lock.unlock() }
        var entries = load(key)
        var value = entry
        value.system = String(entry.system.prefix(limits.system))
        value.input = String(entry.input.prefix(limits.input))
        value.output = String(entry.output.prefix(limits.output))
        value.reasoning = String(entry.reasoning.prefix(limits.reasoning))
        if let error = entry.error { value.error = String(error.prefix(4_000)) }
        entries.append(value)
        if entries.count > Self.maximumEntries {
            entries.removeFirst(entries.count - Self.maximumEntries)
        }
        write(entries, key: key)
    }

    public func mirror(from session: String, to task: String) {
        guard isEnabled, let last = entries(session).last else { return }
        record(last, session: task)
    }

    public func entries(_ session: String) -> [AITaskDebugEntry] {
        lock.lock()
        defer { lock.unlock() }
        return load(Self.key(session))
    }

    public func clear(_ session: String) {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: url(Self.key(session)))
    }

    static func key(_ session: String) -> String {
        session.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
    }

    private func load(_ key: String) -> [AITaskDebugEntry] {
        guard let data = try? Data(contentsOf: url(key)) else { return [] }
        return (try? JSONDecoder().decode([AITaskDebugEntry].self, from: data)) ?? []
    }

    private func write(_ entries: [AITaskDebugEntry], key: String) {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try JSONEncoder().encode(entries).write(to: url(key), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {}
    }

    private func url(_ key: String) -> URL {
        root.appendingPathComponent(key + ".json")
    }
}
