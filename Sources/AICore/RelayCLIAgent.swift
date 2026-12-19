#if os(macOS)
import Foundation
import Darwin

public enum RelayCLIKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case codex
    case claude

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .codex: return "Codex"
        case .claude: return "Claude Code"
        }
    }

    public var executableName: String { rawValue }

    public var requiredAPI: AIProtocol {
        switch self {
        case .codex: return .responses
        case .claude: return .anthropic
        }
    }
}

public struct RelayCLIDetection: Equatable, Sendable, Identifiable {
    public var kind: RelayCLIKind
    public var executablePath: String?
    public var version: String?
    public var installed: Bool
    public var headlessReady: Bool
    public var detail: String?

    public var id: String { kind.rawValue }

    public init(kind: RelayCLIKind, executablePath: String? = nil, version: String? = nil,
                installed: Bool, headlessReady: Bool, detail: String? = nil) {
        self.kind = kind
        self.executablePath = executablePath
        self.version = version
        self.installed = installed
        self.headlessReady = headlessReady
        self.detail = detail
    }

    /// Availability for running a course task with the Mac's configured text profile.
    public func isReady(for profile: AIProfile?) -> Bool {
        guard installed, headlessReady, let profile else { return false }
        return profile.api == kind.requiredAPI && !profile.modelID.isEmpty
    }
}

public struct RelayCLIProcessRequest: Equatable, Sendable {
    public var executable: URL
    public var arguments: [String]
    public var environment: [String: String]
    public var workingDirectory: URL

    public init(executable: URL, arguments: [String], environment: [String: String],
                workingDirectory: URL) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.workingDirectory = workingDirectory
    }
}

public struct RelayCLIProcessResult: Equatable, Sendable {
    public var exitCode: Int32
    public var stdout: String
    public var stderr: String
    public var cancelled: Bool

    public init(exitCode: Int32, stdout: String, stderr: String, cancelled: Bool = false) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.cancelled = cancelled
    }
}

public protocol RelayCLIProcessRunning: Sendable {
    func run(_ request: RelayCLIProcessRequest,
             onStdoutLine: @escaping @Sendable (String) async -> Void,
             onStderrLine: @escaping @Sendable (String) async -> Void) async throws -> RelayCLIProcessResult
}

public enum RelayCLIProcessError: LocalizedError {
    case spawnFailed(String)
    case pipeFailed

    public var errorDescription: String? {
        switch self {
        case .spawnFailed(let reason): return "无法启动外部 CLI：\(reason)"
        case .pipeFailed: return "无法创建外部 CLI 输出管道。"
        }
    }
}

/// Launches the CLI in its own process group, streams stdout/stderr line by line
/// and terminates the whole group (TERM then KILL) when the Swift task is cancelled.
public final class RelayCLIProcessRunner: RelayCLIProcessRunning, @unchecked Sendable {
    public init() {}

