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
        let path = "/repos/" + repository.fullName + "/git/ref/heads/" + Self.component(branch)
        let (data, response) = try await send(path: path, method: "GET", token: token)
        guard let http = response as? HTTPURLResponse else { throw ReaderError.unavailable(0) }
        if http.statusCode == 404 { return nil }
        try GitHubRequestError.validate(data:data,response:response)
        struct Envelope: Decodable { struct Object: Decodable { let sha: String }; let object: Object }
        return try JSONDecoder().decode(Envelope.self, from: data).object.sha
    }

    public func createBranch(repository: Repository, branch: String, from sha: String, token: String) async throws {
        let path = "/repos/" + repository.fullName + "/git/refs"
        let body: [String: Any] = ["ref": "refs/heads/" + branch, "sha": sha]
        let (data, response) = try await send(path: path, method: "POST", token: token, body: body)
        guard let http = response as? HTTPURLResponse else { throw ReaderError.unavailable(0) }
        if http.statusCode == 422 { return }
        try GitHubRequestError.validate(data:data,response:response)
    }

    public func read(repository: Repository, path: String, branch: String, token: String) async throws -> GitHubFile? {
        let escaped = path.split(separator: "/").map { Self.component(String($0)) }.joined(separator: "/")
        let url = "/repos/" + repository.fullName + "/contents/" + escaped + "?ref=" + Self.component(branch)
        let (data, response) = try await send(path: url, method: "GET", token: token, accept: "application/vnd.github.object+json")
        guard let http = response as? HTTPURLResponse else { throw ReaderError.unavailable(0) }
        if http.statusCode == 404 { return nil }
        try GitHubRequestError.validate(data:data,response:response)
        struct Envelope: Decodable { let content: String; let encoding: String; let sha: String }
        let file = try JSONDecoder().decode(Envelope.self, from: data)
        if file.encoding == "none" {
            let path = "/repos/" + repository.fullName + "/git/blobs/" + Self.component(file.sha)
            let (content, response) = try await send(path: path, method: "GET", token: token, accept: "application/vnd.github.raw+json")
            try GitHubRequestError.validate(data: content, response: response)
            return GitHubFile(data: content, sha: file.sha)
        }
        guard file.encoding == "base64", let content = Data(base64Encoded: file.content.replacingOccurrences(of: "\n", with: "")) else { throw ReaderError.invalidSnapshot }
        return GitHubFile(data: content, sha: file.sha)
    }

    public func write(repository: Repository, path: String, branch: String, message: String, data: Data, sha: String?, token: String) async throws -> String {
        let escaped = path.split(separator: "/").map { Self.component(String($0)) }.joined(separator: "/")
        var body: [String: Any] = ["message": message, "content": data.base64EncodedString(), "branch": branch]
        if let sha { body["sha"] = sha }
        let (responseData, response) = try await send(path: "/repos/" + repository.fullName + "/contents/" + escaped, method: "PUT", token: token, body: body)
        try GitHubRequestError.validate(data:responseData,response:response)
        struct Envelope: Decodable { struct Commit: Decodable { let sha: String }; let commit: Commit }
        return try JSONDecoder().decode(Envelope.self, from: responseData).commit.sha
    }

    public func commitPersonalData(repository: Repository, branch: String, expectedHead: String,
                                   message: String, files: [String: Data], token: String) async throws -> String {
        guard !files.isEmpty, files.keys.allSatisfy({ $0.hasPrefix(".zhixu/") && CoursePath.valid($0) }) else {
            throw ReaderError.invalidPath
        }
        let query = """
        mutation CommitPersonalData($input: CreateCommitOnBranchInput!) {
          createCommitOnBranch(input: $input) { commit { oid } }
        }
        """
        let additions = files.sorted { $0.key < $1.key }.map {
            ["path": $0.key, "contents": $0.value.base64EncodedString()]
        }
        let input: [String: Any] = [
            "branch": ["repositoryNameWithOwner": repository.fullName, "branchName": branch],
            "expectedHeadOid": expectedHead, "message": ["headline": message],
            "fileChanges": ["additions": additions]
        ]
        let (data, response) = try await send(path: "/graphql", method: "POST", token: token,
                                              body: ["query": query, "variables": ["input": input]])
        try GitHubRequestError.validate(data: data, response: response)
        struct Result: Decodable {
            struct Errors: Decodable { let message: String }
            struct Body: Decodable {
                struct Mutation: Decodable {
                    struct Commit: Decodable { let oid: String }
                    let commit: Commit?
                }
                let createCommitOnBranch: Mutation?
            }
            let data: Body?
            let errors: [Errors]?
        }
        let result = try JSONDecoder().decode(Result.self, from: data)
        if let oid = result.data?.createCommitOnBranch?.commit?.oid, !oid.isEmpty { return oid }
        throw ReaderError.course(result.errors?.first?.message ?? "GitHub 未返回个人同步的提交 ID。")
    }

    public func create(repository:Repository,path:String,branch:String,message:String,data:Data,token:String)async throws->CourseFileWriteReceipt {
        guard CoursePath.valid(path),!data.isEmpty else{throw ReaderError.invalidPath}
        if let existing=try await read(repository:repository,path:path,branch:branch,token:token) {
            guard existing.data==data else{throw ReaderError.course("目标文件已存在且内容不同，未覆盖："+path)}
            return .init(revision:nil,duplicate:true)
        }
        let revision=try await write(repository:repository,path:path,branch:branch,message:message,data:data,sha:nil,token:token)
        return .init(revision:revision,duplicate:false)
    }

    private static func component(_ value:String)->String {value.addingPercentEncoding(withAllowedCharacters:.urlPathAllowed.subtracting(CharacterSet(charactersIn:"/?#%&+=")))!}

    private func send(path: String, method: String, token: String, body: [String: Any]? = nil,
                      accept: String = "application/vnd.github+json") async throws -> (Data, URLResponse) {
        guard let url = URL(string: "https://api.github.com" + path) else { throw ReaderError.invalidRepository }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("LearningReader", forHTTPHeaderField: "User-Agent")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return try await session.data(for: request)
    }
}
