import Foundation

public struct OpenCodeModel: Decodable, Equatable, Identifiable, Sendable {
    public struct Modalities: Decodable, Equatable, Sendable {
        public let input: [String]
    }
    public struct Capabilities: Decodable, Equatable, Sendable {
        public struct Reasoning: Decodable, Equatable, Sendable {
            public let supported: Bool?
            public let effort: [String]?
        }
        public let reasoning: Reasoning?
    }
    public struct Limit: Decodable, Equatable, Sendable {
        public let context: Int?
        public let output: Int?
    }
    public struct Price: Decodable, Equatable, Sendable {
        public struct Cache: Decodable, Equatable, Sendable {
            public let read: Double?
            public let write: Double?
        }
        public let price: Double?
        public let cache: Cache?
    }
    public struct TextCost: Decodable, Equatable, Sendable {
        public let input: Price?
        public let output: Price?
    }
    public struct Cost: Decodable, Equatable, Sendable {
        public let text: TextCost?
    }
    public struct API: Decodable, Equatable, Sendable {
        public let baseURL: String?
        private enum CodingKeys: String, CodingKey { case baseURL = "base_url" }
    }

    public let id: String
    public let name: String
    public let modalities: Modalities?
    public let capabilities: Capabilities?
    public let limit: Limit?
    public let cost: Cost?
    public let api: [String: API]

    public var supportsImages: Bool {
        modalities?.input.contains { $0.hasPrefix("image/") } == true
    }

    public var endpoint: (api: AIProtocol, baseURL: String)? {
        for (key, kind) in [("chat-completions", AIProtocol.chatCompletions), ("responses", .responses), ("messages", .anthropic), ("generate-content", .gemini)] {
            if let value = api[key], let baseURL = value.baseURL, !baseURL.isEmpty {
                return (kind, baseURL)
            }
        }
        return nil
    }

    public var inputPrice: Double? { cost?.text?.input?.price }
    public var outputPrice: Double? { cost?.text?.output?.price }

    public func profile(provider: AIProvider = .openCodeGo) -> AIProfile? {
        guard let endpoint else { return nil }
        return AIProfile(name: name, provider: provider, api: endpoint.api, baseURL: endpoint.baseURL, model: id, supportsImages: supportsImages, contextLimit: limit?.context, outputLimit: limit?.output)
    }
}

public struct OpenCodeCatalog: Decodable, Equatable, Sendable {
    public let data: [OpenCodeModel]
    public init(data: [OpenCodeModel]) { self.data = data }
    public func model(id: String) -> OpenCodeModel? { data.first { $0.id == id } }
}

public struct OpenCodeCatalogClient: Sendable {
    public static let goURL = URL(string: "https://opencode.ai/inference/go/v1/models")!
    private let session: URLSession
    public init(session: URLSession? = nil) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        self.session = session ?? URLSession(configuration: configuration)
    }
    public func load(token: String? = nil, url: URL = Self.goURL) async throws -> [OpenCodeModel] {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token, !token.isEmpty { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AIError.invalidStream }
        guard (200..<300).contains(http.statusCode) else { throw AIError.service(http.statusCode) }
        return try JSONDecoder().decode(OpenCodeCatalog.self, from: data).data
    }
}

public struct OpenCodeQuota: Decodable, Equatable, Sendable {
    public struct Window: Decodable, Equatable, Sendable {
        public let status: String
        public let percent: Double
        public let resetsAt: Date?
        private enum CodingKeys: String, CodingKey { case status, percent, resetsAt }
        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            status = try values.decodeIfPresent(String.self, forKey: .status) ?? ""
            percent = try values.decodeIfPresent(Double.self, forKey: .percent) ?? 0
            resetsAt = OpenCodeQuota.date(try values.decodeIfPresent(String.self, forKey: .resetsAt))
        }
    }
    public let rolling: Window
    public let weekly: Window
    public let monthly: Window
}

public struct OpenCodeQuotaClient: Sendable {
    public static let url = URL(string: "https://opencode.ai/zen/go/v1/usage")!
    private let session: URLSession
    public init(session: URLSession? = nil) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        self.session = session ?? URLSession(configuration: configuration)
    }
    public func load(token: String) async throws -> OpenCodeQuota {
        guard !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AIError.missingKey }
        var request = URLRequest(url: Self.url)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AIError.invalidStream }
        guard (200..<300).contains(http.statusCode) else { throw AIError.service(http.statusCode) }
        struct Envelope: Decodable { let usage: OpenCodeQuota }
        return try JSONDecoder().decode(Envelope.self, from: data).usage
    }
}

private extension OpenCodeQuota {
    static func date(_ value: String?) -> Date? {
        guard let value else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }
}