    public func run(_ request: RelayCLIProcessRequest,
                    onStdoutLine: @escaping @Sendable (String) async -> Void,
                    onStderrLine: @escaping @Sendable (String) async -> Void) async throws -> RelayCLIProcessResult {
        try Task.checkCancellation()
        let controller = RelayProcessController()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let spawned = try Self.spawn(request)
            _ = controller.attach(pid: spawned.pid)
            let stdoutHandle = FileHandle(fileDescriptor: spawned.stdoutFD, closeOnDealloc: true)
            let stderrHandle = FileHandle(fileDescriptor: spawned.stderrFD, closeOnDealloc: true)
            let collector = RelayLineCollector()
            async let stdoutReader: Void = Self.consume(stdoutHandle, collector: collector, isStdout: true, onLine: onStdoutLine)
            async let stderrReader: Void = Self.consume(stderrHandle, collector: collector, isStdout: false, onLine: onStderrLine)
            let waitStatus = await Task.detached(priority: .utility) {
                Self.wait(pid: spawned.pid, controller: controller)
            }.value
            _ = await (stdoutReader, stderrReader)
            let output = collector.snapshot()
            return RelayCLIProcessResult(
                exitCode: waitStatus.exitCode,
                stdout: output.stdout,
                stderr: output.stderr,
                cancelled: waitStatus.cancelled || controller.wasCancelled || Task.isCancelled
            )
        } onCancel: {
            controller.cancel()
        }
    }

    private static func spawn(_ request: RelayCLIProcessRequest) throws -> (pid: pid_t, stdoutFD: Int32, stderrFD: Int32) {
        var outPipe: [Int32] = [0, 0]
        var errPipe: [Int32] = [0, 0]
        guard pipe(&outPipe) == 0 else { throw RelayCLIProcessError.pipeFailed }
        guard pipe(&errPipe) == 0 else {
            Darwin.close(outPipe[0]); Darwin.close(outPipe[1])
            throw RelayCLIProcessError.pipeFailed
        }
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attributes)
        }
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 6)
        posix_spawn_file_actions_adddup2(&actions, outPipe[1], STDOUT_FILENO)
        posix_spawn_file_actions_addclose(&actions, outPipe[0])
        posix_spawn_file_actions_addclose(&actions, outPipe[1])
        posix_spawn_file_actions_adddup2(&actions, errPipe[1], STDERR_FILENO)
        posix_spawn_file_actions_addclose(&actions, errPipe[0])
        posix_spawn_file_actions_addclose(&actions, errPipe[1])
        posix_spawn_file_actions_addchdir_np(&actions, request.workingDirectory.path)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attributes, 0)

        let arguments = [request.executable.path] + request.arguments
        var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) }
        argv.append(nil)
        let environment = request.environment.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        var envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup($0) }
        envp.append(nil)
        defer {
            for pointer in argv { free(pointer) }
            for pointer in envp { free(pointer) }
        }
        var pid: pid_t = 0
        let status = posix_spawn(&pid, request.executable.path, &actions, &attributes, argv, envp)
        if status != 0 {
            Darwin.close(outPipe[0]); Darwin.close(outPipe[1])
            Darwin.close(errPipe[0]); Darwin.close(errPipe[1])
            throw RelayCLIProcessError.spawnFailed(String(cString: strerror(status)))
        }
        Darwin.close(outPipe[1])
        Darwin.close(errPipe[1])
        return (pid, outPipe[0], errPipe[0])
    }

    private static func wait(pid: pid_t, controller: RelayProcessController) -> (exitCode: Int32, cancelled: Bool) {
        var status: Int32 = 0
        while true {
            let result = waitpid(pid, &status, 0)
            if result == -1 && errno == EINTR { continue }
            break
        }
        controller.reaped()
        if (status & 0x7f) == 0 {
            return ((status >> 8) & 0xff, false)
        }
        return (128 + (status & 0x7f), false)
    }

    private static func consume(_ handle: FileHandle, collector: RelayLineCollector, isStdout: Bool,
                                onLine: @escaping @Sendable (String) async -> Void) async {
        do {
            for try await line in handle.bytes.lines {
                collector.append(line, isStdout: isStdout)
                await onLine(line)
            }
        } catch {
            // The pipe closes when the child exits or is terminated.
        }
        try? handle.close()
    }
}

private final class RelayProcessController: @unchecked Sendable {
    private let lock = NSLock()
    private var pid: pid_t?
    private var cancelled = false
    private var finished = false

    var wasCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    /// Returns true if cancellation was already requested, so the caller should terminate immediately.
    @discardableResult
    func attach(pid: pid_t) -> Bool {
        lock.lock()
        self.pid = pid
        let alreadyCancelled = cancelled
        lock.unlock()
        if alreadyCancelled { terminate(pid: pid) }
        return alreadyCancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let pid = self.pid
        lock.unlock()
        if let pid { terminate(pid: pid) }
    }

    func reaped() {
        lock.lock()
        finished = true
        pid = nil
        lock.unlock()
    }

    private func terminate(pid: pid_t) {
        kill(-pid, SIGTERM)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let shouldKill = !self.finished
            self.lock.unlock()
            if shouldKill { kill(-pid, SIGKILL) }
        }
    }
}

private final class RelayLineCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var stdout = ""
    private var stderr = ""
    private let limit = 2_000_000

    func append(_ line: String, isStdout: Bool) {
        lock.lock(); defer { lock.unlock() }
        if isStdout {
            if stdout.utf8.count < limit { stdout += line; stdout += "\n" }
        } else {
            if stderr.utf8.count < limit { stderr += line; stderr += "\n" }
        }
    }

    func snapshot() -> (stdout: String, stderr: String) {
        lock.lock(); defer { lock.unlock() }
        return (stdout, stderr)
    }
}

