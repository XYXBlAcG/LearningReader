import Foundation

public struct GitHubFile: Sendable {
    public let data: Data
    public let sha: String
    public init(data: Data, sha: String) { self.data = data; self.sha = sha }
}

public final class GitHubSyncClient: @unchecked Sendable {
    private let session: URLSession
    public init(session: URLSession? = nil) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        self.session = session ?? URLSession(configuration: configuration)
    }

    public func branchHead(repository: Repository, branch: String, token: String) async throws -> String? {
        let path = "/repos/" + repository.fullName + "/git/ref/heads/" + branch.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!
        let (data, response) = try await send(path: path, method: "GET", token: token)
        guard let http = response as? HTTPURLResponse else { throw ReaderError.unavailable(0) }
        if http.statusCode == 404 { return nil }
        try NetworkSession.validate(response)
        struct Envelope: Decodable { struct Object: Decodable { let sha: String }; let object: Object }
        return try JSONDecoder().decode(Envelope.self, from: data).object.sha
    }

    public func createBranch(repository: Repository, branch: String, from sha: String, token: String) async throws {
        let path = "/repos/" + repository.fullName + "/git/refs"
        let body: [String: Any] = ["ref": "refs/heads/" + branch, "sha": sha]
        let (_, response) = try await send(path: path, method: "POST", token: token, body: body)
        guard let http = response as? HTTPURLResponse else { throw ReaderError.unavailable(0) }
        if http.statusCode == 422 { return }
        try NetworkSession.validate(response)
    }

    public func read(repository: Repository, path: String, branch: String, token: String) async throws -> GitHubFile? {
        let escaped = path.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)! }.joined(separator: "/")
        let url = "/repos/" + repository.fullName + "/contents/" + escaped + "?ref=" + branch.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        let (data, response) = try await send(path: url, method: "GET", token: token)
        guard let http = response as? HTTPURLResponse else { throw ReaderError.unavailable(0) }
        if http.statusCode == 404 { return nil }
        try NetworkSession.validate(response)
        struct Envelope: Decodable { let content: String; let encoding: String; let sha: String }
        let file = try JSONDecoder().decode(Envelope.self, from: data)
        guard file.encoding == "base64", let content = Data(base64Encoded: file.content.replacingOccurrences(of: "\n", with: "")) else { throw ReaderError.invalidSnapshot }
        return GitHubFile(data: content, sha: file.sha)
    }

    public func write(repository: Repository, path: String, branch: String, message: String, data: Data, sha: String?, token: String) async throws -> String {
        let escaped = path.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)! }.joined(separator: "/")
        var body: [String: Any] = ["message": message, "content": data.base64EncodedString(), "branch": branch]
        if let sha { body["sha"] = sha }
        let (responseData, response) = try await send(path: "/repos/" + repository.fullName + "/contents/" + escaped, method: "PUT", token: token, body: body)
        try NetworkSession.validate(response)
        struct Envelope: Decodable { struct Commit: Decodable { let sha: String }; let commit: Commit }
        return try JSONDecoder().decode(Envelope.self, from: responseData).commit.sha
    }

    private func send(path: String, method: String, token: String, body: [String: Any]? = nil) async throws -> (Data, URLResponse) {
        guard let url = URL(string: "https://api.github.com" + path) else { throw ReaderError.invalidRepository }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("LearningReader", forHTTPHeaderField: "User-Agent")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return try await session.data(for: request)
    }
}
