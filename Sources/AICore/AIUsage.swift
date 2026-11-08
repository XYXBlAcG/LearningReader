import Foundation

public struct AIUsage: Codable, Equatable, Sendable {
    public var inputTokens: Int?
    public var outputTokens: Int?
    public var totalTokens: Int?
    public var reasoningTokens: Int?
    public var cacheReadTokens: Int?
    public var cacheWriteTokens: Int?
    public var costUSD: Double?
    public var listCostUSD: Double?
    public var allowanceUSD: Double?
    public var billingSource: String?

    public init(inputTokens: Int? = nil, outputTokens: Int? = nil, totalTokens: Int? = nil, reasoningTokens: Int? = nil, cacheReadTokens: Int? = nil, cacheWriteTokens: Int? = nil, costUSD: Double? = nil, listCostUSD: Double? = nil, allowanceUSD: Double? = nil, billingSource: String? = nil) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.totalTokens = totalTokens
        self.reasoningTokens = reasoningTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.costUSD = costUSD
        self.listCostUSD = listCostUSD
        self.allowanceUSD = allowanceUSD
        self.billingSource = billingSource
    }

    public func merging(_ other: AIUsage) -> AIUsage {
        var result = self
        if let value = other.inputTokens { result.inputTokens = value }
        if let value = other.outputTokens { result.outputTokens = value }
        if let value = other.totalTokens { result.totalTokens = value }
        if let value = other.reasoningTokens { result.reasoningTokens = value }
        if let value = other.cacheReadTokens { result.cacheReadTokens = value }
        if let value = other.cacheWriteTokens { result.cacheWriteTokens = value }
        if let value = other.costUSD { result.costUSD = value }
        if let value = other.listCostUSD { result.listCostUSD = value }
        if let value = other.allowanceUSD { result.allowanceUSD = value }
        if let value = other.billingSource { result.billingSource = value }
        return result
    }
}

public struct AIUsageEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var date: Date
    public var profileID: UUID?
    public var model: String
    public var service: String
    public var sessionID: String?
    public var versionID: UUID?
    public var usage: AIUsage

    public init(id: UUID = UUID(), date: Date = Date(), profileID: UUID? = nil, model: String, service: String, sessionID: String? = nil, versionID: UUID? = nil, usage: AIUsage) {
        self.id = id
        self.date = date
        self.profileID = profileID
        self.model = model
        self.service = service
        self.sessionID = sessionID
        self.versionID = versionID
        self.usage = usage
    }
}

public struct AIUsageLedger: Codable, Equatable, Sendable {
    public var version = 1
    public var entries: [AIUsageEntry] = []

    public init() { }

    public mutating func append(_ entry: AIUsageEntry, limit: Int = 5000) {
        entries.append(entry)
        if entries.count > max(1, limit) {
            entries.removeFirst(entries.count - max(1, limit))
        }
    }

    public func total(since: Date, until: Date? = nil) -> Double {
        entries.reduce(0) { result, entry in
            guard entry.date >= since, until.map({ entry.date < $0 }) ?? true else { return result }
            return result + (entry.usage.costUSD ?? 0)
        }
    }
}

public struct AIUsageLedgerStore: Sendable {
    public let url: URL
    public init(url: URL) { self.url = url }

    public func load() throws -> AIUsageLedger {
        guard FileManager.default.fileExists(atPath: url.path) else { return AIUsageLedger() }
        let ledger = try JSONDecoder().decode(AIUsageLedger.self, from: Data(contentsOf: url))
        guard ledger.version == 1 else { throw CocoaError(.fileReadCorruptFile) }
        return ledger
    }

    public func save(_ ledger: AIUsageLedger) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(ledger).write(to: url, options: .atomic)
    }
}