public enum RelayCLIError: LocalizedError, Equatable {
    case notInstalled(RelayCLIKind)
    case notReady(String)
    case missingProfile
    case missingKey
    case incompatibleProtocol(RelayCLIKind, String)
    case invalidProfile
    case emptyPrompt
    case emptyResult
    case failed(Int32, String)
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .notInstalled(let kind):
            return "未检测到 \(kind.displayName)，请先安装 \(kind.executableName) 命令行工具。"
        case .notReady(let reason):
            return reason
        case .missingProfile:
            return "请先在知序的 AI 设置中配置并选择默认文字服务。"
        case .missingKey:
            return "所选 AI 服务缺少 API Key，请先在知序的 AI 设置中填写。"
        case .incompatibleProtocol(let kind, let protocolTitle):
            let expected = kind.requiredAPI.title
            return "\(kind.displayName) 需要 \(expected) 兼容接口，而知序当前服务是「\(protocolTitle)」。请切换到兼容服务，或使用其他 CLI。"
        case .invalidProfile:
            return "AI 服务配置无效，请检查 HTTPS API 地址和模型 ID。"
        case .emptyPrompt:
            return "任务内容不能为空。"
        case .emptyResult:
            return "CLI 没有返回可显示的结果。"
        case .failed(let code, let message):
            if message.isEmpty { return "CLI 执行失败（退出码 \(code)）。" }
            return "CLI 执行失败（退出码 \(code)）：\(message)"
        case .timedOut:
            return "检测 CLI 超时。"
        }
    }
}

public struct RelayCLIProgressUpdate: Equatable, Sendable {
    public var partialText: String?
    public var step: String?

    public init(partialText: String? = nil, step: String? = nil) {
        self.partialText = partialText
        self.step = step
    }
}

public struct RelayCLIResult: Equatable, Sendable {
    public var kind: RelayCLIKind
    public var text: String
    public var rawOutput: String
    public var log: String
    public var steps: [String]

    public init(kind: RelayCLIKind, text: String, rawOutput: String = "", log: String = "", steps: [String] = []) {
        self.kind = kind
        self.text = text
        self.rawOutput = rawOutput
        self.log = log
        self.steps = steps
    }
}

public final class RelayCLIAgent: @unchecked Sendable {
    private let runner: any RelayCLIProcessRunning
    private let searchPaths: [String]?

    public init(runner: any RelayCLIProcessRunning = RelayCLIProcessRunner(), searchPaths: [String]? = nil) {
        self.runner = runner
        self.searchPaths = searchPaths
    }

    public func executableURL(for kind: RelayCLIKind) -> URL? {
        let manager = FileManager.default
        var directories: [String] = []
        if let searchPaths {
            directories = searchPaths
        } else {
            directories += [
                "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
                manager.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path,
                manager.homeDirectoryForCurrentUser.appendingPathComponent(".claude/local").path,
                manager.homeDirectoryForCurrentUser.appendingPathComponent("bin").path
            ]
            if let path = ProcessInfo.processInfo.environment["PATH"] {
                directories += path.split(separator: ":").map(String.init)
            }
        }
        var seen = Set<String>()
        for directory in directories where seen.insert(directory).inserted {
            let url = URL(fileURLWithPath: directory).appendingPathComponent(kind.executableName)
            if manager.isExecutableFile(atPath: url.path) { return url }
        }
        return nil
    }

    public func detectAll() async -> [RelayCLIDetection] {
        var results: [RelayCLIDetection] = []
        for kind in RelayCLIKind.allCases {
            results.append(await detect(kind))
        }
        return results
    }

