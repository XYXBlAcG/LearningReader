import Foundation
import AppKit
import Combine
import LearningCore
import AICore

private enum RelayTaskTarget: Sendable {
    case relay(AssistantRelayStore)
    case local
}

private struct RelayTaskFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private final class RelayFileCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var marked = false

    func mark() {
        lock.lock(); marked = true; lock.unlock()
    }

    var isMarked: Bool {
        lock.lock(); defer { lock.unlock() }
        return marked
    }
}

private actor RelayCLIProgressGate {
    private var partial = ""
    private var steps: [String] = []
    private var lastEmit = Date.distantPast

    func accept(_ update: RelayCLIProgressUpdate) -> (partialText: String?, step: String?)? {
        if let text = update.partialText { partial = text }
        var step: String?
        if let value = update.step, !value.isEmpty {
            if steps.last != value {
                steps.append(String(value.prefix(240)))
                if steps.count > 60 { steps.removeFirst(steps.count - 60) }
            }
            step = value
            lastEmit = .distantPast
        }
        let now = Date()
        guard step != nil || now.timeIntervalSince(lastEmit) >= 0.35 else { return nil }
        lastEmit = now
        return (partial, step)
    }

    func current() -> (partial: String, steps: [String]) {
        (partial, steps)
    }
}

/// Receives tasks from the shared relay folder and runs local Mac course tasks.
/// Mac uses its own AI profile and Keychain key for Ask AI; external CLIs receive
/// the same profile through an isolated temporary environment, never from the relay.
@MainActor
final class MacRelayService: ObservableObject {
    @Published private(set) var folderName = ""
    @Published private(set) var folderLocationText: String?
    @Published private(set) var folderIssue: String?
    @Published private(set) var pendingCount = 0
    @Published private(set) var isRunning = false
    @Published private(set) var lastCompleted: Date?
    @Published private(set) var lastError: String?
    @Published private(set) var records: [MacTaskRecord] = []
    @Published private(set) var availableCourses: [AssistantRelayCourse] = []
    @Published private(set) var cliDetections: [RelayCLIDetection] = []
    @Published private(set) var lastHeartbeat: Date?
    @Published private(set) var iphonePresence: AssistantRelayPresence?
    @Published var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Keys.enabled)
            lastError = nil
            if isEnabled {
                start()
            } else {
                stop()
            }
        }
    }

    private enum Keys {
        static let bookmark = "macRelayFolderBookmark"
        static let name = "macRelayFolderName"
        static let enabled = "macRelayEnabled"
        static let deviceID = "macRelayDeviceID"
    }

    private let ai: MacAIService
    private let defaults = UserDefaults.standard
    private let history: MacTaskHistoryStore
    private let cliAgent = RelayCLIAgent()
    private var pollTask: Task<Void, Never>?
    private var processingTask: Task<Void, Never>?
    private var localTasks: [UUID: Task<Void, Never>] = [:]
    private var localSources: [String: CourseSource] = [:]
    private var lastPresenceWrite = Date.distantPast
    private var resolvedFolderURL: URL?
    private var runToken = 0
    private var detecting = false

    init(ai: MacAIService, history: MacTaskHistoryStore = MacTaskHistoryStore()) {
        self.ai = ai
        self.history = history
        folderName = defaults.string(forKey: Keys.name) ?? ""
        isEnabled = defaults.object(forKey: Keys.enabled) as? Bool ?? true
        records = history.load().map { record in
            var value = record
            if value.status.isActive {
                value.status = .failed
                value.phaseText = "上次运行被中断"
                value.error = "上次运行被中断"
                value.updatedAt = Date()
                value.completedAt = Date()
            }
            return value
        }
        refreshFolderState()
        if isEnabled { start() }
    }

    var hasFolder: Bool { defaults.data(forKey: Keys.bookmark) != nil }

    var folderTitle: String { folderName.isEmpty ? "未选择文件夹" : folderName }

    var textProfile: AIProfile? { ai.settings.profile(forImage: false) }

    var macDeviceID: String {
        if let value = defaults.string(forKey: Keys.deviceID), !value.isEmpty { return value }
        let value = "mac-" + UUID().uuidString.lowercased()
        defaults.set(value, forKey: Keys.deviceID)
        return value
    }

    var statusText: String? {
        guard hasFolder else { return nil }
        if resolvedFolderURL == nil { return "接力：文件夹不可用" }
        if lastError != nil, !isRunning { return "接力：上次失败" }
        if isRunning { return "接力：正在处理" }
        if pendingCount > 0 { return "接力：\(pendingCount) 个待处理" }
        if let lastCompleted {
            let time = lastCompleted.formatted(date: .omitted, time: .shortened)
            return "接力：最近完成 \(time)"
        }
        return "接力：等待 iPhone 任务"
    }

    var onlineStatusText: String {
        guard hasFolder, isEnabled else { return "未启用" }
        if resolvedFolderURL == nil { return "文件夹不可用" }
        if let lastHeartbeat, Date().timeIntervalSince(lastHeartbeat) < 15 {
            return "在线"
        }
        return "正在连接"
    }

    var iphoneStatusText: String {
        guard let iphonePresence else { return "尚未看到 iPhone 心跳" }
        if iphonePresence.isOnline() {
            return "iPhone 在线（" + iphonePresence.updatedAt.formatted(date: .omitted, time: .shortened) + "）"
        }
        let time = iphonePresence.updatedAt.formatted(date: .abbreviated, time: .shortened)
        return "iPhone 最近在线 \(time)"
    }

    var sortedRecords: [MacTaskRecord] {
        records.sorted {
            if $0.status.isActive != $1.status.isActive { return $0.status.isActive }
            return $0.updatedAt > $1.updatedAt
        }
    }

    var activeCount: Int {
        records.count(where: { $0.status.isActive })
    }

    func start() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.poll()
                await self.publishPresenceIfNeeded()
                do {
                    try await Task.sleep(for: .seconds(2))
                } catch {
                    break
                }
            }
        }
        if cliDetections.isEmpty {
            Task { [weak self] in await self?.refreshCLIDetections() }
        }
    }

    func stop() {
        runToken += 1
        pollTask?.cancel()
        pollTask = nil
        processingTask?.cancel()
        processingTask = nil
        isRunning = false
        var changed = false
        for index in records.indices where records[index].source == .relay && records[index].status.isActive {
            records[index].status = .queued
            records[index].phaseText = "等待 Mac 继续处理"
            records[index].updatedAt = Date()
            changed = true
        }
        if changed { persistNow() }
    }

    @discardableResult
    func chooseFolder() -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "选择接力文件夹"
        panel.message = "选择与 iPhone 相同的 iCloud 云盘 文件夹。"
        if let cloud = FileManager.default.url(forUbiquityContainerIdentifier: nil) {
            panel.directoryURL = cloud
        }
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            try setFolder(url)
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func setFolder(_ url: URL) throws {
        let bookmark = try CourseBookmark.make(for: url)
        if processingTask != nil { stop() }
        defaults.set(bookmark, forKey: Keys.bookmark)
        defaults.set(url.lastPathComponent, forKey: Keys.name)
        folderName = url.lastPathComponent
        pendingCount = 0
        lastError = nil
        iphonePresence = nil
        lastPresenceWrite = .distantPast
        refreshFolderState()
        start()
        Task { [weak self] in
            await self?.publishPresenceIfNeeded(force: true)
            await self?.poll()
        }
    }

    func clearFolder() {
        stop()
        defaults.removeObject(forKey: Keys.bookmark)
        defaults.removeObject(forKey: Keys.name)
        folderName = ""
        pendingCount = 0
        lastCompleted = nil
        lastError = nil
        lastHeartbeat = nil
        iphonePresence = nil
        lastPresenceWrite = .distantPast
        setFolderState(url: nil, location: nil, issue: nil)
    }

    func updateCourses(_ sources: [CourseSource]) {
        var next: [String: CourseSource] = [:]
        for source in sources where source.localPath != nil || source.localBookmark != nil {
            next[source.id] = source
        }
        localSources = next
        availableCourses = next.values
            .map { AssistantRelayCourse(id: $0.id, title: $0.title) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func refreshCLIDetections() async {
        guard !detecting else { return }
        detecting = true
        defer { detecting = false }
        let detections = await cliAgent.detectAll()
        cliDetections = detections
    }

    /// Human-readable availability for the Mac task center and relay settings.
    func cliDetail(for detection: RelayCLIDetection) -> String {
        guard let profile = textProfile else {
            return detection.installed && detection.headlessReady
                ? "请先在知序 AI 设置中配置默认文字服务。"
                : (detection.detail ?? "不可用。")
        }
        if detection.installed && detection.headlessReady && profile.api != detection.kind.requiredAPI {
            return "当前文字服务使用「\(profile.api.title)」；\(detection.kind.displayName) 需要 \(detection.kind.requiredAPI.title)。"
        }
        if let detail = detection.detail, !detail.isEmpty { return detail }
        return detection.isReady(for: profile) ? "可用。" : "不可用。"
    }

    @discardableResult
    func startLocalCourseTask(courseID: String, cli: String?, prompt: String) -> UUID? {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lastError = "请输入课程任务内容。"
            return nil
        }
        guard trimmed.utf8.count <= 60_000 else {
            lastError = "任务内容过长（最多 60 KB），请拆分后再提交。"
            return nil
        }
        guard let source = localSources[courseID] else {
            lastError = "所选课程不在 Mac 本地课程库中。"
            return nil
        }
        let id = UUID()
        let title = "课程任务：" + source.title
        let record = MacTaskRecord(id: id, source: .local, mode: "course-task", title: title,
                                   prompt: trimmed, courseID: courseID, courseTitle: source.title,
                                   cli: cli, createdAt: Date())
        upsertRecord(record, persist: true)
        let task = AssistantRelayTask(id: id, createdAt: record.createdAt, deviceID: macDeviceID,
                                      prompt: trimmed, title: title, mode: "course-task",
                                      courseID: courseID, courseTitle: source.title, cli: cli)
        let work = Task { [weak self] in
            guard let self else { return }
            let result: AssistantRelayResult
            do {
                try Task.checkCancellation()
                result = try await self.executeTask(task, target: .local)
            } catch {
                if Task.isCancelled || error is CancellationError {
                    let partial = self.records.first(where: { $0.id == id })?.partialMarkdown
                    result = AssistantRelayResult(
                        taskID: id, status: .cancelled,
                        markdown: partial?.isEmpty == false ? partial : nil,
                        error: "已取消", completedAt: Date(), deviceID: task.deviceID,
                        prompt: task.prompt, title: task.title, mode: task.mode
                    )
                } else {
                    result = AssistantRelayResult(
                        taskID: id, status: .failed, error: error.localizedDescription,
                        completedAt: Date(), deviceID: task.deviceID,
                        prompt: task.prompt, title: task.title, mode: task.mode
                    )
                }
            }
            await self.finishLocalTask(task: task, result: result)
        }
        localTasks[id] = work
        return id
    }

    func cancelTask(_ record: MacTaskRecord) {
        guard record.status.isActive else { return }
        if record.source == .local {
            localTasks[record.id]?.cancel()
            mutateRecord(record.id, persist: true) { value in
                value.phaseText = "正在取消…"
                value.updatedAt = Date()
            }
            return
        }
        guard let root = resolveRootURL() else { return }
        let deviceID = macDeviceID
        mutateRecord(record.id, persist: true) { value in
            if value.status == .queued { value.phaseText = "正在取消…" }
            value.updatedAt = Date()
        }
        Task { [weak self] in
            _ = try? await BackgroundWork.run {
                let scoped = root.startAccessingSecurityScopedResource()
                defer { if scoped { root.stopAccessingSecurityScopedResource() } }
                let store = AssistantRelayStore(root: root)
                try store.prepare()
                try store.requestCancel(taskID: record.id, deviceID: deviceID)
            }
            await self?.poll()
        }
    }

    // MARK: Relay polling and presence

    private func resolveRootURL() -> URL? {
        refreshFolderState()
        return resolvedFolderURL
    }

    private func refreshFolderState() {
        guard let bookmark = defaults.data(forKey: Keys.bookmark) else {
            setFolderState(url: nil, location: nil, issue: nil)
            return
        }
        guard let resolved = try? CourseBookmark.resolve(bookmark) else {
            setFolderState(url: nil, location: nil, issue: "无法打开已保存的接力文件夹，请重新选择。")
            return
        }
        if resolved.isStale, let fresh = try? CourseBookmark.make(for: resolved.url) {
            defaults.set(fresh, forKey: Keys.bookmark)
        }
        let location = AssistantRelayFolder.locate(resolved.url)
        if location.isICloudDrive {
            setFolderState(url: resolved.url, location: location.displayName, issue: nil)
        } else {
            setFolderState(url: resolved.url, location: location.displayName,
                           issue: "这个文件夹不在 iCloud 云盘 中，请确认 iPhone 也能访问同一个共享文件夹。")
        }
    }

    private func setFolderState(url: URL?, location: String?, issue: String?) {
        resolvedFolderURL = url
        if folderLocationText != location { folderLocationText = location }
        if folderIssue != issue { folderIssue = issue }
    }

    private func makePresence(at date: Date) -> AssistantRelayPresence {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        let profile = textProfile
        let clis = cliDetections.map { detection -> AssistantRelayCLI in
            AssistantRelayCLI(id: detection.kind.rawValue, name: detection.kind.displayName,
                              version: detection.version,
                              available: detection.isReady(for: profile),
                              detail: cliDetail(for: detection))
        }
        return AssistantRelayPresence(
            deviceID: macDeviceID, kind: AssistantRelayPresence.macKind, updatedAt: date,
            version: "\(short) (\(build))",
            supportedModes: ["answer", "course-task", "cet-import"],
            courses: availableCourses,
            clis: clis
        )
    }

    private func publishPresenceIfNeeded(force: Bool = false) async {
        guard isEnabled, hasFolder, let root = resolveRootURL() else { return }
        let now = Date()
        guard force || now.timeIntervalSince(lastPresenceWrite) >= 4.5 else { return }
        lastPresenceWrite = now
        let presence = makePresence(at: now)
        do {
            let presences = try await BackgroundWork.run { () -> [AssistantRelayPresence] in
                let scoped = root.startAccessingSecurityScopedResource()
                defer { if scoped { root.stopAccessingSecurityScopedResource() } }
                let store = AssistantRelayStore(root: root)
                try store.prepare()
                try store.writePresence(presence)
                return try store.loadPresences()
            }
            lastHeartbeat = now
            if let iphone = presences
                .filter({ $0.kind == AssistantRelayPresence.iphoneKind })
                .sorted(by: { $0.updatedAt < $1.updatedAt })
                .last {
                iphonePresence = iphone
            }
        } catch {
            lastError = "接力文件夹不可用：" + error.localizedDescription
        }
    }

    private func poll() async {
        guard isEnabled, let root = resolveRootURL() else { return }
        let token = runToken
        do {
            let snapshot = try await BackgroundWork.run { () -> (pending: [AssistantRelayTask], skipped: [(AssistantRelayTask, AssistantRelayResult)], presences: [AssistantRelayPresence], results: [AssistantRelayResult]) in
                let scoped = root.startAccessingSecurityScopedResource()
                defer { if scoped { root.stopAccessingSecurityScopedResource() } }
                let store = AssistantRelayStore(root: root)
                let tasks = try store.loadTasks()
                let results = try store.loadResults()
                let resultMap = Dictionary(uniqueKeysWithValues: results.map { ($0.taskID, $0) })
                var pending: [AssistantRelayTask] = []
                var skipped: [(AssistantRelayTask, AssistantRelayResult)] = []
                for task in tasks {
                    if let result = resultMap[task.id] {
                        try? store.removeTask(id: task.id)
                        try? store.removeCancel(id: task.id)
                        try? store.removeProgress(id: task.id)
                        skipped.append((task, result))
                    } else {
                        pending.append(task)
                    }
                }
                return (pending, skipped, try store.loadPresences(), results)
            }
            guard token == runToken, isEnabled else { return }
            if let iphone = snapshot.presences
                .filter({ $0.kind == AssistantRelayPresence.iphoneKind })
                .sorted(by: { $0.updatedAt < $1.updatedAt })
                .last {
                iphonePresence = iphone
            }
            for (task, result) in snapshot.skipped {
                if let existing = records.first(where: { $0.id == task.id }), !existing.status.isActive {
                    continue
                }
                applyResultToRecord(task: task, result: result, source: .relay)
            }
            // Reconcile Mac task records with the shared folder so crash-recovered
            // results update records and tasks cancelled/removed on iPhone do not
            // stay "queued/running" in the Mac task center forever.
            let resultByID = Dictionary(uniqueKeysWithValues: snapshot.results.map { ($0.taskID, $0) })
            let pendingIDs = Set(snapshot.pending.map(\.id))
            let taskIDs = pendingIDs.union(snapshot.skipped.map { $0.0.id })
            let relayRecordIDs = records.filter { $0.source == .relay }.map(\.id)
            for id in relayRecordIDs {
                guard let record = records.first(where: { $0.id == id }) else { continue }
                if !taskIDs.contains(id), let result = resultByID[id] {
                    let task = AssistantRelayTask(
                        id: record.id, createdAt: record.createdAt,
                        deviceID: record.deviceID ?? macDeviceID, prompt: record.prompt,
                        title: record.title, mode: record.mode,
                        conversationID: record.conversationID, hintTier: record.hintTier,
                        courseID: record.courseID, courseTitle: record.courseTitle, cli: record.cli
                    )
                    applyResultToRecord(task: task, result: result, source: .relay)
                } else if record.status.isActive, !taskIDs.contains(id) {
                    mutateRecord(id, persist: true) { value in
                        value.status = .cancelled
                        value.phaseText = "已取消"
                        value.error = "任务已在 iPhone 上取消"
                        value.completedAt = Date()
                        value.updatedAt = Date()
                    }
                }
            }
            pendingCount = snapshot.pending.count
            for task in snapshot.pending {
                if let existing = records.first(where: { $0.id == task.id }) {
                    if existing.status == .queued || existing.status == .running { continue }
                }
                upsertRecord(MacTaskRecord(task: task, source: .relay), persist: true)
            }
            guard processingTask == nil, !snapshot.pending.isEmpty else { return }
            let store = AssistantRelayStore(root: root)
            isRunning = true
            processingTask = Task { [weak self] in
                await self?.processQueue(tasks: snapshot.pending, store: store, root: root, token: token)
                if let self, self.runToken == token {
                    self.processingTask = nil
                    self.isRunning = false
                    self.pendingCount = 0
                }
            }
        } catch {
            pendingCount = 0
            lastError = "接力文件夹不可用：" + error.localizedDescription
        }
    }

    // MARK: Task execution

    private func validateTask(_ task: AssistantRelayTask, target: RelayTaskTarget) throws {
        switch task.mode {
        case "answer":
            let prompt = task.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !prompt.isEmpty else { throw RelayTaskFailure("任务缺少问题。") }
            guard task.prompt.utf8.count <= 200_000 else { throw RelayTaskFailure("问题超过 200 KB。") }
            guard (task.document ?? "").utf8.count <= 1_000_000 else { throw RelayTaskFailure("文档超过 1 MB。") }
            let history = task.history ?? []
            guard history.count <= 60 else { throw RelayTaskFailure("对话历史过长，请开始新对话后再交给 Mac。") }
            var total = 0
            for item in history {
                guard item.text.utf8.count <= 60_000 else { throw RelayTaskFailure("单条对话历史超过 60 KB。") }
                total += item.text.utf8.count
                guard total <= 300_000 else { throw RelayTaskFailure("对话历史超过 300 KB。") }
            }
            if let tier = task.hintTier, !tier.isEmpty, AIHintTier(rawValue: tier) == nil {
                throw RelayTaskFailure("任务包含无法识别的提示层级。")
            }
        case "course-task":
            let prompt = task.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !prompt.isEmpty else { throw RelayTaskFailure("课程任务内容不能为空。") }
            guard task.prompt.utf8.count <= 60_000 else { throw RelayTaskFailure("课程任务内容超过 60 KB，请拆分后再提交。") }
            guard let courseID = task.courseID, !courseID.isEmpty else {
                throw RelayTaskFailure("课程任务缺少目标课程。")
            }
            if case .local = target {
                guard localSources[courseID] != nil else {
                    throw RelayTaskFailure("所选课程不在 Mac 本地课程库中。")
                }
            }
        case "cet-import":
            guard case .relay = target else { throw RelayTaskFailure("本机任务不支持准备真题。") }
            guard let path = task.payload?["paperPath"],
                  !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw RelayTaskFailure("真题任务缺少试卷路径。")
            }
        default:
            throw RelayTaskFailure("Mac 接力不支持 \(task.mode) 模式。")
        }
    }

    private func executeTask(_ task: AssistantRelayTask, target: RelayTaskTarget) async throws -> AssistantRelayResult {
        try Task.checkCancellation()
        try validateTask(task, target: target)
        switch task.mode {
        case "answer":
            return try await executeAnswer(task, target: target)
        case "course-task":
            return try await executeCourseTask(task, target: target)
        case "cet-import":
            guard case .relay(let store) = target else { throw RelayTaskFailure("本机任务不支持准备真题。") }
            mutateRecord(task.id, persist: true) { value in
                value.status = .running
                value.phaseText = "正在下载真题文件…"
                value.updatedAt = Date()
                value.error = nil
            }
            await emitProgress(taskID: task.id, target: target, phase: .accepted,
                                step: "Mac 已接收，正在下载真题文件…")
            await emitProgress(taskID: task.id, target: target, phase: .running,
                                step: "正在下载真题文件…")
            return try await MacRelayCETDownloader.prepare(task: task, store: store)
        default:
            throw RelayTaskFailure("Mac 接力不支持 \(task.mode) 模式。")
        }
    }

    private func executeAnswer(_ task: AssistantRelayTask, target: RelayTaskTarget) async throws -> AssistantRelayResult {
        mutateRecord(task.id, persist: true) { value in
            value.status = .running
            value.phaseText = "正在连接知序 AI…"
            value.updatedAt = Date()
            value.error = nil
        }
        await emitProgress(taskID: task.id, target: target, phase: .accepted,
                            step: "Mac 已接收，正在连接知序 AI…")
        let hintLevel = task.hintTier.flatMap(AIHintTier.init(rawValue:))
        let answer = try await ai.answer(
            prompt: task.prompt,
            document: task.document ?? "",
            title: task.title ?? "",
            history: task.history ?? [],
            hintLevel: hintLevel,
            onPartial: { [weak self] text in
                await self?.handleAnswerPartial(taskID: task.id, target: target, text: text)
            }
        )
        return AssistantRelayResult(
            taskID: task.id, status: .done, markdown: answer, completedAt: Date(),
            deviceID: task.deviceID, prompt: task.prompt, title: task.title,
            conversationID: task.conversationID, hintTier: task.hintTier, mode: task.mode
        )
    }

    private func handleAnswerPartial(taskID: UUID, target: RelayTaskTarget, text: String) async {
        await emitProgress(taskID: taskID, target: target, phase: .thinking, partial: text,
                            step: "正在生成回答…")
    }

    private func resolveCLI(requested: String?) async throws -> RelayCLIKind {
        if let raw = requested?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty, raw != "auto" {
            guard let kind = RelayCLIKind(rawValue: raw) else {
                throw RelayTaskFailure("不支持的外部 CLI：\(raw)。")
            }
            var detection = cliDetections.first(where: { $0.kind == kind })
            if detection?.installed != true || detection?.headlessReady != true {
                let fresh = await cliAgent.detect(kind)
                updateDetection(fresh)
                detection = fresh
            }
            guard let detection else { throw RelayCLIError.notInstalled(kind) }
            guard detection.installed else { throw RelayCLIError.notInstalled(kind) }
            guard detection.headlessReady else {
                throw RelayCLIError.notReady(detection.detail ?? "\(kind.displayName) 当前不可用。")
            }
            return kind
        }
        if cliDetections.isEmpty { await refreshCLIDetections() }
        let profile = textProfile
        let ordered: [RelayCLIKind] = [.codex, .claude]
        if let ready = ordered.first(where: { kind in
            cliDetections.first(where: { $0.kind == kind })?.isReady(for: profile) == true
        }) {
            return ready
        }
        await refreshCLIDetections()
        if let ready = ordered.first(where: { kind in
            cliDetections.first(where: { $0.kind == kind })?.isReady(for: profile) == true
        }) {
            return ready
        }
        guard let profile else { throw RelayCLIError.missingProfile }
        let installed = cliDetections.filter { $0.installed && $0.headlessReady }
        if installed.isEmpty {
            throw RelayCLIError.notReady("未检测到可用的 Codex 或 Claude Code。请先在本机安装命令行工具。")
        }
        throw RelayCLIError.notReady(
            "已检测到 \(installed.map(\.kind.displayName).joined(separator: "、"))，但当前文字服务使用「\(profile.api.title)」。Codex 需要 \(RelayCLIKind.codex.requiredAPI.title)，Claude Code 需要 \(RelayCLIKind.claude.requiredAPI.title)。"
        )
    }

    private func updateDetection(_ detection: RelayCLIDetection) {
        if let index = cliDetections.firstIndex(where: { $0.kind == detection.kind }) {
            cliDetections[index] = detection
        } else {
            cliDetections.append(detection)
        }
    }

    private func executeCourseTask(_ task: AssistantRelayTask, target: RelayTaskTarget) async throws -> AssistantRelayResult {
        guard let courseID = task.courseID, let source = localSources[courseID] else {
            throw RelayTaskFailure("未找到任务指定的 Mac 本地课程。请确认课程仍在 Mac 课程库中，并重新从 iPhone 提交。")
        }
        let root: URL
        do {
            if let bookmark = source.localBookmark {
                root = try CourseBookmark.resolve(bookmark).url
            } else if let path = source.localPath {
                root = URL(fileURLWithPath: path)
            } else {
                throw RelayTaskFailure("课程没有可用的本地目录。")
            }
        } catch {
            throw RelayTaskFailure("课程目录不可用：\(error.localizedDescription)")
        }
        let courseRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: courseRoot.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw RelayTaskFailure("课程目录不存在或无法访问：\(source.title)")
        }
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }

        guard let profile = textProfile else { throw RelayCLIError.missingProfile }
        let kind = try await resolveCLI(requested: task.cli)
        guard profile.api == kind.requiredAPI else {
            throw RelayCLIError.incompatibleProtocol(kind, profile.api.title)
        }
        let key = try ai.key(for: profile)

        mutateRecord(task.id, persist: true) { value in
            value.status = .running
            value.cli = kind.displayName
            value.phaseText = "准备运行 \(kind.displayName)…"
            value.updatedAt = Date()
            value.error = nil
        }
        await emitProgress(taskID: task.id, target: target, phase: .accepted,
                            step: "Mac 已接收课程任务，正在读取课程目录…")
        let before = try await BackgroundWork.run { RelayFileSnapshot.capture(root: courseRoot) }
        await emitProgress(taskID: task.id, target: target, phase: .running,
                            step: "正在运行 \(kind.displayName)…")
        let prompt = Self.courseTaskPrompt(taskPrompt: task.prompt, courseTitle: source.title)
        let gate = RelayCLIProgressGate()
        let result = try await cliAgent.run(
            kind: kind, courseRoot: courseRoot, prompt: prompt,
            profile: profile, apiKey: key,
            onProgress: { [weak self] update in
                if let snapshot = await gate.accept(update) {
                    await self?.emitProgress(taskID: task.id, target: target, phase: .running,
                                             partial: snapshot.partialText, step: snapshot.step)
                }
            }
        )
        let final = await gate.current()
        let after = try await BackgroundWork.run { RelayFileSnapshot.capture(root: courseRoot) }
        let changed = after.changedPaths(since: before)
        await emitProgress(taskID: task.id, target: target, phase: .running,
                            partial: final.partial.isEmpty ? result.text : final.partial,
                            step: "CLI 已完成，正在整理改动…")
        let summary = changed.isEmpty
            ? "任务已完成，未检测到课程文件改动"
            : "任务已完成，修改了 \(changed.count) 个文件"
        return AssistantRelayResult(
            taskID: task.id, status: .done, markdown: result.text, completedAt: Date(),
            deviceID: task.deviceID, prompt: task.prompt, title: task.title,
            summary: summary, cli: kind.displayName, changedFiles: changed,
            log: result.log.isEmpty ? nil : result.log, mode: task.mode
        )
    }

    private static func courseTaskPrompt(taskPrompt: String, courseTitle: String) -> String {
        """
        你在知序 Mac 应用的本地课程目录中执行用户任务。当前工作目录就是课程「\(courseTitle)」的根目录。
        规则：
        1. 只读取和修改当前课程目录内的文件，不访问课程目录之外的路径。
        2. 不要执行 git commit、git push、git tag、git reset 或其他远端/历史操作；知序会单独展示改动，由用户决定何时同步。
        3. 完成后用中文简要说明做了什么、修改了哪些文件，以及需要用户检查什么。

        用户任务：
        \(taskPrompt.trimmingCharacters(in: .whitespacesAndNewlines))
        """
    }

    // MARK: Relay queue

    private func processQueue(tasks: [AssistantRelayTask], store: AssistantRelayStore, root: URL, token: Int) async {
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        isRunning = true
        defer {
            if token == runToken { isRunning = false }
        }
        for task in tasks {
            if Task.isCancelled { return }
            let precheck = try? await BackgroundWork.run { () -> (hasResult: Bool, cancelled: Bool) in
                let resultURL = store.resultsDirectory.appendingPathComponent(task.id.uuidString.lowercased() + ".json")
                if FileManager.default.fileExists(atPath: resultURL.path) {
                    try? store.removeTask(id: task.id)
                    try? store.removeCancel(id: task.id)
                    return (true, false)
                }
                if store.isCancellationRequested(for: task.id) {
                    return (false, true)
                }
                return (false, false)
            }
            if precheck?.hasResult == true { continue }
            if precheck?.cancelled == true {
                let partial = records.first(where: { $0.id == task.id })?.partialMarkdown
                let result = AssistantRelayResult(
                    taskID: task.id, status: .cancelled,
                    markdown: partial?.isEmpty == false ? partial : nil,
                    error: "已取消", completedAt: Date(), deviceID: task.deviceID,
                    prompt: task.prompt, title: task.title,
                    conversationID: task.conversationID, hintTier: task.hintTier, mode: task.mode
                )
                await finishRelayTask(task: task, result: result, store: store)
                continue
            }
            let flag = RelayFileCancelFlag()
            let work = Task { try await self.executeTask(task, target: .relay(store)) }
            let watcher = Task {
                while !Task.isCancelled && !work.isCancelled {
                    let requested = (try? await BackgroundWork.run {
                        store.isCancellationRequested(for: task.id)
                    }) ?? false
                    if requested {
                        flag.mark()
                        work.cancel()
                        break
                    }
                    do { try await Task.sleep(for: .milliseconds(500)) } catch { break }
                }
            }
            defer { watcher.cancel() }
            do {
                let result = try await withTaskCancellationHandler {
                    try await work.value
                } onCancel: {
                    work.cancel()
                }
                watcher.cancel()
                await finishRelayTask(task: task, result: result, store: store)
            } catch {
                watcher.cancel()
                if flag.isMarked {
                    let partial = records.first(where: { $0.id == task.id })?.partialMarkdown
                    let result = AssistantRelayResult(
                        taskID: task.id, status: .cancelled,
                        markdown: partial?.isEmpty == false ? partial : nil,
                        error: "已取消", completedAt: Date(), deviceID: task.deviceID,
                        prompt: task.prompt, title: task.title,
                        conversationID: task.conversationID, hintTier: task.hintTier, mode: task.mode
                    )
                    await finishRelayTask(task: task, result: result, store: store)
                } else if Task.isCancelled || error is CancellationError {
                    if token == runToken { markRelayQueued(task.id) }
                    return
                } else {
                    let result = AssistantRelayResult(
                        taskID: task.id, status: .failed, error: error.localizedDescription,
                        completedAt: Date(), deviceID: task.deviceID,
                        prompt: task.prompt, title: task.title,
                        conversationID: task.conversationID, hintTier: task.hintTier, mode: task.mode
                    )
                    await finishRelayTask(task: task, result: result, store: store)
                }
            }
        }
    }

    private func enrichedResult(_ result: AssistantRelayResult, task: AssistantRelayTask) -> AssistantRelayResult {
        var value = result
        if value.mode == nil { value.mode = task.mode }
        if task.mode == "answer" {
            if value.document == nil { value.document = task.document }
            if value.history == nil { value.history = task.history }
        }
        if task.mode == "course-task", value.payload == nil {
            var payload: [String: String] = [:]
            if let courseID = task.courseID { payload["courseID"] = courseID }
            if let courseTitle = task.courseTitle { payload["courseTitle"] = courseTitle }
            if !payload.isEmpty { value.payload = payload }
        }
        if task.mode == "cet-import", value.payload == nil {
            value.payload = task.payload
        }
        return value
    }

    private func finishRelayTask(task: AssistantRelayTask, result rawResult: AssistantRelayResult, store: AssistantRelayStore) async {
        let result = enrichedResult(rawResult, task: task)
        let phase: AssistantRelayProgress.Phase
        switch result.status {
        case .done: phase = .completed
        case .failed: phase = .failed
        case .cancelled: phase = .cancelled
        }
        await emitProgress(taskID: task.id, target: .relay(store), phase: phase,
                            partial: result.markdown, summary: result.summary,
                            changed: result.changedFiles, log: result.log)
        do {
            try await BackgroundWork.run {
                try store.writeResult(result)
                try? store.removeTask(id: task.id)
                try? store.removeCancel(id: task.id)
                try? store.removeProgress(id: task.id)
            }
            applyResultToRecord(task: task, result: result, source: .relay)
            if result.status == .done {
                lastCompleted = Date()
                lastError = nil
            } else if result.status == .failed {
                lastError = result.error
            }
        } catch {
            lastError = "无法写入 Mac 接力结果：" + error.localizedDescription
            mutateRecord(task.id, persist: true) { value in
                value.status = .failed
                value.phaseText = "结果写入失败"
                value.error = lastError
                value.completedAt = Date()
                value.updatedAt = Date()
            }
        }
    }

    private func finishLocalTask(task: AssistantRelayTask, result rawResult: AssistantRelayResult) async {
        let result = enrichedResult(rawResult, task: task)
        let phase: AssistantRelayProgress.Phase
        switch result.status {
        case .done: phase = .completed
        case .failed: phase = .failed
        case .cancelled: phase = .cancelled
        }
        await emitProgress(taskID: task.id, target: .local, phase: phase,
                            partial: result.markdown, summary: result.summary,
                            changed: result.changedFiles, log: result.log)
        applyResultToRecord(task: task, result: result, source: .local)
        localTasks[task.id] = nil
    }

    private func markRelayQueued(_ id: UUID) {
        mutateRecord(id, persist: true) { value in
            guard value.status == .running || value.status == .queued else { return }
            value.status = .queued
            value.phaseText = "等待 Mac 继续处理"
            value.updatedAt = Date()
        }
    }

    // MARK: Records

    private func mutateRecord(_ id: UUID, persist: Bool = false, _ body: (inout MacTaskRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        body(&records[index])
        if persist { persistNow() }
    }

    private func upsertRecord(_ record: MacTaskRecord, persist: Bool) {
        var value = record
        value.partialMarkdown = String(value.partialMarkdown.prefix(200_000))
        value.log = String(value.log.suffix(80_000))
        value.steps = Array(value.steps.prefix(60))
        if let index = records.firstIndex(where: { $0.id == value.id }) {
            records[index] = value
        } else {
            records.insert(value, at: 0)
        }
        while records.count > 120, let oldest = records.lastIndex(where: { !$0.status.isActive }) {
            records.remove(at: oldest)
        }
        if persist { persistNow() }
    }

    private func applyResultToRecord(task: AssistantRelayTask, result: AssistantRelayResult, source: MacTaskRecord.Source) {
        var record = records.first(where: { $0.id == task.id }) ?? MacTaskRecord(task: task, source: source)
        switch result.status {
        case .done:
            record.status = .completed
            record.phaseText = "已完成"
            record.error = nil
        case .failed:
            record.status = .failed
            record.phaseText = "失败"
            record.error = result.error
        case .cancelled:
            record.status = .cancelled
            record.phaseText = "已取消"
            record.error = result.error ?? "已取消"
        }
        record.completedAt = result.completedAt
        record.updatedAt = result.completedAt
        record.conversationID = result.conversationID ?? task.conversationID ?? record.conversationID
        record.hintTier = result.hintTier ?? task.hintTier ?? record.hintTier
        record.cli = result.cli ?? record.cli
        if let summary = result.summary { record.summary = String(summary.prefix(20_000)) }
        if let log = result.log { record.log = String(log.suffix(80_000)) }
        if let changed = result.changedFiles { record.changedFiles = changed }
        if let markdown = result.markdown, !markdown.isEmpty {
            record.partialMarkdown = String(markdown.prefix(200_000))
        }
        upsertRecord(record, persist: true)
    }

    private func emitProgress(taskID: UUID, target: RelayTaskTarget, phase: AssistantRelayProgress.Phase,
                              partial: String? = nil, step: String? = nil, summary: String? = nil,
                              changed: [String]? = nil, log: String? = nil) async {
        guard let index = records.firstIndex(where: { $0.id == taskID }) else { return }
        let now = Date()
        var record = records[index]
        record.updatedAt = now
        if let partial { record.partialMarkdown = String(partial.prefix(200_000)) }
        if let step, !step.isEmpty {
            let clipped = String(step.prefix(240))
            if record.steps.last != clipped {
                record.steps.append(clipped)
                if record.steps.count > 60 { record.steps.removeFirst(record.steps.count - 60) }
            }
            record.phaseText = clipped
        }
        if let summary { record.summary = String(summary.prefix(20_000)) }
        if let changed { record.changedFiles = changed }
        if let log { record.log = String(log.suffix(80_000)) }
        if phase == .accepted || phase == .thinking || phase == .running {
            if record.status == .queued || record.status == .running {
                record.status = .running
            }
        }
        records[index] = record
        guard case .relay(let store) = target else { return }
        let progress = AssistantRelayProgress(
            taskID: taskID, phase: phase,
            partialMarkdown: record.partialMarkdown.isEmpty ? nil : record.partialMarkdown,
            steps: record.steps.isEmpty ? nil : record.steps,
            summary: summary ?? (record.summary.isEmpty ? nil : record.summary),
            changedFiles: changed ?? (record.changedFiles.isEmpty ? nil : record.changedFiles),
            log: record.log.isEmpty ? nil : record.log,
            updatedAt: now
        )
        _ = try? await BackgroundWork.run { try store.writeProgress(progress) }
    }

    private func persistNow() {
        do { try history.save(records) }
        catch { lastError = "任务历史保存失败：" + error.localizedDescription }
    }
}
