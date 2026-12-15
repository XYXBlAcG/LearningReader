import Foundation
import LearningCore

@MainActor
final class MacCourseSyncService: ObservableObject {
    enum Phase: String {
        case idle
        case preparing
        case ready
        case validating
        case committing
        case pulling
        case pushing
        case verifying
        case finished
        case stopped
        case failed

        var title: String {
            switch self {
            case .idle: return "准备中"
            case .preparing: return "读取课程与 Git 状态…"
            case .ready: return "等待确认"
            case .validating: return "校验课程…"
            case .committing: return "提交…"
            case .pulling: return "获取远端…"
            case .pushing: return "推送…"
            case .verifying: return "核对远端…"
            case .finished: return "同步完成"
            case .stopped: return "已停止"
            case .failed: return "同步失败"
            }
        }
    }

    struct Proposal {
        let source: CourseSource
        let info: MacCourseGitInfo
        let changes: [MacCourseChange]
        let preview: String
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var changes: [MacCourseChange] = []
    @Published private(set) var log = ""
    @Published private(set) var error: String?
    @Published private(set) var running = false
    @Published private(set) var proposal: Proposal?
    @Published private(set) var usesScript = false
    @Published private(set) var preview = ""

    private var task: Task<Void, Never>?
    private let processBox = MacProcessBox()
    private var scopedRoot: URL?
    private var scoped = false

    deinit {
        if scoped { scopedRoot?.stopAccessingSecurityScopedResource() }
    }

    var canStart: Bool { proposal != nil && !running }

    func prepare(source: CourseSource) async {
        reset()
        phase = .preparing
        do {
            let root = try resolveRoot(source)
            try CourseLocalAccess.ensureAvailable(root)
            scopedRoot = root
            scoped = root.startAccessingSecurityScopedResource()
            guard let info = try await MacCourseGit.inspect(root: root) else {
                throw MacCourseSyncError.notGitRepository
            }
            changes = try await MacCourseGit.changedFiles(root: root)
            usesScript = info.usesScript
            if let script = info.scriptURL {
                append("已找到 \(script.lastPathComponent)，先执行 --preview。")
                preview = try await MacCourseGit.scriptPreview(
                    root: root,
                    script: script,
                    onLine: { [weak self] line in
                        Task { @MainActor [weak self] in self?.append(line) }
                    },
                    processBox: processBox
                )
            } else {
                append("未找到 结束学习.py，将使用内置 Git 流程。")
            }
            proposal = Proposal(source: source, info: info, changes: changes, preview: preview)
            phase = .ready
        } catch {
            fail(error)
        }
    }

    func start() {
        guard let proposal, !running else { return }
        running = true
        error = nil
        task?.cancel()
        task = Task { [weak self] in
            guard let self else { return }
            do {
                if let script = proposal.info.scriptURL {
                    self.phase = .pulling
                    self.append("开始运行 \(script.lastPathComponent)…")
                    _ = try await MacCourseGit.runScript(root: proposal.info.root, script: script,
                                                         onLine: self.lineSink(),
                                                         processBox: self.processBox)
                } else {
                    self.phase = .validating
                    let latest = try await MacCourseGit.changedFiles(root: proposal.info.root)
                    guard latest == proposal.changes else {
                        throw MacCourseSyncError.command("待提交文件在确认前发生变化，请关闭窗口后重新同步。")
                    }
                    let sha = try await MacCourseGit.commitAndPush(
                        root: proposal.info.root,
                        branch: proposal.info.branch,
                        configuration: proposal.source.configuration,
                        log: self.lineSink(),
                        processBox: self.processBox
                    )
                    self.append("同步完成：\(String(sha.prefix(8)))")
                }
                self.phase = .finished
                self.running = false
                self.task = nil
                self.endAccess()
            } catch is CancellationError {
                self.phase = .stopped
                self.running = false
                self.error = "已停止"
                self.task = nil
                self.endAccess()
            } catch {
                if Task.isCancelled || self.phase == .stopped {
                    self.phase = .stopped
                    self.running = false
                    self.error = "已停止"
                    self.task = nil
                    self.endAccess()
                } else {
                    self.fail(error)
                }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        processBox.terminate()
        running = false
        phase = .stopped
        error = "已停止"
        endAccess()
    }

    func reset() {
        task?.cancel()
        task = nil
        processBox.terminate()
        endAccess()
        phase = .idle
        changes = []
        log = ""
        error = nil
        running = false
        proposal = nil
        usesScript = false
        preview = ""
    }

    private func lineSink() -> @Sendable (String) -> Void {
        { [weak self] line in
            Task { @MainActor [weak self] in self?.append(line) }
        }
    }

    private func append(_ line: String) {
        let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        log += clean + "\n"
        if log.count > 120_000 {
            log = String(log.suffix(100_000))
        }
        if clean.contains("正在校验") { phase = .validating }
        else if clean.contains("正在暂存") || clean.contains("正在提交") { phase = .committing }
        else if clean.contains("正在获取远端") || clean.contains("正在快进") { phase = .pulling }
        else if clean.contains("正在推送") { phase = .pushing }
        else if clean.contains("推送完成") { phase = .verifying }
    }

    private func fail(_ error: Error) {
        self.error = error.localizedDescription
        phase = .failed
        running = false
        endAccess()
    }

    private func endAccess() {
        if scoped { scopedRoot?.stopAccessingSecurityScopedResource() }
        scoped = false
        scopedRoot = nil
    }

    private func resolveRoot(_ source: CourseSource) throws -> URL {
        if let bookmark = source.localBookmark {
            return try CourseBookmark.resolve(bookmark).url
        }
        guard let path = source.localPath else { throw MacCourseSyncError.notGitRepository }
        return URL(fileURLWithPath: path)
    }
}

final class MacProcessBox: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?

    func set(_ process: Process?) {
        lock.lock(); defer { lock.unlock() }
        self.process = process
    }

    func terminate() {
        lock.lock()
        let process = self.process
        self.process = nil
        lock.unlock()
        process?.terminate()
    }
}