    public func detect(_ kind: RelayCLIKind) async -> RelayCLIDetection {
        guard let executable = executableURL(for: kind) else {
            return RelayCLIDetection(kind: kind, installed: false, headlessReady: false,
                                     detail: "未检测到 \(kind.displayName)，请先安装 \(kind.executableName)。")
        }
        let environment = Self.probeEnvironment(executable: executable)
        let cwd = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let versionRequest = RelayCLIProcessRequest(
            executable: executable,
            arguments: ["--version"],
            environment: environment,
            workingDirectory: cwd
        )
        let versionResult: RelayCLIProcessResult?
        do {
            versionResult = try await probe(versionRequest, timeout: 8)
        } catch {
            return RelayCLIDetection(kind: kind, executablePath: executable.path, installed: true,
                                     headlessReady: false,
                                     detail: "无法读取版本：\(error.localizedDescription)")
        }
        guard let versionResult, versionResult.exitCode == 0 else {
            return RelayCLIDetection(kind: kind, executablePath: executable.path, installed: true,
                                     headlessReady: false,
                                     detail: versionResult == nil ? "版本检测超时。" : "版本命令执行失败。")
        }
        let version = (versionResult.stdout + "\n" + versionResult.stderr)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        switch kind {
        case .codex:
            return RelayCLIDetection(kind: kind, executablePath: executable.path,
                                     version: version, installed: true, headlessReady: true,
                                     detail: "可用：通过知序 Responses 配置运行。")
        case .claude:
            let helpRequest = RelayCLIProcessRequest(
                executable: executable,
                arguments: ["--help"],
                environment: environment,
                workingDirectory: cwd
            )
            do {
                guard let help = try await probe(helpRequest, timeout: 8), help.exitCode == 0 else {
                    return RelayCLIDetection(kind: kind, executablePath: executable.path,
                                             version: version, installed: true, headlessReady: false,
                                             detail: "无法检测非交互参数，已禁用。")
                }
                let text = help.stdout + "\n" + help.stderr
                let required = ["--print", "--output-format", "--permission-mode", "--allowedTools", "--settings"]
                let missing = required.filter { !text.contains($0) }
                if missing.isEmpty {
                    return RelayCLIDetection(kind: kind, executablePath: executable.path,
                                             version: version, installed: true, headlessReady: true,
                                             detail: "可用：通过知序 Anthropic 配置运行。")
                }
                return RelayCLIDetection(kind: kind, executablePath: executable.path,
                                         version: version, installed: true, headlessReady: false,
                                         detail: "当前版本不支持所需隔离参数（\(missing.joined(separator: "、"))），已禁用。")
            } catch {
                return RelayCLIDetection(kind: kind, executablePath: executable.path,
                                         version: version, installed: true, headlessReady: false,
                                         detail: "无法检测非交互参数：\(error.localizedDescription)")
            }
        }
    }

    public func run(kind: RelayCLIKind, courseRoot: URL, prompt: String,
                    profile: AIProfile, apiKey: String,
                    onProgress: @escaping @Sendable (RelayCLIProgressUpdate) async -> Void = { _ in }) async throws -> RelayCLIResult {
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrompt.isEmpty else { throw RelayCLIError.emptyPrompt }
        guard let executable = executableURL(for: kind) else { throw RelayCLIError.notInstalled(kind) }
        guard profile.api == kind.requiredAPI else {
            throw RelayCLIError.incompatibleProtocol(kind, profile.api.title)
        }
        guard !profile.modelID.isEmpty else { throw RelayCLIError.invalidProfile }
        _ = try? profile.endpoint()
        guard let endpoint = try? profile.endpoint(), endpoint.scheme == "https" else {
            throw RelayCLIError.invalidProfile
        }
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { throw RelayCLIError.missingKey }
        let root = courseRoot.standardizedFileURL.resolvingSymlinksInPath()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw RelayCLIError.notReady("课程目录不可用。")
        }

