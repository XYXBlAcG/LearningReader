import Foundation
import LearningCore

struct MacCourseGitInfo: Sendable {
    let root: URL
    let branch: String
    let scriptURL: URL?
    var usesScript: Bool { scriptURL != nil }
}

struct MacCourseChange: Identifiable, Sendable, Equatable {
    enum Kind: String, Sendable {
        case added, modified, deleted, renamed, copied, untracked, conflict, other
    }

    let id: String
    let status: String
    let path: String
    let oldPath: String?
    let kind: Kind

    var badge: String {
        switch kind {
        case .added: return "新增"
        case .modified: return "修改"
        case .deleted: return "删除"
        case .renamed: return "重命名"
        case .copied: return "复制"
        case .untracked: return "新增"
        case .conflict: return "冲突"
        case .other: return "变更"
        }
    }
}

struct MacCommandResult: Sendable {
    let status: Int32
    let output: String
}

enum MacCourseSyncError: LocalizedError {
    case notGitRepository
    case notRepositoryRoot(String)
    case detachedHead
    case missingRemote
    case command(String)
    case diverged
    case verification

    var errorDescription: String? {
        switch self {
        case .notGitRepository:
            return "这个课程目录不是 Git 仓库，无法提交并推送。"
        case .notRepositoryRoot(let root):
            return "课程目录不是 Git 仓库根目录（仓库根目录是 \(root)），请把课程添加到仓库根目录后再同步。"
        case .detachedHead:
            return "当前处于 detached HEAD，请先切换到需要推送的分支。"
        case .missingRemote:
            return "仓库没有配置 origin 远端，无法推送。"
        case .command(let detail):
            return detail
        case .diverged:
            return "本地与远端已分叉，本地提交已保留。请先运行课程目录中的 结束学习.py，或手动合并后再同步。"
        case .verification:
            return "推送后无法确认远端包含当前提交，请检查网络或远端分支。"
        }
    }
}

enum MacCourseGit {
    static let git = "/usr/bin/git"
    static let python = "/usr/bin/env"

