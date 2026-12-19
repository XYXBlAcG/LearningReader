import Foundation
import AICore
import LearningCore

enum MacRelayCETError: LocalizedError {
    case missingPaper
    case unsafePath(String)
    case invalidRepository
    case http(Int, String)
    case emptyFile(String)
    case invalidPayload(String)
    case htmlResponse(String)

    var errorDescription: String? {
        switch self {
        case .missingPaper: return "真题任务缺少试卷路径。"
        case .unsafePath(let path): return "真题路径无效：\(path)"
        case .invalidRepository: return "真题仓库名无效。"
        case .http(let status, let path): return "下载真题失败（HTTP \(status)）：\(path)"
        case .emptyFile(let path): return "下载到的真题文件为空：\(path)"
        case .invalidPayload(let name): return "真题任务字段无效：\(name)"
        case .htmlResponse(let path): return "下载到的不是真题文件（可能是网络拦截页）：\(path)"
        }
    }
}

/// Downloads CET paper bundles into the shared relay folder. The iPhone only
/// imports them after approval; no course files are touched on the Mac.
enum MacRelayCETDownloader {
    private static let defaultRepository = "0609x/CET46-Resources"
    private static let defaultBranch = "main"
    private static let rawMirrors = ["https://gh-proxy.com/", "https://ghproxy.net/"]