        let manager = FileManager.default
        let temp = manager.temporaryDirectory.appendingPathComponent("zhixu-cli-" + UUID().uuidString.lowercased(), isDirectory: true)
        try manager.createDirectory(at: temp, withIntermediateDirectories: true)
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: temp.path)
        defer { try? manager.removeItem(at: temp) }
        let home = temp.appendingPathComponent("home", isDirectory: true)
        let tmp = temp.appendingPathComponent("tmp", isDirectory: true)
        try manager.createDirectory(at: home, withIntermediateDirectories: true)
        try manager.createDirectory(at: tmp, withIntermediateDirectories: true)
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.path)
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tmp.path)

        var environment = Self.isolatedEnvironment(executable: executable, home: home, tmp: tmp)
        var arguments: [String]
        var finalMessageURL: URL?
        switch kind {
        case .codex:
            let codexHome = temp.appendingPathComponent("codex", isDirectory: true)
            try manager.createDirectory(at: codexHome, withIntermediateDirectories: true)
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: codexHome.path)
            let baseURL = Self.codexBaseURL(from: endpoint)
            // `--ignore-user-config` makes Codex skip `$CODEX_HOME/config.toml`,
            // so every provider value is passed explicitly as a TOML override.
            let overrides = [
                "model=\"\(Self.tomlEscaped(profile.modelID))\"",
                "model_provider=\"zhixu\"",
                "approval_policy=\"never\"",
                "model_providers.zhixu.name=\"Zhixu\"",
                "model_providers.zhixu.base_url=\"\(Self.tomlEscaped(baseURL))\"",
                "model_providers.zhixu.env_key=\"ZHIXU_RELAY_API_KEY\"",
                "model_providers.zhixu.wire_api=\"responses\""
            ]
            var overrideArguments: [String] = []
            for value in overrides { overrideArguments += ["-c", value] }
            environment["CODEX_HOME"] = codexHome.path
            environment["HOME"] = home.path
            environment["ZHIXU_RELAY_API_KEY"] = trimmedKey
            let finalURL = temp.appendingPathComponent("last-message.txt")
            finalMessageURL = finalURL
            arguments = [
                "exec", "--ignore-user-config", "--ephemeral", "--skip-git-repo-check",
                "--cd", root.path, "--sandbox", "workspace-write", "--json"
            ] + overrideArguments + ["--output-last-message", finalURL.path, trimmedPrompt]
        case .claude:
            let claudeHome = temp.appendingPathComponent("claude", isDirectory: true)
            let config = temp.appendingPathComponent("claude-config", isDirectory: true)
            try manager.createDirectory(at: claudeHome, withIntermediateDirectories: true)
            try manager.createDirectory(at: config, withIntermediateDirectories: true)
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: claudeHome.path)
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: config.path)
            let settings: [String: Any] = [
                "permissions": [
                    "defaultMode": "acceptEdits",
                    "allow": ["Read", "Edit", "Write", "Glob", "Grep"],
                    "deny": ["Bash", "WebFetch", "WebSearch"]
                ]
            ]
            let settingsURL = temp.appendingPathComponent("settings.json")
            let settingsData = try JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys])
            try settingsData.write(to: settingsURL, options: [.atomic])
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: settingsURL.path)
            environment["CLAUDE_CONFIG_DIR"] = config.path
            environment["HOME"] = claudeHome.path
            environment["ANTHROPIC_BASE_URL"] = Self.claudeBaseURL(from: endpoint)
            environment["ANTHROPIC_AUTH_TOKEN"] = trimmedKey
            environment["ANTHROPIC_API_KEY"] = trimmedKey
            environment["ANTHROPIC_MODEL"] = profile.modelID
            environment["ANTHROPIC_DEFAULT_HAIKU_MODEL"] = profile.modelID
            environment["ANTHROPIC_DEFAULT_SONNET_MODEL"] = profile.modelID
            environment["ANTHROPIC_DEFAULT_OPUS_MODEL"] = profile.modelID
            environment["CLAUDE_CODE_SUBAGENT_MODEL"] = profile.modelID
            environment["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
            arguments = [
                "--print", trimmedPrompt, "--output-format", "stream-json", "--verbose",
                "--permission-mode", "acceptEdits",
                "--allowedTools", "Read,Edit,Write,Glob,Grep",
                "--settings", settingsURL.path
            ]
        }

        let parser = RelayCLIOutputParser()
        let request = RelayCLIProcessRequest(executable: executable, arguments: arguments,
                                             environment: environment, workingDirectory: root)
        let result: RelayCLIProcessResult
        do {
            result = try await runner.run(request, onStdoutLine: { line in
                if let update = await parser.consumeStdout(line, kind: kind) {
                    let safe = RelayCLIProgressUpdate(
                        partialText: update.partialText.map { Self.redact($0, key: trimmedKey) },
                        step: update.step.map { Self.redact($0, key: trimmedKey) }
                    )
                    await onProgress(safe)
                }
            }, onStderrLine: { line in
                await parser.consumeStderr(line)
            })
        } catch is CancellationError {
            throw CancellationError()
        }
        if result.cancelled || Task.isCancelled { throw CancellationError() }
        let snapshot = await parser.snapshot()
        let rawOutput = Self.redact(result.stdout, key: trimmedKey)
        let log = Self.redact(result.stderr, key: trimmedKey)
        if result.exitCode != 0 {
            let message = Self.lastMeaningfulLine(log.isEmpty ? rawOutput : log)
            throw RelayCLIError.failed(result.exitCode, String(message.prefix(600)))
        }
        var text = ""
        if let finalMessageURL,
           let data = try? Data(contentsOf: finalMessageURL),
           let saved = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !saved.isEmpty {
            text = saved
        }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text = [snapshot.finalMessage, snapshot.resultText, snapshot.partialText]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty } ?? ""
        }
        let safeText = Self.redact(text, key: trimmedKey)
        guard !safeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RelayCLIError.emptyResult
        }
        let steps = snapshot.steps.suffix(40).map { Self.redact($0, key: trimmedKey) }
        return RelayCLIResult(kind: kind, text: safeText, rawOutput: rawOutput, log: log,
                              steps: Array(steps))
    }

    private func probe(_ request: RelayCLIProcessRequest, timeout: Double) async throws -> RelayCLIProcessResult? {
        let runner = self.runner
        return try await withThrowingTaskGroup(of: RelayCLIProcessResult?.self) { group in
            group.addTask { () -> RelayCLIProcessResult? in
                try await runner.run(request, onStdoutLine: { _ in }, onStderrLine: { _ in })
            }
            group.addTask { () -> RelayCLIProcessResult? in
                try await Task.sleep(for: .seconds(timeout))
                return nil
            }
            guard let first = try await group.next() else { return nil }
            group.cancelAll()
            return first
        }
    }

    private static func probeEnvironment(executable: URL) -> [String: String] {
        let basePath = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
        let path = executable.deletingLastPathComponent().path + ":" + basePath
        return [
            "PATH": path,
            "HOME": NSHomeDirectory(),
            "TMPDIR": NSTemporaryDirectory(),
            "TERM": "dumb",
            "NO_COLOR": "1",
            "LANG": "en_US.UTF-8"
        ]
    }

    private static func isolatedEnvironment(executable: URL, home: URL, tmp: URL) -> [String: String] {
        let originalPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let basePath = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
        var parts = [executable.deletingLastPathComponent().path, basePath]
        if !originalPath.isEmpty { parts.append(originalPath) }
        var environment: [String: String] = [
            "PATH": parts.joined(separator: ":"),
            "HOME": home.path,
            "TMPDIR": tmp.path,
            "LANG": "en_US.UTF-8",
            "TERM": "dumb",
            "NO_COLOR": "1",
            "XDG_CONFIG_HOME": home.appendingPathComponent(".config").path,
            "XDG_CACHE_HOME": home.appendingPathComponent(".cache").path,
            "XDG_DATA_HOME": home.appendingPathComponent(".local/share").path
        ]
        let passthrough = [
            "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY",
            "http_proxy", "https_proxy", "all_proxy", "no_proxy",
            "SSL_CERT_FILE", "SSL_CERT_DIR", "NODE_EXTRA_CA_CERTS"
        ]
        let current = ProcessInfo.processInfo.environment
        for key in passthrough {
            if let value = current[key], !value.isEmpty { environment[key] = value }
        }
        return environment
    }

    private static func codexBaseURL(from endpoint: URL) -> String {
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            return endpoint.absoluteString
        }
        var path = components.path
        for suffix in ["/responses", "/chat/completions"] where path.hasSuffix(suffix) {
            path.removeLast(suffix.count)
            break
        }
        while path.hasSuffix("/") { path.removeLast() }
        components.path = path.isEmpty ? "" : path
        components.query = nil
        components.fragment = nil
        return (components.url?.absoluteString ?? endpoint.absoluteString).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func claudeBaseURL(from endpoint: URL) -> String {
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            return endpoint.absoluteString
        }
        var path = components.path
        for suffix in ["/messages", "/responses", "/chat/completions"] where path.hasSuffix(suffix) {
            path.removeLast(suffix.count)
            break
        }
        if path.hasSuffix("/v1") { path.removeLast(3) }
        while path.hasSuffix("/") { path.removeLast() }
        components.path = path.isEmpty ? "" : path
        components.query = nil
        components.fragment = nil
        return (components.url?.absoluteString ?? endpoint.absoluteString).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func tomlEscaped(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
    }

    private static func redact(_ text: String, key: String) -> String {
        guard !key.isEmpty else { return text }
        return text.replacingOccurrences(of: key, with: "[已隐藏]")
    }

    private static func lastMeaningfulLine(_ text: String) -> String {
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return lines.last.map { String($0.prefix(600)) } ?? ""
    }
}

