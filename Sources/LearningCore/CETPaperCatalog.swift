import Foundation

/// A catalog of public CET past papers. The bundled catalog contains paths and
/// checksums only; the actual papers and audio are downloaded on demand.
public struct CETPaperCatalog: Codable, Sendable {
    public struct Session: Codable, Sendable, Identifiable {
        public var band: EnglishPaper.Exam.Band
        public var year: Int
        public var month: Int
        public var sets: [PaperSet]

        public var id: String {
            "\(band.rawValue)-\(year)-\(String(format: "%02d", month))"
        }

        public var title: String {
            let name = band == .cet6 ? "CET-6" : "CET-4"
            return "\(year) 年 \(month) 月 · \(name)"
        }
    }

    public struct PaperSet: Codable, Sendable, Identifiable, Equatable {
        public var id: String
        public var title: String
        public var paperPath: String
        public var answerPath: String?
        public var audioPath: String?
        public var paperSHA: String?
        public var answerSHA: String?
        public var audioSHA: String?
        public var paperBytes: Int?
        public var answerBytes: Int?
        public var audioBytes: Int?
        /// A compact answer-summary PDF (`答案速查` / `原卷及答案`) when the
        /// repository provides one. It is preferred over the detailed answer
        /// book because it contains all 55 letters on one page.
        public var answerSummaryPath: String?
        public var answerSummarySHA: String?
        public var answerSummaryBytes: Int?
        /// Set when the audio comes from a repository other than `primaryRepository`.
        public var audioRepository: String?
    }

    public var sessions: [Session]

    public init(sessions: [Session]) {
        self.sessions = sessions
    }

    public static let primaryRepository = "0609x/CET46-Resources"

    /// Raw GitHub is unreachable on some networks; these proxies forward the
    /// same immutable paths. Tried in order after a direct raw request fails.
    static let rawMirrors = [
        "https://gh-proxy.com/",
        "https://ghproxy.net/",
    ]

    /// Loads the catalog shipped inside `LearningCore`.
    public static func bundled() throws -> CETPaperCatalog {
        guard let resources = Bundle.module.resourceURL else {
            throw CETPaperCatalogError.missingResource
        }
        let url = resources.appendingPathComponent("CET/catalog.json")
        do {
            return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        } catch {
            throw CETPaperCatalogError.invalidCatalog(error.localizedDescription)
        }
    }

    /// A raw GitHub URL for a path in the primary repository.
    public func rawURL(for path: String) -> URL? {
        Self.rawURL(for: path, repository: Self.primaryRepository)
    }

    /// A raw GitHub URL for a path in an explicit repository and branch.
    public func rawURL(for path: String, repository: String, branch: String = "main") -> URL? {
        Self.rawURL(for: path, repository: repository, branch: branch)
    }

    public static func rawURL(for path: String, repository: String, branch: String = "main") -> URL? {
        let encoded = encodePath(path)
        return URL(string: "https://raw.githubusercontent.com/\(repository)/\(branch)/\(encoded)")
    }

    public func session(band: EnglishPaper.Exam.Band, year: Int, month: Int) -> Session? {
        sessions.first { $0.band.rawValue == band.rawValue && $0.year == year && $0.month == month }
    }

    static func encodePath(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false).map { segment in
            String(segment).addingPercentEncoding(withAllowedCharacters: pathSegmentAllowed) ?? String(segment)
        }.joined(separator: "/")
    }

    private static let pathSegmentAllowed: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: "/?#%")
        return set
    }()
}

public enum CETPaperCatalogError: LocalizedError {
    case missingResource
    case invalidCatalog(String)
    case assetUnavailable(String, String)
    case invalidResponse(String)
    case httpStatus(Int, String)

    public var errorDescription: String? {
        switch self {
        case .missingResource:
            return "真题目录资源缺失。"
        case .invalidCatalog(let detail):
            return "真题目录无法读取：\(detail)"
        case .assetUnavailable(let name, let path):
            return "\(name)下载失败：\(path)"
        case .invalidResponse(let path):
            return "下载内容无效：\(path)"
        case .httpStatus(let status, let path):
            return "下载失败（HTTP \(status)）：\(path)"
        }
    }
}

public struct CETDownloadedPaper: Sendable {
    public let set: CETPaperCatalog.PaperSet
    public let directory: URL
    public let paperURL: URL
    public let answerURL: URL?
    public let summaryAnswerURL: URL?
    public let audioURL: URL?
}

