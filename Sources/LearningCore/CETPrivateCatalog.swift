import Foundation

/// A catalog published by the private CET conversion repository. Entries point
/// to normalized paper JSON instead of the original PDFs, so importing does not
/// require parsing or OCR on the device.
public struct CETConvertedCatalog: Codable, Sendable, Equatable {
    public struct Paper: Codable, Sendable, Identifiable, Equatable {
        public var id: String
        public var band: EnglishPaper.Exam.Band
        public var year: Int
        public var month: Int
        public var set: String
        public var title: String
        public var catalogTitle: String?
        public var paperJSON: String
        public var questionCount: Int?
        public var objectiveCount: Int?
        public var answerCount: Int?
        public var hasAudio: Bool?
        public var audioPath: String?
        public var audioRepository: String?
        /// The converter may record either `owner/repo` or a full GitHub URL
        /// here. It is authoritative over `audioRepository` when present.
        public var audioRepositoryResolved: String?
        /// Branch that hosts the listening audio; defaults to `main`.
        public var audioBranch: String?
        public var paperPath: String?
        public var answerPath: String?
        public var answerSummaryPath: String?
        public var answerUsed: String?
        public var warnings: [String]?
        public var convertedAt: String?

        public var hasAudioContent: Bool {
            hasAudio == true || audioPath != nil
        }

        /// Identifies the underlying audio recording. Papers that share one
        /// listening recording (common across CET sets) share this value.
        public var audioIdentity: String? {
            guard hasAudioContent, let audioPath, !audioPath.isEmpty else { return nil }
            let repository = resolvedAudioRepository
            let branch = resolvedAudioBranch
            let location = branch == "main" ? repository : "\(repository)@\(branch)"
            return location + "#" + audioPath
        }

        public var resolvedAudioBranch: String {
            let branch = audioBranch?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return branch.isEmpty ? "main" : branch
        }

        /// The repository that actually hosts this paper's listening audio.
        public var resolvedAudioRepository: String {
            for candidate in [audioRepositoryResolved, audioRepository] {
                guard let candidate,
                      let slug = Self.repositorySlug(from: candidate) else { continue }
                return slug
            }
            return CETPaperCatalog.primaryRepository
        }

        private static func repositorySlug(from value: String) -> String? {
            var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if let range = text.range(of: "github.com/") {
                text = String(text[range.upperBound...])
            }
            if text.hasSuffix(".git") { text.removeLast(4) }
            text = text.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let parts = text.split(separator: "/")
            guard parts.count >= 2 else { return nil }
            let slug = parts.prefix(2).joined(separator: "/")
            return CETPrivateRepository(slug: slug) != nil ? slug : nil
        }

        public var displayTitle: String {
            catalogTitle ?? title
        }

        public var notes: [String] {
            (warnings ?? []).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
    }

    public struct Session: Sendable, Identifiable, Equatable {
        public var band: EnglishPaper.Exam.Band
        public var year: Int
        public var month: Int
        public var papers: [Paper]

        public var id: String {
            "\(band.rawValue)-\(year)-\(String(format: "%02d", month))"
        }

        public var title: String {
            let name = band == .cet6 ? "CET-6" : "CET-4"
            return "\(year) 年 \(month) 月 · \(name)"
        }
    }

    public var schemaVersion: Int?
    public var generatedAt: String?
    public var paperCount: Int?
    public var papers: [Paper]

    public init(schemaVersion: Int? = nil, generatedAt: String? = nil,
                paperCount: Int? = nil, papers: [Paper]) {
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.paperCount = paperCount
        self.papers = papers
    }

    public var sessions: [Session] {
        var order: [String] = []
        var groups: [String: [Paper]] = [:]
        for paper in papers {
            let key = "\(paper.band.rawValue)-\(paper.year)-\(paper.month)"
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(paper)
        }
        return order.compactMap { key -> Session? in
            guard let papers = groups[key], let first = papers.first else { return nil }
            return Session(band: first.band, year: first.year, month: first.month, papers: papers)
        }
        .sorted { left, right in
            if left.year != right.year { return left.year > right.year }
            if left.month != right.month { return left.month > right.month }
            return left.band.rawValue < right.band.rawValue
        }
    }
}

/// Identifies a private GitHub repository that publishes `catalog.json` and
/// normalized paper JSON.
public struct CETPrivateRepository: Sendable, Equatable, Hashable {
    public static let defaultSlug = "XYXBlAcG/cet46-zhixu"
    public static let defaultBranch = "main"

