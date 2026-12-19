import Foundation
import AICore
import LearningCore
import Combine

enum AssistantRelayError: LocalizedError {
    case notConfigured
    case emptyPrompt
    case invalidFolder
    case localFolder
    case invalidCETTask
    case taskTooLarge
    case emptyCourseTask
    case invalidCourse

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "请先选择 iCloud 云盘 中的 Mac 接力文件夹。"
        case .emptyPrompt: return "先输入要交给 Mac 的问题。"
        case .invalidFolder: return "无法访问这个文件夹，请重新选择。"
        case .localFolder:
            return "这个文件夹位于 iPhone 本机，Mac 无法访问。请在「文件」App 的 iCloud 云盘 中新建或选择双方共用的文件夹。"
        case .invalidCETTask: return "真题任务缺少试卷路径。"
        case .taskTooLarge: return "任务内容过长（最多 60 KB），请拆分后再提交。"
        case .emptyCourseTask: return "先输入要让 Mac 完成的课程任务。"
        case .invalidCourse: return "请选择 Mac 提供的本地课程。"
        }
    }
}

/// iPhone side of the relay. Tasks, progress, presence and results live in the
/// shared iCloud folder; the Mac app polls the same folder, answers questions,
/// runs local course tasks with a CLI, stages CET papers and writes results back.
@MainActor
final class AssistantRelayClient: ObservableObject {
    static let shared = AssistantRelayClient()
    static let maxHistoryMessages = 22
    static let maxHistoryBytes = 280_000

    @Published private(set) var pendingCount = 0
    @Published private(set) var pendingTasks: [AssistantRelayTask] = []
    @Published private(set) var progress: [UUID: AssistantRelayProgress] = [:]
    @Published private(set) var allResults: [AssistantRelayResult] = []
    @Published private(set) var unreadResults: [AssistantRelayResult] = []
    @Published private(set) var macPresence: AssistantRelayPresence?
    @Published private(set) var folderName: String? = nil
    @Published private(set) var folderLocationText: String? = nil
    @Published private(set) var folderIssue: String? = nil
    @Published private(set) var isPolling = false
    @Published var issue: String?

    private let defaults = UserDefaults.standard
    private let relayBookmarkKey = "assistantRelayFolderBookmark"
    private let relayFolderNameKey = "assistantRelayFolderName"
    private let importedKey = "assistantRelayImportedResults"
    private let cancelledKey = "assistantRelayCancelledTaskIDs"
    private let syncConfigurationKey = "personalICloudSyncConfiguration"
    private let ownDeviceID = ICloudSyncStore.deviceID()
    private var locallyCancelledIDs: Set<UUID> = []
    private var resolvedFolderURL: URL?
    private var lastPresenceWrite = Date.distantPast

    private init() {
        folderName = currentFolderName()
        let stored = defaults.stringArray(forKey: cancelledKey) ?? []
        locallyCancelledIDs = Set(stored.compactMap(UUID.init(uuidString:)))
        refreshFolderState()
    }

    var isConfigured: Bool {
        resolvedFolderURL != nil
    }

    var rootURL: URL? {
        resolveRoot()
    }

    var macOnline: Bool {
        macPresence?.isOnline() == true
    }

    var statusText: String? {
        if pendingCount > 0 { return "Mac 接力：\(pendingCount) 个等待中" }
        if !unreadResults.isEmpty { return "Mac 接力：有 \(unreadResults.count) 个结果" }
        return nil
    }

    var pendingCourseTasks: [AssistantRelayTask] {
        pendingTasks.filter { $0.mode == "course-task" }.sorted { $0.createdAt > $1.createdAt }
    }

    var courseTaskResults: [AssistantRelayResult] {
        allResults
            .filter { Self.resultMode($0) == "course-task" }
            .sorted { $0.completedAt > $1.completedAt }
    }

    /// Saves a standalone relay folder when the user has not configured
    /// iCloud personal sync yet. Folders inside the app's own device container
    /// are rejected because the Mac can never read them.
    func chooseFolder(_ url: URL) throws {
        let location = AssistantRelayFolder.locate(url, localContainer: URL(fileURLWithPath: NSHomeDirectory()))
        guard !location.isOnDeviceOnly else { throw AssistantRelayError.localFolder }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let bookmark = try CourseBookmark.make(for: url)
        defaults.set(bookmark, forKey: relayBookmarkKey)
        defaults.set(url.lastPathComponent, forKey: relayFolderNameKey)
        folderName = url.lastPathComponent
        refreshFolderState()
        issue = nil
        lastPresenceWrite = .distantPast
        Task { [weak self] in await self?.poll() }
    }