    static func inspect(root: URL) async throws -> MacCourseGitInfo? {
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path) else {
            return nil
        }
        let top = try await run(git, ["rev-parse", "--show-toplevel"], cwd: root)
        guard top.status == 0 else { return nil }
        let topPath = top.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !topPath.isEmpty else { return nil }
        let topURL = URL(fileURLWithPath: topPath).standardizedFileURL.resolvingSymlinksInPath()
        let rootURL = root.standardizedFileURL.resolvingSymlinksInPath()
        guard topURL.path == rootURL.path else {
            throw MacCourseSyncError.notRepositoryRoot(topURL.path)
        }
        let branch = try await run(git, ["symbolic-ref", "--quiet", "--short", "HEAD"], cwd: root)
        let branchName = branch.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard branch.status == 0, !branchName.isEmpty else { throw MacCourseSyncError.detachedHead }
        let remote = try await run(git, ["remote", "get-url", "origin"], cwd: root)
        guard remote.status == 0 else { throw MacCourseSyncError.missingRemote }
        let script = root.appendingPathComponent("结束学习.py")
        let hasScript = FileManager.default.fileExists(atPath: script.path)
        return MacCourseGitInfo(root: root, branch: branchName, scriptURL: hasScript ? script : nil)
    }

    static func changedFiles(root: URL) async throws -> [MacCourseChange] {
        let result = try await run(git, ["status", "--porcelain=v1", "-z"], cwd: root)
        guard result.status == 0 else {
            throw MacCourseSyncError.command(commandError(result, fallback: "无法读取 Git 状态。"))
        }
        return parsePorcelain(result.output)
    }

    static func validate(root: URL, configuration: ImportConfiguration) async throws {
        try Task.checkCancellation()
        _ = try await BackgroundWork.run {
            try CourseIndexer.build(root: root, configuration: configuration)
        }
        try Task.checkCancellation()
    }

    static func scriptPreview(root: URL, script: URL, onLine: @escaping @Sendable (String) -> Void,
                              processBox: MacProcessBox? = nil) async throws -> String {
        try Task.checkCancellation()
        let result = try await run(python, ["python3", script.lastPathComponent, "--preview"], cwd: root,
                                   onLine: onLine, processBox: processBox)
        try Task.checkCancellation()
        guard result.status == 0 else {
            throw MacCourseSyncError.command(commandError(result, fallback: "结束学习.py --preview 失败。"))
        }
        return result.output
    }

    static func runScript(root: URL, script: URL, onLine: @escaping @Sendable (String) -> Void,
                          processBox: MacProcessBox? = nil) async throws -> Int32 {
        try Task.checkCancellation()
        let result = try await run(python, ["python3", script.lastPathComponent], cwd: root,
                                   onLine: onLine, processBox: processBox)
        try Task.checkCancellation()
        guard result.status == 0 else {
            throw MacCourseSyncError.command(commandError(result, fallback: "结束学习.py 执行失败。"))
        }
        return result.status
    }

    static func commitAndPush(root: URL, branch: String, configuration: ImportConfiguration,
                              log: @escaping @Sendable (String) -> Void,
                              processBox: MacProcessBox? = nil) async throws -> String {
        try Task.checkCancellation()
        log("正在校验课程内容…")
        try await validate(root: root, configuration: configuration)
        try Task.checkCancellation()
        log("正在暂存课程改动…")
        let add = try await run(git, ["add", "-A", "--", "."], cwd: root, processBox: processBox)
        try Task.checkCancellation()
        guard add.status == 0 else {
            throw MacCourseSyncError.command(commandError(add, fallback: "git add 失败。"))
        }
        let staged = try await run(git, ["diff", "--cached", "--quiet"], cwd: root, processBox: processBox)
        try Task.checkCancellation()
        if staged.status == 1 {
            let message = "知序课程更新 " + Self.timestamp()
            log("正在提交：\(message)")
            let commit = try await run(git, ["commit", "-m", message], cwd: root, processBox: processBox)
            try Task.checkCancellation()
            guard commit.status == 0 else {
                throw MacCourseSyncError.command(commandError(commit, fallback: "git commit 失败。"))
            }
        } else if staged.status != 0 {
            throw MacCourseSyncError.command(commandError(staged, fallback: "无法检查暂存区。"))
        } else {
            log("没有需要提交的改动，继续检查远端。")
        }

        try Task.checkCancellation()
        let remoteHeads = try await run(git, ["ls-remote", "--heads", "origin", branch], cwd: root, processBox: processBox)
        try Task.checkCancellation()
        guard remoteHeads.status == 0 else {
            throw MacCourseSyncError.command(commandError(remoteHeads, fallback: "无法读取远端分支。"))
        }
        let remoteExists = !remoteHeads.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if remoteExists {
            log("正在获取远端更新…")
            let fetch = try await run(git, ["fetch", "origin", branch], cwd: root, processBox: processBox)
            try Task.checkCancellation()
            guard fetch.status == 0 else {
                throw MacCourseSyncError.command(commandError(fetch, fallback: "git fetch 失败。"))
            }
            let counts = try await run(git, ["rev-list", "--left-right", "--count", "HEAD...origin/\(branch)"],
                                       cwd: root, processBox: processBox)
            try Task.checkCancellation()
            guard counts.status == 0 else {
                throw MacCourseSyncError.command(commandError(counts, fallback: "无法比较本地与远端。"))
            }
            let values = counts.output.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
                .compactMap { Int($0) }
            guard values.count >= 2 else {
                throw MacCourseSyncError.command("无法解析本地与远端的提交关系。")
            }
            let ahead = values[0], behind = values[1]
            if ahead > 0, behind > 0 { throw MacCourseSyncError.diverged }
            if behind > 0 {
                log("远端有新提交，正在快进…")
                let merge = try await run(git, ["merge", "--ff-only", "origin/\(branch)"],
                                          cwd: root, processBox: processBox)
                try Task.checkCancellation()
                guard merge.status == 0 else {
                    throw MacCourseSyncError.command(commandError(merge, fallback: "无法快进到远端提交。"))
                }
                log("正在校验快进后的课程…")
                try await validate(root: root, configuration: configuration)
            }
        }

        try Task.checkCancellation()
        let head = try await run(git, ["rev-parse", "HEAD"], cwd: root, processBox: processBox)
        try Task.checkCancellation()
        guard head.status == 0 else {
            throw MacCourseSyncError.command(commandError(head, fallback: "无法读取当前提交。"))
        }
        let headSHA = head.output.trimmingCharacters(in: .whitespacesAndNewlines)
        try Task.checkCancellation()
        log("正在推送到 origin/\(branch)…")
        let push = try await run(git, ["push", "--set-upstream", "origin", "HEAD:\(branch)"],
                                 cwd: root, processBox: processBox)
        try Task.checkCancellation()
        guard push.status == 0 else {
            throw MacCourseSyncError.command(commandError(push, fallback: "git push 失败。"))
        }
        let verify = try await run(git, ["ls-remote", "origin", "refs/heads/\(branch)"], cwd: root, processBox: processBox)
        try Task.checkCancellation()
        guard verify.status == 0 else {
            throw MacCourseSyncError.command(commandError(verify, fallback: "无法校验远端提交。"))
        }
        let remoteSHA = verify.output.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
            .first.map(String.init) ?? ""
        guard remoteSHA == headSHA else { throw MacCourseSyncError.verification }
        log("推送完成：\(String(headSHA.prefix(8)))")
        return headSHA
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: Date())
    }

    private static func commandError(_ result: MacCommandResult, fallback: String) -> String {
        let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return output.isEmpty ? fallback : fallback + "\n" + output
    }

    private static func parsePorcelain(_ output: String) -> [MacCourseChange] {
        let tokens = output.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        var rows: [MacCourseChange] = []
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            index += 1
            guard token.count >= 4 else { continue }
            let status = String(token.prefix(2))
            let path = String(token.dropFirst(3))
            var oldPath: String?
            if status.contains("R") || status.contains("C"), index < tokens.count {
                let previous = tokens[index]
                index += 1
                if !previous.isEmpty { oldPath = previous }
            }
            let kind: MacCourseChange.Kind
            if status.contains("U") || status == "AA" || status == "DD" {
                kind = .conflict
            } else if status == "??" {
                kind = .untracked
            } else if status.contains("R") {
                kind = .renamed
            } else if status.contains("C") {
                kind = .copied
            } else if status.contains("A") {
                kind = .added
            } else if status.contains("D") {
                kind = .deleted
            } else if status.contains("M") || status.contains("T") {
                kind = .modified
            } else {
                kind = .other
            }
            rows.append(MacCourseChange(id: status + ":" + path + ":" + (oldPath ?? ""),
                                        status: status, path: path, oldPath: oldPath, kind: kind))
        }
        return rows
    }

    private static func environment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let path = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        environment["PATH"] = path
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["LC_ALL"] = "en_US.UTF-8"
        return environment
    }

    static func run(_ executable: String, _ arguments: [String], cwd: URL,
                    onLine: (@Sendable (String) -> Void)? = nil,
                    processBox: MacProcessBox? = nil) async throws -> MacCommandResult {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = cwd
        process.environment = environment()
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let collector = OutputCollector(onLine: onLine)
        pipe.fileHandleForReading.readabilityHandler = { handle in
            collector.consume(handle.availableData)
        }
        let status = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int32, Error>) in
            process.terminationHandler = { finished in
                pipe.fileHandleForReading.readabilityHandler = nil
                collector.consume(pipe.fileHandleForReading.readDataToEndOfFile())
                collector.finish()
                continuation.resume(returning: finished.terminationStatus)
            }
            do {
                try Task.checkCancellation()
                try process.run()
                processBox?.set(process)
                if Task.isCancelled {
                    processBox?.clear(process)
                    process.terminate()
                }
            } catch {
                pipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(throwing: error)
            }
        }
        try Task.checkCancellation()
        return MacCommandResult(status: status, output: collector.text)
    }
}

private final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private var all = Data()
    private let onLine: (@Sendable (String) -> Void)?

    init(onLine: (@Sendable (String) -> Void)?) {
        self.onLine = onLine
    }

    var text: String {
        lock.lock(); defer { lock.unlock() }
        return String(decoding: all, as: UTF8.self)
    }

    func consume(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        all.append(data)
        buffer.append(data)
        var lines: [String] = []
        while let index = buffer.firstIndex(of: 0x0A) {
            let line = buffer[..<index]
            buffer.removeSubrange(buffer.startIndex...index)
            lines.append(String(decoding: line, as: UTF8.self))
        }
        lock.unlock()
        for line in lines where !line.isEmpty { onLine?(line) }
    }

    func finish() {
        lock.lock()
        let rest = buffer
        buffer.removeAll()
        lock.unlock()
        if !rest.isEmpty, let line = String(data: rest, encoding: .utf8), !line.isEmpty {
            onLine?(line)
        }
    }
}
