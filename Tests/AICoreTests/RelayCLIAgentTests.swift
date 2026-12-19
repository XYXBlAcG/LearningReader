import XCTest
import Foundation
@testable import AICore

#if os(macOS)

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func withLock<Result>(_ body: (inout Value) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }

    func get() -> Value {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

private actor MockCLIRunner: RelayCLIProcessRunning {
    var requests: [RelayCLIProcessRequest] = []
    private let handler: @Sendable (RelayCLIProcessRequest) async throws -> RelayCLIProcessResult
    private let lines: (@Sendable (RelayCLIProcessRequest) -> (stdout: [String], stderr: [String]))?

    init(_ handler: @escaping @Sendable (RelayCLIProcessRequest) async throws -> RelayCLIProcessResult) {
        self.handler = handler
        self.lines = nil
    }

    init(lines: @escaping @Sendable (RelayCLIProcessRequest) -> (stdout: [String], stderr: [String]),
         handler: @escaping @Sendable (RelayCLIProcessRequest) async throws -> RelayCLIProcessResult) {
        self.handler = handler
        self.lines = lines
    }

    func run(_ request: RelayCLIProcessRequest,
             onStdoutLine: @escaping @Sendable (String) async -> Void,
             onStderrLine: @escaping @Sendable (String) async -> Void) async throws -> RelayCLIProcessResult {
        requests.append(request)
        if let output = lines?(request) {
            for line in output.stdout { await onStdoutLine(line) }
            for line in output.stderr { await onStderrLine(line) }
        }
        return try await handler(request)
    }
}

private func posixMode(_ path: String) -> Int {
    (try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue ?? -1
}

private struct CapturedCLIRequest: Sendable {
    var arguments: [String] = []
    var environment: [String: String] = [:]
    var workingDirectory: String = ""
    var tempPath: String = ""
    var tempMode: Int = 0
    var homeMode: Int = 0
    var configMode: Int = 0
    var settingsMode: Int = 0
    var configText: String = ""
    var settingsText: String = ""
}

final class RelayCLIAgentTests: XCTestCase {
    private let secretKey = "sk-test-secret-relay-123456"

    private func makeTempDirectory(_ prefix: String = "relay-cli-") throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(prefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeExecutable(_ name: String, in directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private func profile(_ api: AIProtocol, baseURL: String, model: String) -> AIProfile {
        AIProfile(name: "测试服务", api: api, baseURL: baseURL, model: model)
    }

    func testDetectAllFindsCodexAndClaudeAndRequiresClaudeIsolationFlags() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        _ = try makeExecutable("codex", in: bin)
        _ = try makeExecutable("claude", in: bin)

        let fake = MockCLIRunner { request in
            if request.arguments == ["--version"] {
                if request.executable.lastPathComponent == "codex" {
                    return .init(exitCode: 0, stdout: "codex-cli 0.168.0\n", stderr: "")
                }
                return .init(exitCode: 0, stdout: "1.2.3 (Claude Code)\n", stderr: "")
            }
            if request.arguments == ["--help"] {
                return .init(exitCode: 0,
                             stdout: "Usage: claude --print --output-format --permission-mode --allowedTools --settings\n",
                             stderr: "")
            }
            return .init(exitCode: 1, stdout: "", stderr: "unexpected")
        }
        let agent = RelayCLIAgent(runner: fake, searchPaths: [bin.path])
        let detections = await agent.detectAll()
        let codex = try XCTUnwrap(detections.first(where: { $0.kind == .codex }))
        let claude = try XCTUnwrap(detections.first(where: { $0.kind == .claude }))
        XCTAssertTrue(codex.installed)
        XCTAssertTrue(codex.headlessReady)
        XCTAssertEqual(codex.version, "codex-cli 0.168.0")
        XCTAssertEqual(codex.executablePath, bin.appendingPathComponent("codex").path)
        XCTAssertTrue(claude.installed)
        XCTAssertTrue(claude.headlessReady)
        XCTAssertEqual(claude.version, "1.2.3 (Claude Code)")
        XCTAssertTrue(codex.isReady(for: profile(.responses, baseURL: "https://example.com/v1", model: "m")))
        XCTAssertFalse(codex.isReady(for: profile(.anthropic, baseURL: "https://example.com/v1", model: "m")))
        XCTAssertTrue(claude.isReady(for: profile(.anthropic, baseURL: "https://example.com/v1", model: "m")))
        XCTAssertFalse(claude.isReady(for: profile(.responses, baseURL: "https://example.com/v1", model: "m")))
        let requests = await fake.requests
        XCTAssertEqual(requests.filter { $0.arguments == ["--version"] }.count, 2)
        XCTAssertEqual(requests.filter { $0.arguments == ["--help"] }.count, 1)
    }

    func testDetectClaudeDisabledWhenHelpLacksRequiredFlagsAndMissingBinaryReported() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        _ = try makeExecutable("claude", in: bin)
        let fake = MockCLIRunner { request in
            if request.arguments == ["--version"] {
                return .init(exitCode: 0, stdout: "1.2.3\n", stderr: "")
            }
            return .init(exitCode: 0, stdout: "Usage: claude\n", stderr: "")
        }
        let agent = RelayCLIAgent(runner: fake, searchPaths: [bin.path])
        let claude = await agent.detect(.claude)
        XCTAssertTrue(claude.installed)
        XCTAssertFalse(claude.headlessReady)
        XCTAssertTrue(claude.detail?.contains("隔离参数") == true)

        let missingFake = MockCLIRunner { _ in .init(exitCode: 1, stdout: "", stderr: "") }
        let missingAgent = RelayCLIAgent(runner: missingFake, searchPaths: [root.appendingPathComponent("empty-bin").path])
        let missing = await missingAgent.detect(.claude)
        XCTAssertFalse(missing.installed)
        XCTAssertFalse(missing.headlessReady)
        let missingRequests = await missingFake.requests
        XCTAssertTrue(missingRequests.isEmpty)
    }

    func testCodexRunUsesConfiguredZhixuProfileIsolationAndRedactsProgress() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        _ = try makeExecutable("codex", in: bin)
        let course = root.appendingPathComponent("course", isDirectory: true)
        try FileManager.default.createDirectory(at: course, withIntermediateDirectories: true)
        try Data("original".utf8).write(to: course.appendingPathComponent("notes.md"))
        let canonicalCourse = course.standardizedFileURL.resolvingSymlinksInPath()
        let key = secretKey
        let captured = LockedBox<CapturedCLIRequest?>(nil)
        let progress = LockedBox<[RelayCLIProgressUpdate]>([])

        let fake = MockCLIRunner(lines: { _ in
            (
                stdout: [
                    "{\"type\":\"thread.started\"}",
                    "{\"type\":\"item.updated\",\"item\":{\"type\":\"agent_message\",\"text\":\"草稿 \(key)\"}}",
                    "{\"type\":\"item.completed\",\"item\":{\"type\":\"command_execution\",\"command\":\"echo \(key)\",\"exit_code\":0}}",
                    "{\"type\":\"turn.completed\"}"
                ],
                stderr: ["stderr \(key)"]
            )
        }, handler: { request in
            var snapshot = CapturedCLIRequest()
            snapshot.arguments = request.arguments
            snapshot.environment = request.environment
            snapshot.workingDirectory = request.workingDirectory.path
            let codexHome = request.environment["CODEX_HOME"] ?? ""
            snapshot.tempPath = URL(fileURLWithPath: codexHome).deletingLastPathComponent().path
            snapshot.configMode = posixMode(codexHome)
            snapshot.homeMode = posixMode(request.environment["HOME"] ?? "")
            snapshot.tempMode = posixMode(snapshot.tempPath)
            captured.withLock { $0 = snapshot }

            if let index = request.arguments.firstIndex(of: "--output-last-message"), index + 1 < request.arguments.count {
                try? Data("最终回答 \(key)".utf8).write(to: URL(fileURLWithPath: request.arguments[index + 1]))
            }
            return .init(exitCode: 0, stdout: "{\"type\":\"turn.completed\"}\n", stderr: "stderr \(key)\n")
        })
        let agent = RelayCLIAgent(runner: fake, searchPaths: [bin.path])
        let result = try await agent.run(
            kind: .codex, courseRoot: course, prompt: "整理 notes", profile: profile(.responses, baseURL: "https://example.com/v1", model: "gpt-test"),
            apiKey: key, onProgress: { update in
                progress.withLock { $0.append(update) }
            }
        )
        XCTAssertEqual(result.kind, .codex)
        XCTAssertEqual(result.text, "最终回答 [已隐藏]")
        XCTAssertFalse(result.text.contains(key))
        XCTAssertFalse(result.rawOutput.contains(key))
        XCTAssertFalse(result.log.contains(key))
        XCTAssertTrue(result.log.contains("[已隐藏]"))
        XCTAssertFalse(result.steps.joined().contains(key))

        let snapshot = try XCTUnwrap(captured.get())
        let args = snapshot.arguments
        XCTAssertEqual(args.first, "exec")
        XCTAssertTrue(args.contains("--ignore-user-config"))
        XCTAssertTrue(args.contains("--ephemeral"))
        XCTAssertTrue(args.contains("--skip-git-repo-check"))
        XCTAssertTrue(args.contains("--json"))
        let cdIndex = try XCTUnwrap(args.firstIndex(of: "--cd"))
        XCTAssertEqual(args[cdIndex + 1], canonicalCourse.path)
        let sandboxIndex = try XCTUnwrap(args.firstIndex(of: "--sandbox"))
        XCTAssertEqual(args[sandboxIndex + 1], "workspace-write")
        XCTAssertEqual(args.last, "整理 notes")
        XCTAssertFalse(args.contains { $0.contains(key) })
        XCTAssertFalse(args.contains { $0.contains("danger-full-access") || $0.contains("bypass") })
        XCTAssertEqual(snapshot.workingDirectory, canonicalCourse.path)
        XCTAssertEqual(snapshot.environment["ZHIXU_RELAY_API_KEY"], key)
        XCTAssertTrue(snapshot.environment["HOME"]?.contains("/home") == true)
        XCTAssertTrue(snapshot.environment["CODEX_HOME"]?.hasSuffix("/codex") == true)
        XCTAssertEqual(snapshot.homeMode, 0o700)
        XCTAssertEqual(snapshot.configMode, 0o700)
        XCTAssertEqual(snapshot.tempMode, 0o700)
        let overrideValues = stride(from: 0, to: args.count, by: 1).compactMap { index -> String? in
            args.indices.contains(index + 1) && args[index] == "-c" ? args[index + 1] : nil
        }
        XCTAssertTrue(overrideValues.contains("model=\"gpt-test\""))
        XCTAssertTrue(overrideValues.contains("model_provider=\"zhixu\""))
        XCTAssertTrue(overrideValues.contains("approval_policy=\"never\""))
        XCTAssertTrue(overrideValues.contains("model_providers.zhixu.name=\"Zhixu\""))
        XCTAssertTrue(overrideValues.contains("model_providers.zhixu.base_url=\"https://example.com/v1\""))
        XCTAssertTrue(overrideValues.contains("model_providers.zhixu.env_key=\"ZHIXU_RELAY_API_KEY\""))
        XCTAssertTrue(overrideValues.contains("model_providers.zhixu.wire_api=\"responses\""))
        XCTAssertFalse(overrideValues.contains { $0.contains(key) })
        XCTAssertFalse(FileManager.default.fileExists(atPath: snapshot.tempPath))

        let updates = progress.get()
        XCTAssertFalse(updates.isEmpty)
        for update in updates {
            XCTAssertFalse((update.partialText ?? "").contains(key))
            XCTAssertFalse((update.step ?? "").contains(key))
        }
        let requests = await fake.requests
        XCTAssertEqual(requests.count, 1)
    }

    func testClaudeRunUsesAnthropicProfileIsolatedSettingsAndStrictToolAllowlist() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        _ = try makeExecutable("claude", in: bin)
        let course = root.appendingPathComponent("course", isDirectory: true)
        try FileManager.default.createDirectory(at: course, withIntermediateDirectories: true)
        let canonicalCourse = course.standardizedFileURL.resolvingSymlinksInPath()
        let key = secretKey
        let captured = LockedBox<CapturedCLIRequest?>(nil)

        let fake = MockCLIRunner(lines: { _ in
            (
                stdout: [
                    "{\"type\":\"system\",\"subtype\":\"init\"}",
                    "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Edit\"}]}}",
                    "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"处理中 \(key)\"}]}}",
                    "{\"type\":\"result\",\"result\":\"最终结果 \(key)\",\"is_error\":false}"
                ],
                stderr: []
            )
        }, handler: { request in
            var snapshot = CapturedCLIRequest()
            snapshot.arguments = request.arguments
            snapshot.environment = request.environment
            snapshot.workingDirectory = request.workingDirectory.path
            let configHome = request.environment["CLAUDE_CONFIG_DIR"] ?? ""
            snapshot.tempPath = URL(fileURLWithPath: configHome).deletingLastPathComponent().path
            snapshot.tempMode = posixMode(snapshot.tempPath)
            snapshot.configMode = posixMode(configHome)
            snapshot.homeMode = posixMode(request.environment["HOME"] ?? "")
            if let index = request.arguments.firstIndex(of: "--settings"), index + 1 < request.arguments.count {
                let settingsURL = URL(fileURLWithPath: request.arguments[index + 1])
                snapshot.settingsMode = posixMode(settingsURL.path)
                snapshot.settingsText = (try? String(contentsOf: settingsURL, encoding: .utf8)) ?? ""
            }
            captured.withLock { $0 = snapshot }
            return .init(exitCode: 0, stdout: "{\"type\":\"result\",\"result\":\"最终结果\"}\n", stderr: "")
        })
        let agent = RelayCLIAgent(runner: fake, searchPaths: [bin.path])
        let result = try await agent.run(
            kind: .claude, courseRoot: course, prompt: "整理 notes",
            profile: profile(.anthropic, baseURL: "https://api.anthropic.com/v1", model: "claude-test"),
            apiKey: key
        )
        XCTAssertEqual(result.text, "最终结果 [已隐藏]")
        XCTAssertFalse(result.text.contains(key))
        XCTAssertTrue(result.steps.contains("使用工具：Edit"))

        let snapshot = try XCTUnwrap(captured.get())
        let args = snapshot.arguments
        XCTAssertTrue(args.contains("--print"))
        XCTAssertTrue(args.contains("--output-format"))
        XCTAssertTrue(args.contains("stream-json"))
        XCTAssertTrue(args.contains("--verbose"))
        XCTAssertTrue(args.contains("--permission-mode"))
        XCTAssertTrue(args.contains("acceptEdits"))
        let allowedIndex = try XCTUnwrap(args.firstIndex(of: "--allowedTools"))
        XCTAssertEqual(args[allowedIndex + 1], "Read,Edit,Write,Glob,Grep")
        XCTAssertTrue(args.contains("--settings"))
        XCTAssertEqual(args[1], "整理 notes")
        XCTAssertFalse(args.contains { $0.contains(key) })
        XCTAssertFalse(args.contains { $0.contains("dangerously") || $0.contains("bypassPermissions") })
        XCTAssertEqual(snapshot.workingDirectory, canonicalCourse.path)
        XCTAssertEqual(snapshot.environment["ANTHROPIC_BASE_URL"], "https://api.anthropic.com")
        XCTAssertEqual(snapshot.environment["ANTHROPIC_MODEL"], "claude-test")
        XCTAssertEqual(snapshot.environment["ANTHROPIC_DEFAULT_SONNET_MODEL"], "claude-test")
        XCTAssertEqual(snapshot.environment["CLAUDE_CODE_SUBAGENT_MODEL"], "claude-test")
        XCTAssertEqual(snapshot.environment["ANTHROPIC_API_KEY"], key)
        XCTAssertEqual(snapshot.environment["ANTHROPIC_AUTH_TOKEN"], key)
        XCTAssertEqual(snapshot.homeMode, 0o700)
        XCTAssertEqual(snapshot.configMode, 0o700)
        XCTAssertEqual(snapshot.settingsMode, 0o600)
        XCTAssertEqual(snapshot.tempMode, 0o700)
        XCTAssertFalse(snapshot.settingsText.contains(key))
        let settings = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(snapshot.settingsText.utf8)) as? [String: Any])
        let permissions = try XCTUnwrap(settings["permissions"] as? [String: Any])
        XCTAssertEqual(permissions["defaultMode"] as? String, "acceptEdits")
        XCTAssertEqual(permissions["allow"] as? [String], ["Read", "Edit", "Write", "Glob", "Grep"])
        XCTAssertEqual(permissions["deny"] as? [String], ["Bash", "WebFetch", "WebSearch"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: snapshot.tempPath))
    }

    func testRunRejectsIncompatibleProtocolAndMissingKeyBeforeLaunchingCLI() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        _ = try makeExecutable("codex", in: bin)
        let course = root.appendingPathComponent("course", isDirectory: true)
        try FileManager.default.createDirectory(at: course, withIntermediateDirectories: true)
        let fake = MockCLIRunner { _ in .init(exitCode: 0, stdout: "", stderr: "") }
        let agent = RelayCLIAgent(runner: fake, searchPaths: [bin.path])

        do {
            _ = try await agent.run(
                kind: .codex, courseRoot: course, prompt: "整理",
                profile: profile(.chatCompletions, baseURL: "https://example.com/v1", model: "m"),
                apiKey: secretKey
            )
            XCTFail("Expected incompatible protocol")
        } catch {
            XCTAssertEqual(error as? RelayCLIError,
                           .incompatibleProtocol(.codex, AIProtocol.chatCompletions.title))
        }
        do {
            _ = try await agent.run(
                kind: .codex, courseRoot: course, prompt: "整理",
                profile: profile(.responses, baseURL: "https://example.com/v1", model: "m"),
                apiKey: ""
            )
            XCTFail("Expected missing key")
        } catch {
            XCTAssertEqual(error as? RelayCLIError, .missingKey)
        }
        let claudeFake = MockCLIRunner { _ in .init(exitCode: 0, stdout: "", stderr: "") }
        let missingAgent = RelayCLIAgent(runner: claudeFake, searchPaths: [root.appendingPathComponent("empty").path])
        do {
            _ = try await missingAgent.run(
                kind: .claude, courseRoot: course, prompt: "整理",
                profile: profile(.anthropic, baseURL: "https://api.anthropic.com/v1", model: "m"),
                apiKey: secretKey
            )
            XCTFail("Expected missing CLI")
        } catch {
            XCTAssertEqual(error as? RelayCLIError, .notInstalled(.claude))
        }
        let requests = await fake.requests
        XCTAssertTrue(requests.isEmpty)
        let claudeRequests = await claudeFake.requests
        XCTAssertTrue(claudeRequests.isEmpty)
    }

    func testOutputParserTracksCodexAndClaudeProgressAndErrors() async {
        let parser = RelayCLIOutputParser()
        let partial = await parser.consumeStdout(
            "{\"type\":\"item.updated\",\"item\":{\"type\":\"agent_message\",\"text\":\"草稿\"}}", kind: .codex)
        XCTAssertEqual(partial?.partialText, "草稿")
        let final = await parser.consumeStdout(
            "{\"type\":\"item.completed\",\"item\":{\"type\":\"agent_message\",\"text\":\"完成\"}}", kind: .codex)
        XCTAssertEqual(final?.partialText, "完成")
        let snapshot = await parser.snapshot()
        XCTAssertEqual(snapshot.finalMessage, "完成")
        XCTAssertEqual(snapshot.partialText, "完成")

        let claudeParser = RelayCLIOutputParser()
        let tool = await claudeParser.consumeStdout(
            "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Read\"}]}}", kind: .claude)
        XCTAssertEqual(tool?.step, "使用工具：Read")
        let result = await claudeParser.consumeStdout(
            "{\"type\":\"result\",\"result\":\"答案\",\"is_error\":false}", kind: .claude)
        XCTAssertEqual(result?.partialText, "答案")
        let claudeSnapshot = await claudeParser.snapshot()
        XCTAssertEqual(claudeSnapshot.resultText, "答案")
        XCTAssertNil(claudeSnapshot.errorMessage)

        let errorParser = RelayCLIOutputParser()
        _ = await errorParser.consumeStdout("{\"type\":\"result\",\"is_error\":true,\"result\":\"失败了\"}", kind: .claude)
        let errorSnapshot = await errorParser.snapshot()
        XCTAssertEqual(errorSnapshot.errorMessage, "失败了")
    }

    func testFileSnapshotListsOnlyChangedFilesOutsideGit() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let course = root.appendingPathComponent("course", isDirectory: true)
        let notes = course.appendingPathComponent("notes", isDirectory: true)
        let git = course.appendingPathComponent(".git", isDirectory: true)
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: git, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: notes.appendingPathComponent("a.md"))
        try Data("b".utf8).write(to: notes.appendingPathComponent("b.md"))
        try Data("hidden".utf8).write(to: course.appendingPathComponent(".DS_Store"))
        try Data("gitdata".utf8).write(to: git.appendingPathComponent("config"))
        let before = RelayFileSnapshot.capture(root: course)

        try Data("a changed longer".utf8).write(to: notes.appendingPathComponent("a.md"))
        try FileManager.default.removeItem(at: notes.appendingPathComponent("b.md"))
        try Data("c".utf8).write(to: notes.appendingPathComponent("c.md"))
        try Data("git change".utf8).write(to: git.appendingPathComponent("HEAD"))
        let after = RelayFileSnapshot.capture(root: course)

        XCTAssertEqual(after.changedPaths(since: before), ["notes/a.md", "notes/b.md", "notes/c.md"])
        XCTAssertNil(after.entries[".git/config"])
        XCTAssertNil(after.entries[".DS_Store"])
    }

    func testProcessRunnerStreamsOutputAndCancellationKillsProcessGroup() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let request = RelayCLIProcessRequest(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "printf 'started\\n'; sleep 8 & wait"],
            environment: ["PATH": "/usr/bin:/bin"],
            workingDirectory: root
        )
        let started = Date()
        let task = Task {
            try await RelayCLIProcessRunner().run(request, onStdoutLine: { _ in }, onStderrLine: { _ in })
        }
        try await Task.sleep(for: .milliseconds(400))
        task.cancel()
        let result = try await task.value
        XCTAssertTrue(result.cancelled)
        XCTAssertTrue(result.stdout.contains("started"))
        XCTAssertLessThan(Date().timeIntervalSince(started), 4.0)
    }
}

#endif