    @discardableResult
    func enqueue(prompt: String, document: String? = nil, title: String? = nil) throws -> UUID {
        try enqueueAnswer(prompt: prompt, document: document, title: title)
    }

    @discardableResult
    func enqueueAnswer(prompt: String, document: String? = nil, title: String? = nil,
                       conversationID: UUID? = nil, history: [AssistantRelayMessage] = [],
                       hintTier: AIHintTier? = nil) throws -> UUID {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AssistantRelayError.emptyPrompt }
        guard let root = resolveRoot() else { throw AssistantRelayError.notConfigured }
        let preparedHistory = Self.preparedHistory(history)
        let task = AssistantRelayTask(
            deviceID: ownDeviceID,
            prompt: trimmed,
            document: document.map { String($0.prefix(200_000)) },
            title: title.map { String($0.prefix(120)) },
            mode: "answer",
            conversationID: conversationID?.uuidString,
            hintTier: hintTier?.rawValue,
            history: preparedHistory.isEmpty ? nil : preparedHistory
        )
        try Self.write(task: task, root: root)
        optimisticEnqueue(task)
        issue = nil
        return task.id
    }

    /// Submits a task for a Mac-local course published through presence.
    @discardableResult
    func enqueueCourseTask(courseID: String, courseTitle: String, prompt: String,
                           cli: String? = nil) throws -> UUID {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AssistantRelayError.emptyCourseTask }
        guard trimmed.utf8.count <= 60_000 else { throw AssistantRelayError.taskTooLarge }
        let targetID = courseID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetID.isEmpty else { throw AssistantRelayError.invalidCourse }
        guard let root = resolveRoot() else { throw AssistantRelayError.notConfigured }
        let cleanTitle = courseTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = "课程任务：" + (cleanTitle.isEmpty ? "Mac 课程" : cleanTitle)
        let task = AssistantRelayTask(
            deviceID: ownDeviceID,
            prompt: trimmed,
            title: title,
            mode: "course-task",
            courseID: targetID,
            courseTitle: cleanTitle.isEmpty ? nil : cleanTitle,
            cli: cli
        )
        try Self.write(task: task, root: root)
        optimisticEnqueue(task)
        issue = nil
        return task.id
    }

    /// Asks the Mac to download and stage a CET paper bundle. The Mac writes
    /// `paper`, `answer` and optional `audio` artifacts; the iPhone imports
    /// them only after the user approves.
    @discardableResult
    func enqueueCETImport(band: String, year: Int, month: Int, set: String,
                          paperPath: String, answerPath: String? = nil,
                          audioPath: String? = nil, paperID: String? = nil) throws -> UUID {
        guard let root = resolveRoot() else { throw AssistantRelayError.notConfigured }
        let trimmedPaper = paperPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPaper.isEmpty else { throw AssistantRelayError.invalidCETTask }
        var payload = [
            "band": band,
            "year": String(year),
            "month": String(month),
            "set": set,
            "paperPath": trimmedPaper
        ]
        if let answerPath, !answerPath.isEmpty { payload["answerPath"] = answerPath }
        if let audioPath, !audioPath.isEmpty { payload["audioPath"] = audioPath }
        if let paperID, !paperID.isEmpty { payload["paperID"] = paperID }
        let title = "CET 真题 \(year).\(String(format: "%02d", month)) \(set)"
        let task = AssistantRelayTask(
            deviceID: ownDeviceID,
            prompt: "准备 \(title)",
            title: title,
            mode: "cet-import",
            payload: payload
        )
        try Self.write(task: task, root: root)
        optimisticEnqueue(task)
        issue = nil
        return task.id
    }

    /// Cancels a queued or running Mac task. Writing the cancel marker stops a
    /// running Mac task; removing the task file prevents an offline Mac from
    /// starting it later. The card disappears locally immediately.
    func cancelTask(_ id: UUID) {
        locallyCancelledIDs.insert(id)
        persistCancelledIDs()
        pendingTasks.removeAll { $0.id == id }
        pendingCount = pendingTasks.count
        guard let root = resolveRoot() else { return }
        let deviceID = ownDeviceID
        Task { [weak self] in
            _ = try? await BackgroundWork.run {
                let scoped = root.startAccessingSecurityScopedResource()
                defer { if scoped { root.stopAccessingSecurityScopedResource() } }
                let store = AssistantRelayStore(root: root)
                try? store.prepare()
                try? store.requestCancel(taskID: id, deviceID: deviceID)
                try? store.removeTask(id: id)
            }
            await self?.poll()
        }
    }

    /// Resolves a Mac-produced artifact. Callers must keep the security scope
    /// of the relay folder while reading it.
    func artifactURL(for result: AssistantRelayResult, name: String) -> URL? {
        guard let root = resolveRoot() else { return nil }
        return AssistantRelayStore(root: root).artifactURL(taskID: result.taskID, name: name)
    }

    func artifactDirectory(for result: AssistantRelayResult) -> URL? {
        guard let root = resolveRoot() else { return nil }
        return AssistantRelayStore(root: root).artifactDirectory(taskID: result.taskID)
    }

    /// Reads tasks, progress, presence and results produced by the Mac. Imported
    /// result IDs are remembered locally so a repeated poll never re-imports the
    /// same answer.
    func poll() async {
        guard !isPolling else { return }
        refreshFolderState()
        guard let root = resolvedFolderURL else {
            if macPresence != nil { macPresence = nil }
            return
        }
        isPolling = true
        defer { isPolling = false }
        let now = Date()
        let heartbeat: AssistantRelayPresence? = now.timeIntervalSince(lastPresenceWrite) >= 4.5
            ? AssistantRelayPresence(
                deviceID: ownDeviceID,
                kind: AssistantRelayPresence.iphoneKind,
                updatedAt: now,
                version: Self.appVersion,
                supportedModes: ["answer", "course-task", "cet-import"]
            )
            : nil
        do {
            let snapshot = try await BackgroundWork.run { () -> (tasks: [AssistantRelayTask], results: [AssistantRelayResult], progress: [AssistantRelayProgress], presences: [AssistantRelayPresence]) in
                let scoped = root.startAccessingSecurityScopedResource()
                defer { if scoped { root.stopAccessingSecurityScopedResource() } }
                let store = AssistantRelayStore(root: root)
                let tasks = try store.loadTasks()
                let results = try store.loadResults()
                let progress = try store.loadProgress()
                if let heartbeat {
                    try? store.writePresence(heartbeat)
                }
                let presences = try store.loadPresences()
                return (tasks, results, progress, presences)
            }
            if heartbeat != nil { lastPresenceWrite = now }
            let ownID = ownDeviceID
            let imported = Set(defaults.stringArray(forKey: importedKey) ?? [])
            let cancelled = locallyCancelledIDs
            let ownTasks = snapshot.tasks.filter { $0.deviceID == ownID }
            let ownResults = snapshot.results.filter { $0.deviceID == nil || $0.deviceID == ownID }
            let resultIDs = Set(ownResults.map(\.taskID))
            let activeTasks = ownTasks.filter {
                !resultIDs.contains($0.id) && !cancelled.contains($0.id) && !imported.contains($0.id.uuidString)
            }
            pendingTasks = activeTasks.sorted { $0.createdAt < $1.createdAt }
            pendingCount = pendingTasks.count

            var progressMap: [UUID: AssistantRelayProgress] = [:]
            for item in snapshot.progress.sorted(by: { $0.updatedAt < $1.updatedAt }) {
                progressMap[item.taskID] = item
            }
            progress = progressMap

            let latestMac = snapshot.presences
                .filter { $0.kind == AssistantRelayPresence.macKind }
                .sorted { $0.updatedAt < $1.updatedAt }
                .last
            macPresence = latestMac

            let mapped = ownResults.map { result -> AssistantRelayResult in
                guard cancelled.contains(result.taskID), result.status != .cancelled else { return result }
                var copy = result
                copy.status = .cancelled
                copy.markdown = nil
                copy.error = "已取消"
                copy.artifacts = nil
                copy.summary = "任务已取消"
                copy.changedFiles = nil
                copy.requiresApproval = nil
                copy.payload = nil
                return copy
            }
            allResults = mapped.sorted { $0.completedAt < $1.completedAt }

            let existing = Set(unreadResults.map(\.taskID))
            let fresh = mapped.filter { result in
                // Course-task results are presented directly from `allResults`
                // in the Agent/Mac task UI; only answer and CET results need a
                // one-shot importer.
                Self.resultMode(result) != "course-task" &&
                !imported.contains(result.taskID.uuidString) &&
                !existing.contains(result.taskID)
            }
            if !fresh.isEmpty {
                unreadResults.append(contentsOf: fresh)
                unreadResults.sort { $0.completedAt < $1.completedAt }
            }
            issue = nil
        } catch {
            issue = error.localizedDescription
        }
    }

    /// Called after the UI has imported or shown a result.
    func consume(_ result: AssistantRelayResult) {
        unreadResults.removeAll { $0.taskID == result.taskID }
        var imported = defaults.stringArray(forKey: importedKey) ?? []
        if !imported.contains(result.taskID.uuidString) {
            imported.append(result.taskID.uuidString)
            if imported.count > 300 { imported.removeFirst(imported.count - 300) }
            defaults.set(imported, forKey: importedKey)
        }
        if locallyCancelledIDs.remove(result.taskID) != nil {
            persistCancelledIDs()
        }
        pendingTasks.removeAll { $0.id == result.taskID }
        pendingCount = pendingTasks.count
    }

    func refreshFolderName() {
        folderName = currentFolderName()
        refreshFolderState()
    }

    private func refreshFolderState() {
        if let data = defaults.data(forKey: relayBookmarkKey) {
            guard let resolved = try? CourseBookmark.resolve(data) else {
                setFolderState(url: nil, location: nil, issue: "无法读取已保存的接力文件夹，请重新选择。")
                return
            }
            applyFolderURL(resolved.url)
            return
        }
        if let data = defaults.data(forKey: syncConfigurationKey),
           let configuration = try? JSONDecoder().decode(ICloudSyncConfiguration.self, from: data),
           let resolved = try? CourseBookmark.resolve(configuration.bookmark) {
            applyFolderURL(resolved.url)
            return
        }
        setFolderState(url: nil, location: nil, issue: nil)
    }

    private func applyFolderURL(_ url: URL) {
        let location = AssistantRelayFolder.locate(url, localContainer: URL(fileURLWithPath: NSHomeDirectory()))
        if location.isOnDeviceOnly {
            setFolderState(url: nil, location: location.displayName,
                           issue: "当前「\(url.lastPathComponent)」文件夹位于 iPhone 本机，Mac 无法访问。请在 iCloud 云盘 中重新选择双方共用的文件夹。")
        } else if location.isICloudDrive {
            setFolderState(url: url, location: location.displayName, issue: nil)
        } else {
            setFolderState(url: url, location: location.displayName,
                           issue: "这个文件夹不在 iCloud 云盘 中；请确认 Mac 也能访问同一个共享文件夹。")
        }
    }

    private func setFolderState(url: URL?, location: String?, issue: String?) {
        resolvedFolderURL = url
        if folderLocationText != location { folderLocationText = location }
        if folderIssue != issue { folderIssue = issue }
    }

    static func resultMode(_ result: AssistantRelayResult) -> String {
        if let mode = result.mode, !mode.isEmpty { return mode }
        if result.artifacts?["paper"] != nil { return "cet-import" }
        if result.cli != nil || result.changedFiles != nil { return "course-task" }
        return "answer"
    }

    private static var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        return "\(short) (\(build))"
    }

    private static func write(task: AssistantRelayTask, root: URL) throws {
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        let store = AssistantRelayStore(root: root)
        try store.prepare()
        try store.enqueue(task)
    }

    private static func preparedHistory(_ input: [AssistantRelayMessage]) -> [AssistantRelayMessage] {
        let cleaned: [AssistantRelayMessage] = input.compactMap { item in
            let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let role = item.role == "assistant" ? "assistant" : "user"
            return AssistantRelayMessage(role: role, text: text)
        }
        var selected: [AssistantRelayMessage] = []
        var total = 0
        for item in cleaned.reversed() {
            guard selected.count < maxHistoryMessages else { break }
            let bytes = item.text.utf8.count
            guard total + bytes <= maxHistoryBytes else { break }
            selected.append(item)
            total += bytes
        }
        selected.reverse()
        while let first = selected.first, first.role != "user" {
            selected.removeFirst()
        }
        return selected
    }

    private func optimisticEnqueue(_ task: AssistantRelayTask) {
        if !pendingTasks.contains(where: { $0.id == task.id }) {
            pendingTasks.append(task)
            pendingTasks.sort { $0.createdAt < $1.createdAt }
            pendingCount = pendingTasks.count
        }
        Task { [weak self] in await self?.poll() }
    }

    private func persistCancelledIDs() {
        if locallyCancelledIDs.count > 200 {
            locallyCancelledIDs = Set(locallyCancelledIDs.prefix(200))
        }
        defaults.set(Array(locallyCancelledIDs.map(\.uuidString)), forKey: cancelledKey)
    }

    private func currentFolderName() -> String? {
        if let name = defaults.string(forKey: relayFolderNameKey), !name.isEmpty {
            return name
        }
        if let data = defaults.data(forKey: syncConfigurationKey),
           let configuration = try? JSONDecoder().decode(ICloudSyncConfiguration.self, from: data),
           !configuration.folderName.isEmpty {
            return configuration.folderName
        }
        return nil
    }

    private func resolveRoot() -> URL? {
        resolvedFolderURL
    }
}