    public var owner: String
    public var name: String
    public var branch: String

    public var slug: String { "\(owner)/\(name)" }

    public init?(slug: String, branch: String = CETPrivateRepository.defaultBranch) {
        let trimmed = slug.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let owner = String(parts[0])
        let name = String(parts[1])
        let allowed = CharacterSet(charactersIn:
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        guard !owner.isEmpty, !name.isEmpty,
              owner != ".", owner != "..", name != ".", name != "..",
              owner.unicodeScalars.allSatisfy(allowed.contains),
              name.unicodeScalars.allSatisfy(allowed.contains) else { return nil }

        let branch = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !branch.isEmpty,
              !branch.hasPrefix("/"), !branch.hasSuffix("/"),
              !branch.contains(".."), !branch.contains("\\"),
              branch.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
        else { return nil }

        self.owner = owner
        self.name = name
        self.branch = branch
    }

    public static func parse(slug: String, branch: String) -> CETPrivateRepository? {
        CETPrivateRepository(slug: slug, branch: branch)
    }
}

public enum CETPrivateCatalogError: LocalizedError, Equatable {
    case invalidRepository
    case invalidPath(String)
    case invalidCatalog(String)
    case accessDenied(String)
    case notFound(String)
    case offline(String)
    case httpStatus(Int, String)
    case invalidResponse(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRepository:
            return "题库仓库格式不正确，应为 owner/repo，分支不能为空。"
        case .invalidPath(let path):
            return "题库里的文件路径无效：\(path)"
        case .invalidCatalog(let detail):
            return "题库目录无法读取：\(detail)"
        case .accessDenied(let detail):
            return detail
        case .notFound(let detail):
            return detail
        case .offline(let detail):
            return "无法连接 GitHub：\(detail)"
        case .httpStatus(let status, let path):
            return "读取题库失败（HTTP \(status)）：\(path)"
        case .invalidResponse(let path):
            return "题库返回的内容无效：\(path)"
        }
    }
}

/// Downloads catalog and paper JSON from a private GitHub repository using the
/// signed-in user's OAuth token. Tokens travel only in the Authorization header
/// and never appear in URLs, cache names, or error messages.
public struct CETPrivateCatalogClient: Sendable {
    public let session: URLSession
    public let token: String
    public let cacheDirectory: URL?

    public init(session: URLSession? = nil, token: String, cacheDirectory: URL? = nil) {
        self.session = session ?? NetworkSession.make()
        self.token = token
        self.cacheDirectory = cacheDirectory
    }

    public func catalog(repository: CETPrivateRepository,
                        refresh: Bool = false) async throws -> CETConvertedCatalog {
        let path = "catalog.json"
        if !refresh, let data = cachedData(name: cacheFileName(path, prefix: "catalog", repository: repository), maxAge: 600),
           let catalog = try? JSONDecoder().decode(CETConvertedCatalog.self, from: data) {
            return catalog
        }
        let data = try await fetch(path: path, repository: repository)
        do {
            let catalog = try JSONDecoder().decode(CETConvertedCatalog.self, from: data)
            try? cache(data, name: cacheFileName(path, prefix: "catalog", repository: repository))
            return catalog
        } catch {
            throw CETPrivateCatalogError.invalidCatalog(error.localizedDescription)
        }
    }