public struct RelayCLIOutputSnapshot: Equatable, Sendable {
    public var partialText: String
    public var finalMessage: String
    public var resultText: String
    public var errorMessage: String?
    public var steps: [String]
}

actor RelayCLIOutputParser {
    private var partialText = ""
    private var finalMessage = ""
    private var resultText = ""
    private var errorMessage: String?
    private var steps: [String] = []

    func consumeStderr(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let object = Self.decodeObject(trimmed) {
            consumeClaudeObject(object, rawType: object["type"] as? String ?? "")
        }
    }

    func consumeStdout(_ line: String, kind: RelayCLIKind) -> RelayCLIProgressUpdate? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let object = Self.decodeObject(trimmed) else {
            return nil
        }
        switch kind {
        case .codex:
            return consumeCodexObject(object)
        case .claude:
            return consumeClaudeObject(object, rawType: object["type"] as? String ?? "")
        }
    }

    func snapshot() -> RelayCLIOutputSnapshot {
        RelayCLIOutputSnapshot(partialText: partialText, finalMessage: finalMessage,
                               resultText: resultText, errorMessage: errorMessage, steps: steps)
    }

    private static func decodeObject(_ line: String) -> [String: Any]? {
        guard line.first == "{" || line.first == "[",
              let data = line.data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: data),
              let object = value as? [String: Any] else { return nil }
        return object
    }

    private func recordStep(_ value: String) -> RelayCLIProgressUpdate {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return RelayCLIProgressUpdate(partialText: partialText) }
        if steps.last != trimmed {
            steps.append(String(trimmed.prefix(240)))
        }
        return RelayCLIProgressUpdate(partialText: partialText, step: String(trimmed.prefix(240)))
    }

    private func updateText(_ text: String, isFinal: Bool) -> RelayCLIProgressUpdate {
        let value = String(text.prefix(400_000))
        if isFinal { finalMessage = value }
        partialText = value
        return RelayCLIProgressUpdate(partialText: value, step: nil)
    }

    private func consumeCodexObject(_ object: [String: Any]) -> RelayCLIProgressUpdate? {
        let type = object["type"] as? String ?? ""
        if let nested = object["msg"] as? [String: Any] {
            let nestedType = nested["type"] as? String ?? ""
            if nestedType.contains("agent_message") {
                if let delta = nested["delta"] as? String {
                    partialText += String(delta.prefix(400_000))
                    return RelayCLIProgressUpdate(partialText: partialText, step: nil)
                }
                if let text = (nested["message"] as? String) ?? (nested["text"] as? String) {
                    return updateText(text, isFinal: nestedType == "agent_message")
                }
            }
            if nestedType.contains("exec_command") || nestedType.contains("patch") {
                return recordStep(nestedType)
            }
            return nil
        }
        switch type {
        case "thread.started":
            return recordStep("已连接到 CLI")
        case "turn.started":
            return recordStep("开始处理课程任务")
        case "turn.completed":
            return recordStep("CLI 已完成")
        case "error":
            let message = (object["message"] as? String) ?? (object["error"] as? String) ?? "CLI 返回错误"
            errorMessage = message
            return recordStep(message)
        case "turn.failed":
            let nested = object["error"] as? [String: Any]
            let message = (nested?["message"] as? String) ?? (object["message"] as? String) ?? "CLI 回合失败"
            errorMessage = message
            return recordStep(message)
        case "item.updated", "item.completed", "item.started":
            guard let item = object["item"] as? [String: Any] else { return nil }
            let itemType = item["type"] as? String ?? ""
            switch itemType {
            case "agent_message", "assistant_message", "message":
                if let text = (item["text"] as? String) ?? (item["content"] as? String) {
                    return updateText(text, isFinal: type != "item.updated")
                }
            case "command_execution", "exec_command":
                let command = Self.commandSummary(item["command"])
                let status = type == "item.started" ? "运行命令" : (item["exit_code"] as? Int == 0 ? "命令完成" : "命令结束")
                return recordStep(steps.count < 40 ? "\(status)：\(command)" : status)
            case "file_change", "patch":
                let files = Self.fileChangePaths(item)
                return recordStep(files.isEmpty ? "修改文件" : "修改文件：" + files.joined(separator: "、"))
            case "reasoning":
                return nil
            default:
                if type == "item.completed" {
                    let filePaths = Self.fileChangePaths(item)
                    if !filePaths.isEmpty { return recordStep("修改文件：" + filePaths.joined(separator: "、")) }
                }
                return nil
            }
        case "agent_message":
            if let text = (object["text"] as? String) ?? (object["message"] as? String) {
                return updateText(text, isFinal: true)
            }
        case "message":
            if let text = (object["text"] as? String) ?? (object["content"] as? String) {
                return updateText(text, isFinal: false)
            }
        default:
            break
        }
        return nil
    }

    @discardableResult
    private func consumeClaudeObject(_ object: [String: Any], rawType: String) -> RelayCLIProgressUpdate? {
        let type = rawType.isEmpty ? (object["type"] as? String ?? "") : rawType
        switch type {
        case "system":
            if object["subtype"] as? String == "init" { return recordStep("已连接到 Claude Code") }
        case "assistant":
            guard let message = object["message"] as? [String: Any],
                  let content = message["content"] as? [[String: Any]] else { return nil }
            var texts: [String] = []
            var toolNames: [String] = []
            for part in content {
                switch part["type"] as? String {
                case "text":
                    if let value = part["text"] as? String, !value.isEmpty { texts.append(value) }
                case "tool_use":
                    if let name = part["name"] as? String { toolNames.append(name) }
                default: break
                }
            }
            if let tool = toolNames.last {
                return recordStep("使用工具：\(tool)")
            }
            if !texts.isEmpty {
                return updateText(texts.joined(separator: "\n"), isFinal: false)
            }
        case "user":
            if let message = object["message"] as? [String: Any],
               let content = message["content"] as? [[String: Any]],
               content.contains(where: { ($0["type"] as? String) == "tool_result" }) {
                return recordStep("工具调用完成")
            }
        case "result":
            if object["is_error"] as? Bool == true {
                let message = (object["result"] as? String) ?? (object["error"] as? String) ?? "Claude Code 返回错误"
                errorMessage = message
                return recordStep(message)
            }
            if let text = object["result"] as? String, !text.isEmpty {
                resultText = String(text.prefix(400_000))
                partialText = resultText
                return RelayCLIProgressUpdate(partialText: resultText, step: nil)
            }
        default:
            break
        }
        return nil
    }

    private static func commandSummary(_ value: Any?) -> String {
        let raw: String
        if let string = value as? String {
            raw = string
        } else if let array = value as? [String] {
            raw = array.joined(separator: " ")
        } else {
            raw = ""
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(120))
    }

    private static func fileChangePaths(_ item: [String: Any]) -> [String] {
        var result: [String] = []
        if let changes = item["changes"] as? [[String: Any]] {
            for change in changes {
                if let path = change["path"] as? String, !path.isEmpty { result.append(path) }
            }
        }
        if result.isEmpty, let paths = item["paths"] as? [String] {
            result = paths
        }
        if result.isEmpty, let path = item["path"] as? String, !path.isEmpty {
            result = [path]
        }
        return Array(result.prefix(20))
    }
}