/// Downloads one catalog entry into a stable local directory. Raw GitHub is
/// tried first, then the contents API, then the git blobs API. Existing files
/// are reused, never overwritten.
public struct CETPaperDownloader: Sendable {
    public let session: URLSession
    public let repository: String

    public init(session: URLSession = .shared,
                repository: String = CETPaperCatalog.primaryRepository) {
        self.session = session
        self.repository = repository
    }

    public func download(_ set: CETPaperCatalog.PaperSet,
                         to directory: URL,
                         progress: @escaping @Sendable (Double, String) -> Void = { _, _ in }) async throws -> CETDownloadedPaper {
        let target = directory.appendingPathComponent(set.id, isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)

        let paperURL = target.appendingPathComponent("paper." + Self.fileExtension(of: set.paperPath, fallback: "pdf"))
        progress(0.02, "下载真题")
        try await asset(path: set.paperPath, sha: set.paperSHA, repository: repository,
                        to: paperURL, name: "真题", expectedBytes: set.paperBytes)
        progress(0.38, "真题已下载")

        var answerURL: URL?
        if let path = set.answerPath {
            let url = target.appendingPathComponent("answer." + Self.fileExtension(of: path, fallback: "pdf"))
            progress(0.42, "下载答案")
            try await asset(path: path, sha: set.answerSHA, repository: repository,
                            to: url, name: "答案", expectedBytes: set.answerBytes)
            answerURL = url
            progress(0.62, "答案已下载")
        }

        var summaryAnswerURL: URL?
        if let path = set.answerSummaryPath {
            let url = target.appendingPathComponent("answer-summary." + Self.fileExtension(of: path, fallback: "pdf"))
            progress(0.64, "下载答案速查")
            try await asset(path: path, sha: set.answerSummarySHA, repository: repository,
                            to: url, name: "答案速查", expectedBytes: set.answerSummaryBytes)
            summaryAnswerURL = url
            progress(0.72, "答案速查已下载")
        }

        var audioURL: URL?
        if let path = set.audioPath {
            let url = target.appendingPathComponent("audio." + Self.fileExtension(of: path, fallback: "mp3"))
            progress(0.76, "下载听力音频")
            try await asset(path: path, sha: set.audioSHA,
                            repository: set.audioRepository ?? repository,
                            branch: "main",
                            to: url, name: "听力音频", expectedBytes: set.audioBytes)
            audioURL = url
            progress(0.98, "听力音频已下载")
        }

        progress(1, "下载完成")
        return CETDownloadedPaper(set: set, directory: target,
                                  paperURL: paperURL, answerURL: answerURL,
                                  summaryAnswerURL: summaryAnswerURL, audioURL: audioURL)
    }

    /// Downloads one asset (for example the listening audio referenced by a
    /// converted paper) with the same raw → API → mirror fallbacks as a paper.
    public func downloadAsset(path: String, sha: String? = nil, repository: String,
                              branch: String = "main",
                              to target: URL, name: String, expectedBytes: Int? = nil,
                              progress: @escaping @Sendable (Double, String) -> Void = { _, _ in }) async throws {
        progress(0.02, "下载\(name)")
        try await asset(path: path, sha: sha, repository: repository, branch: branch,
                        to: target, name: name, expectedBytes: expectedBytes)
        progress(1, "\(name)已下载")
    }