    public func paperMarkdown(_ paper: CETConvertedCatalog.Paper,
                              repository: CETPrivateRepository,
                              refresh: Bool = false) async throws -> String {
        let path = try Self.validatedPaperPath(paper.paperJSON)
        let cacheName = cacheFileName(path, prefix: "paper", repository: repository)
        if !refresh, let data = cachedData(name: cacheName, maxAge: nil),
           let text = String(data: data, encoding: .utf8),
           text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") {
            return text
        }
        let data = try await fetch(path: path, repository: repository)
        guard let text = String(data: data, encoding: .utf8),
              text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") else {
            throw CETPrivateCatalogError.invalidResponse(path)
        }
        try? cache(data, name: cacheName)
        return text
    }

    public static func validatedPaperPath(_ path: String) throws -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.contains("\\"),
              !trimmed.contains("%"),
              !trimmed.contains("?"),
              !trimmed.contains("#"),
              !trimmed.contains(":"),
              trimmed.lowercased().hasSuffix(".json") else {
            throw CETPrivateCatalogError.invalidPath(path)
        }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw CETPrivateCatalogError.invalidPath(path)
        }
        return trimmed
    }

    private func fetch(path: String, repository: CETPrivateRepository) async throws -> Data {
        guard let url = contentsURL(path: path, repository: repository) else {
            throw CETPrivateCatalogError.invalidPath(path)
        }
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty,
              !token.contains("\r"), !token.contains("\n") else {
            throw CETPrivateCatalogError.accessDenied("GitHub 登录已失效，请重新登录后再试。")
        }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github.raw+json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(trimmedToken)", forHTTPHeaderField: "Authorization")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("zhixu-cet-private-catalog", forHTTPHeaderField: "User-Agent")
        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .notConnectedToInternet, .timedOut, .networkConnectionLost,
                 .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
                throw CETPrivateCatalogError.offline(error.localizedDescription)
            default:
                throw CETPrivateCatalogError.invalidResponse(path)
            }
        } catch {
            throw CETPrivateCatalogError.invalidResponse(path)
        }
        let (data, response) = result
        guard let http = response as? HTTPURLResponse else {
            throw CETPrivateCatalogError.invalidResponse(path)
        }
        switch http.statusCode {
        case 200..<300:
            guard !data.isEmpty, data.count <= 8 * 1024 * 1024 else {
                throw CETPrivateCatalogError.invalidResponse(path)
            }
            guard !Self.looksLikeHTML(data) else {
                throw CETPrivateCatalogError.invalidResponse(path)
            }
            return data
        case 401:
            throw CETPrivateCatalogError.accessDenied("GitHub 登录已过期，请重新登录后再试。")
        case 403:
            if http.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0" {
                throw CETPrivateCatalogError.accessDenied("GitHub 请求过于频繁，请稍后再试。")
            }
            throw CETPrivateCatalogError.accessDenied(
                "当前 GitHub 账号无权访问 \(repository.slug)。请确认题库仓库属于该账号，并已授权知序。")
        case 404:
            throw CETPrivateCatalogError.notFound(
                "\(repository.slug) 的 \(repository.branch) 分支中没有 \(path)。请检查仓库名、分支和目录结构。")
        default:
            throw CETPrivateCatalogError.httpStatus(http.statusCode, path)
        }
    }

    private func contentsURL(path: String, repository: CETPrivateRepository) -> URL? {
        let encoded = CETPaperCatalog.encodePath(path)
        guard var components = URLComponents(string:
            "https://api.github.com/repos/\(repository.owner)/\(repository.name)/contents/\(encoded)")
        else { return nil }
        components.queryItems = [URLQueryItem(name: "ref", value: repository.branch)]
        return components.url
    }

    private func cacheFileName(_ path: String, prefix: String,
                               repository: CETPrivateRepository) -> String {
        let last = (path as NSString).lastPathComponent
        let safe = last.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "." || scalar == "-" || scalar == "_" {
                return Character(scalar)
            }
            return "-"
        }
        let namespace = "\(repository.slug)#\(repository.branch)#\(path)"
        return "\(prefix)-\(Self.fnv1a(namespace))-\(String(safe))"
    }

    private func cachedData(name: String, maxAge: TimeInterval?) -> Data? {
        guard let directory = cacheDirectory else { return nil }
        let url = directory.appendingPathComponent(name)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return nil
        }
        if let maxAge, let modified = attributes[.modificationDate] as? Date,
           Date().timeIntervalSince(modified) > maxAge {
            return nil
        }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        guard !Self.looksLikeHTML(data) else { return nil }
        return data
    }

    private func cache(_ data: Data, name: String) throws {
        guard let directory = cacheDirectory else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent(name), options: .atomic)
    }

    private static func fnv1a(_ string: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return String(hash, radix: 16)
    }

    private static func looksLikeHTML(_ data: Data) -> Bool {
        let prefix = String(decoding: data.prefix(64), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return prefix.hasPrefix("<!doctype") || prefix.hasPrefix("<html")
    }
}