/// Captures regular file metadata under a course root to list files touched during a task.
/// Refreshes reachable state entirely outside the process; it never commits or pushes.
public struct RelayFileSnapshot: Sendable {
    public struct Entry: Equatable, Sendable {
        public var size: UInt64
        public var modified: TimeInterval
    }

    public let root: URL
    public let entries: [String: Entry]

    public static func capture(root: URL, limit: Int = 50_000) -> RelayFileSnapshot {
        let manager = FileManager.default
        let canonical = root.standardizedFileURL.resolvingSymlinksInPath()
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        var entries: [String: Entry] = [:]
        let rootPath = canonical.path.hasSuffix("/") ? canonical.path : canonical.path + "/"
        if let enumerator = manager.enumerator(at: canonical, includingPropertiesForKeys: keys,
                                                options: [.skipsPackageDescendants]) {
            var count = 0
            for case let url as URL in enumerator {
                if url.lastPathComponent == ".git" {
                    enumerator.skipDescendants()
                    continue
                }
                if url.lastPathComponent == ".DS_Store" { continue }
                let path = url.standardizedFileURL.path
                guard path.hasPrefix(rootPath) else { continue }
                let relative = String(path.dropFirst(rootPath.count))
                if relative.isEmpty || relative.split(separator: "/").contains(".git") { continue }
                guard let values = try? url.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                entries[relative] = Entry(size: UInt64(max(0, values.fileSize ?? 0)),
                                          modified: values.contentModificationDate?.timeIntervalSince1970 ?? 0)
                count += 1
                if count >= limit { break }
            }
        }
        return RelayFileSnapshot(root: canonical, entries: entries)
    }

    public func changedPaths(since older: RelayFileSnapshot) -> [String] {
        var changed = Set<String>()
        for (path, entry) in entries {
            guard let old = older.entries[path] else { changed.insert(path); continue }
            if old.size != entry.size || abs(old.modified - entry.modified) > 0.000_5 {
                changed.insert(path)
            }
        }
        for path in older.entries.keys where entries[path] == nil {
            changed.insert(path)
        }
        return changed.sorted()
    }
}

#endif