    private func asset(path: String, sha: String?, repository: String, branch: String = "main",
                       to target: URL,
                       name: String, expectedBytes: Int?) async throws {
        if let attributes = try? target.resourceValues(forKeys: [.fileSizeKey]),
           (attributes.fileSize ?? 0) > 0 {
            return
        }
        let data = try await fetchAsset(path: path, sha: sha, repository: repository, branch: branch)
        guard !data.isEmpty else { throw CETPaperCatalogError.invalidResponse(path) }
        if let expectedBytes, expectedBytes > 0, data.count != expectedBytes {
            // GitHub may serve a different revision; size is only a sanity check.
            if abs(data.count - expectedBytes) > max(4096, expectedBytes / 20) {
                throw CETPaperCatalogError.invalidResponse(path)
            }
        }
        guard !Self.looksLikeHTML(data) else { throw CETPaperCatalogError.invalidResponse(path) }
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let temporary = target.deletingLastPathComponent()
            .appendingPathComponent(".\(target.lastPathComponent).\(UUID().uuidString).part")
        do {
            try data.write(to: temporary, options: .atomic)
            if FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.removeItem(at: target)
            }
            try FileManager.default.moveItem(at: temporary, to: target)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw CETPaperCatalogError.assetUnavailable(name, path)
        }
    }

    private func fetchAsset(path: String, sha: String?, repository: String,
                            branch: String) async throws -> Data {
        var lastError: Error?
        if let url = rawURL(path: path, repository: repository, branch: branch) {
            do {
                let data = try await fetch(url)
                if usable(data) { return data }
                lastError = CETPaperCatalogError.invalidResponse(path)
            } catch { lastError = error }
        }
        if let url = contentsURL(path: path, repository: repository, branch: branch) {
            do {
                let data = try await fetch(url)
                let response = try JSONDecoder().decode(ContentsResponse.self, from: data)
                if let content = response.content, !content.isEmpty,
                   let decoded = Data(base64Encoded: content, options: .ignoreUnknownCharacters),
                   usable(decoded) {
                    return decoded
                }
                let blobSHA = response.sha ?? sha
                guard let blobSHA else { throw CETPaperCatalogError.invalidResponse(path) }
                let blob = try await fetch(blobURL(sha: blobSHA, repository: repository))
                let decoded = try JSONDecoder().decode(BlobResponse.self, from: blob)
                if let data = Data(base64Encoded: decoded.content, options: .ignoreUnknownCharacters),
                   usable(data) {
                    return data
                }
                lastError = CETPaperCatalogError.invalidResponse(path)
            } catch { lastError = error }
        }
        if let base = rawURL(path: path, repository: repository, branch: branch) {
            for mirror in CETPaperCatalog.rawMirrors {
                guard let mirrored = URL(string: mirror + base.absoluteString) else { continue }
                do {
                    let data = try await fetch(mirrored)
                    if usable(data) { return data }
                    lastError = CETPaperCatalogError.invalidResponse(path)
                } catch { lastError = error }
            }
        }
        if let sha, let url = URL(string: "https://api.github.com/repos/\(repository)/git/blobs/\(sha)") {
            do {
                let data = try await fetch(url)
                let response = try JSONDecoder().decode(BlobResponse.self, from: data)
                if let decoded = Data(base64Encoded: response.content, options: .ignoreUnknownCharacters),
                   usable(decoded) {
                    return decoded
                }
            } catch { lastError = error }
        }
        if let lastError { throw lastError }
        throw CETPaperCatalogError.assetUnavailable("文件", path)
    }

    private func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 90)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("zhixu-cet-catalog", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CETPaperCatalogError.invalidResponse(url.lastPathComponent)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw CETPaperCatalogError.httpStatus(http.statusCode, url.lastPathComponent)
        }
        guard !data.isEmpty else { throw CETPaperCatalogError.invalidResponse(url.lastPathComponent) }
        return data
    }

    private func rawURL(path: String, repository: String, branch: String) -> URL? {
        CETPaperCatalog.rawURL(for: path, repository: repository, branch: branch)
    }

    private func contentsURL(path: String, repository: String, branch: String) -> URL? {
        let encoded = CETPaperCatalog.encodePath(path)
        return URL(string: "https://api.github.com/repos/\(repository)/contents/\(encoded)?ref=\(branch)")
    }

    private func blobURL(sha: String, repository: String) -> URL {
        URL(string: "https://api.github.com/repos/\(repository)/git/blobs/\(sha)")!
    }

    private struct ContentsResponse: Decodable {
        var content: String?
        var encoding: String?
        var size: Int?
        var sha: String?
    }

    private struct BlobResponse: Decodable {
        var content: String
        var encoding: String
    }

    private static func fileExtension(of path: String, fallback: String) -> String {
        let value = (path as NSString).pathExtension.lowercased()
        return value.isEmpty ? fallback : value
    }

    private func usable(_ data: Data) -> Bool {
        !data.isEmpty && !Self.looksLikeHTML(data)
    }

    private static func looksLikeHTML(_ data: Data) -> Bool {
        let prefix = String(decoding: data.prefix(64), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return prefix.hasPrefix("<!doctype") || prefix.hasPrefix("<html")
    }
}