    static func prepare(task: AssistantRelayTask, store: AssistantRelayStore) async throws -> AssistantRelayResult {
        guard let payload = task.payload else { throw MacRelayCETError.missingPaper }
        guard let paperPath = payload["paperPath"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !paperPath.isEmpty else { throw MacRelayCETError.missingPaper }

        let repository = try validRepository(payload["repo"] ?? defaultRepository)
        let branch = try validBranch(payload["branch"] ?? defaultBranch)
        var artifacts: [String: String] = [:]

        let paper = try await download(path: paperPath, repository: repository, branch: branch)
        let paperName = artifactName(prefix: "paper", path: paperPath, fallback: "pdf")
        try store.writeArtifact(data: paper, name: paperName, taskID: task.id)
        artifacts["paper"] = paperName

        if let answerPath = payload["answerPath"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !answerPath.isEmpty {
            let answer = try await download(path: answerPath, repository: repository, branch: branch)
            let answerName = artifactName(prefix: "answer", path: answerPath, fallback: "pdf")
            try store.writeArtifact(data: answer, name: answerName, taskID: task.id)
            artifacts["answer"] = answerName
        }

        if let audioPath = payload["audioPath"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !audioPath.isEmpty {
            let data = try await download(path: audioPath, repository: repository, branch: branch)
            let name = artifactName(prefix: "audio", path: audioPath, fallback: "mp3")
            try store.writeArtifact(data: data, name: name, taskID: task.id)
            artifacts["audio"] = name
        }

        return AssistantRelayResult(
            taskID: task.id, status: .done, completedAt: Date(),
            deviceID: task.deviceID, prompt: task.prompt, title: task.title,
            artifacts: artifacts,
            summary: "真题已准备，等待 iPhone 审批",
            payload: payload,
            requiresApproval: true, mode: task.mode
        )
    }

    private static func artifactName(prefix: String, path: String, fallback: String) -> String {
        let ext = (path as NSString).pathExtension.lowercased()
        let safe = ext.range(of: #"^[a-z0-9]{1,8}$"#, options: .regularExpression) != nil ? ext : fallback
        return prefix + "." + safe
    }

    private static func validRepository(_ value: String) throws -> String {
        let pattern = #"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"#
        let components = value.split(separator: "/", omittingEmptySubsequences: false)
        guard value.range(of: pattern, options: .regularExpression) != nil,
              components.allSatisfy({ $0 != "." && $0 != ".." }) else {
            throw MacRelayCETError.invalidRepository
        }
        return value
    }

    private static func validBranch(_ value: String) throws -> String {
        let pattern = #"^[A-Za-z0-9._/-]+$"#
        guard !value.isEmpty, !value.contains(".."),
              !value.hasPrefix("/"), !value.hasSuffix("/"),
              value.range(of: pattern, options: .regularExpression) != nil else {
            throw MacRelayCETError.invalidPayload("branch")
        }
        return value
    }

    private static func encodedPath(_ path: String) throws -> String {
        guard !path.hasPrefix("/"), !path.contains("\\") else {
            throw MacRelayCETError.unsafePath(path)
        }
        let components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !components.isEmpty,
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw MacRelayCETError.unsafePath(path)
        }
        return components.map {
            $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? $0
        }.joined(separator: "/")
    }

    private static func download(path: String, repository: String, branch: String) async throws -> Data {
        let encoded = try encodedPath(path)
        if let data = try? await rawDownload(encoded: encoded, repository: repository, branch: branch),
           !data.isEmpty, !looksLikeHTML(data) {
            return try validate(data, path: path)
        }
        if let data = try? await apiDownload(encoded: encoded, repository: repository,
                                             branch: branch, path: path),
           !data.isEmpty {
            return try validate(data, path: path)
        }
        for mirror in rawMirrors {
            if let data = try? await mirrorDownload(mirror: mirror, encoded: encoded,
                                                    repository: repository, branch: branch),
               !data.isEmpty, !looksLikeHTML(data) {
                return try validate(data, path: path)
            }
        }
        throw MacRelayCETError.emptyFile(path)
    }

    private static func mirrorDownload(mirror: String, encoded: String, repository: String,
                                       branch: String) async throws -> Data {
        guard let url = URL(string: mirror + "https://raw.githubusercontent.com/\(repository)/\(branch)/\(encoded)") else {
            throw MacRelayCETError.unsafePath(encoded)
        }
        let (data, response) = try await session.data(for: request(url: url))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw MacRelayCETError.http((response as? HTTPURLResponse)?.statusCode ?? -1, encoded)
        }
        return data
    }

    private static func validate(_ data: Data, path: String) throws -> Data {
        guard !looksLikeHTML(data) else { throw MacRelayCETError.htmlResponse(path) }
        if path.lowercased().hasSuffix(".pdf"),
           !data.starts(with: Data("%PDF".utf8)) {
            throw MacRelayCETError.invalidPayload("PDF 文件头")
        }
        return data
    }

    private static func looksLikeHTML(_ data: Data) -> Bool {
        let prefix = String(decoding: data.prefix(64), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return prefix.hasPrefix("<!doctype") || prefix.hasPrefix("<html")
    }

    private static func rawDownload(encoded: String, repository: String, branch: String) async throws -> Data {
        guard let url = URL(string: "https://raw.githubusercontent.com/\(repository)/\(branch)/\(encoded)") else {
            throw MacRelayCETError.unsafePath(encoded)
        }
        let (data, response) = try await session.data(for: request(url: url))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw MacRelayCETError.http((response as? HTTPURLResponse)?.statusCode ?? -1, encoded)
        }
        return data
    }

    private static func apiDownload(encoded: String, repository: String, branch: String, path: String) async throws -> Data {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/contents/\(encoded)?ref=\(branch)") else {
            throw MacRelayCETError.unsafePath(encoded)
        }
        let (data, response) = try await session.data(for: request(url: url))
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard status == 200 else { throw MacRelayCETError.http(status, path) }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MacRelayCETError.invalidPayload("contents")
        }
        if let content = object["content"] as? String,
           let decoded = Data(base64Encoded: content, options: .ignoreUnknownCharacters),
           !decoded.isEmpty {
            return decoded
        }
        if let downloadURL = object["download_url"] as? String,
           let url = URL(string: downloadURL) {
            let (remote, response) = try await session.data(for: request(url: url))
            let remoteStatus = (response as? HTTPURLResponse)?.statusCode ?? -1
            if remoteStatus == 200, !remote.isEmpty { return remote }
        }
        if let sha = object["sha"] as? String {
            return try await blobDownload(sha: sha, repository: repository, path: path)
        }
        throw MacRelayCETError.emptyFile(path)
    }

    private static func blobDownload(sha: String, repository: String, path: String) async throws -> Data {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/git/blobs/\(sha)") else {
            throw MacRelayCETError.invalidPayload("blob")
        }
        let (data, response) = try await session.data(for: request(url: url))
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard status == 200 else { throw MacRelayCETError.http(status, path) }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = object["content"] as? String,
              let decoded = Data(base64Encoded: content, options: .ignoreUnknownCharacters) else {
            throw MacRelayCETError.invalidPayload("blob content")
        }
        return decoded
    }

    private static func request(url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 120
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("ZhixuMac/1.0", forHTTPHeaderField: "User-Agent")
        return request
    }

    private static var session: URLSession { .shared }
}
