import Foundation
import AICore
import LearningCore
import Combine

enum AssistantRelayError: LocalizedError {
    case notConfigured
    case emptyPrompt
    case invalidFolder
    case invalidCETTask

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "请先选择 Mac 接力文件夹（建议与 iCloud 同步使用同一个文件夹）。"
        case .emptyPrompt: return "先输入要交给 Mac 的问题。"
        case .invalidFolder: return "无法访问这个文件夹，请重新选择。"
        case .invalidCETTask: return "真题任务缺少试卷路径。"
        }
    }
}

/// iPhone side of the relay. Tasks are written to the shared iCloud folder;
/// the Mac app polls the same folder, answers questions or stages CET papers,
/// and writes results back.
@MainActor
final class AssistantRelayClient: ObservableObject {
    static let shared = AssistantRelayClient()

    @Published private(set) var pendingCount = 0
    @Published private(set) var unreadResults: [AssistantRelayResult] = []
    @Published private(set) var folderName: String? = nil
    @Published private(set) var isPolling = false
    @Published var issue: String?

    private let defaults = UserDefaults.standard
    private let relayBookmarkKey = "assistantRelayFolderBookmark"
    private let relayFolderNameKey = "assistantRelayFolderName"
    private let importedKey = "assistantRelayImportedResults"
    private let syncConfigurationKey = "personalICloudSyncConfiguration"

    private init() {
        folderName = currentFolderName()
    }

    var isConfigured: Bool {
        resolveRoot() != nil
    }

    var rootURL: URL? {
        resolveRoot()
    }

    var statusText: String? {
        if pendingCount > 0 { return "Mac 接力：\(pendingCount) 个等待中" }
        if !unreadResults.isEmpty { return "Mac 接力：有 \(unreadResults.count) 个结果" }
        return nil
    }

    /// Saves a standalone relay folder when the user has not configured
    /// iCloud personal sync yet.
    func chooseFolder(_ url: URL) throws {
        let bookmark = try CourseBookmark.make(for: url)
        defaults.set(bookmark, forKey: relayBookmarkKey)
        defaults.set(url.lastPathComponent, forKey: relayFolderNameKey)
        folderName = url.lastPathComponent
        issue = nil
    }

    @discardableResult
    func enqueue(prompt: String, document: String? = nil, title: String? = nil) throws -> UUID {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AssistantRelayError.emptyPrompt }
        guard let root = resolveRoot() else { throw AssistantRelayError.notConfigured }
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        let task = AssistantRelayTask(
            deviceID: ICloudSyncStore.deviceID(),
            prompt: trimmed,
            document: document.map { String($0.prefix(200_000)) },
            title: title.map { String($0.prefix(120)) },
            mode: "answer"
        )
        let store = AssistantRelayStore(root: root)
        try store.prepare()
        try store.enqueue(task)
        refreshPendingCount(root: root)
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
            deviceID: ICloudSyncStore.deviceID(),
            prompt: "准备 \(title)",
            title: title,
            mode: "cet-import",
            payload: payload
        )
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        let store = AssistantRelayStore(root: root)
        try store.prepare()
        try store.enqueue(task)
        refreshPendingCount(root: root)
        issue = nil
        return task.id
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

    /// Reads results produced by the Mac. Imported IDs are remembered locally
    /// so a repeated poll never re-imports the same answer.
    func poll() async {
        guard !isPolling else { return }
        guard let root = resolveRoot() else { return }
        isPolling = true
        defer { isPolling = false }
        do {
            let snapshot = try await BackgroundWork.run { () -> (tasks: [AssistantRelayTask], results: [AssistantRelayResult]) in
                let scoped = root.startAccessingSecurityScopedResource()
                defer { if scoped { root.stopAccessingSecurityScopedResource() } }
                let store = AssistantRelayStore(root: root)
                return (try store.loadTasks(), try store.loadResults())
            }
            let deviceID = ICloudSyncStore.deviceID()
            pendingCount = snapshot.tasks.count(where: { $0.deviceID == deviceID })
            let imported = Set(defaults.stringArray(forKey: importedKey) ?? [])
            let existing = Set(unreadResults.map(\.taskID))
            let fresh = snapshot.results.filter {
                !imported.contains($0.taskID.uuidString) && !existing.contains($0.taskID) &&
                ($0.deviceID == nil || $0.deviceID == deviceID)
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
    }

    func refreshFolderName() {
        folderName = currentFolderName()
    }

    private func refreshPendingCount(root: URL) {
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        guard let tasks = try? AssistantRelayStore(root: root).loadTasks() else { return }
        let deviceID = ICloudSyncStore.deviceID()
        pendingCount = tasks.count(where: { $0.deviceID == deviceID })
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
        if let data = defaults.data(forKey: relayBookmarkKey),
           let resolved = try? CourseBookmark.resolve(data) {
            return resolved.url
        }
        if let data = defaults.data(forKey: syncConfigurationKey),
           let configuration = try? JSONDecoder().decode(ICloudSyncConfiguration.self, from: data),
           let resolved = try? CourseBookmark.resolve(configuration.bookmark) {
            return resolved.url
        }
        return nil
    }
}
