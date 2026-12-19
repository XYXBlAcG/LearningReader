import Foundation
import SwiftUI
import AppKit
import Combine
import LearningCore
import AICore
import PracticeCore

/// Syncs macOS course/web annotations and AI explanation records through the
/// same iCloud Drive `.zhixu/devices/<deviceID>.json` transport used on iPhone.
@MainActor
final class MacPersonalSyncService: ObservableObject {
    @Published private(set) var configuration: PersonalDataSyncConfiguration?
    @Published private(set) var isSyncing = false
    @Published private(set) var status = ""
    @Published private(set) var issue: String?
    @Published private(set) var lastSuccess: Date?
    @Published private(set) var folderLocationText: String?
    @Published private(set) var folderIsICloudDrive = false

    private enum Keys {
        static let configuration = "macPersonalSyncConfiguration"
        static let deviceID = "macPersonalSyncDeviceID"
        static let lastSuccess = "macPersonalSyncLastSuccess"
    }

    private let annotations: AnnotationWorkspace
    private let ai: MacAIService
    private let defaults: UserDefaults
    private let baselines: PortableSyncBaselineStore
    private var lastAttempt = Date.distantPast

    init(annotations: AnnotationWorkspace, ai: MacAIService, defaults: UserDefaults = .standard,
         baselines: PortableSyncBaselineStore = PortableSyncBaselineStore()) {
        self.annotations = annotations
        self.ai = ai
        self.defaults = defaults
        self.baselines = baselines
        if let data = defaults.data(forKey: Keys.configuration) {
            configuration = try? JSONDecoder().decode(PersonalDataSyncConfiguration.self, from: data)
        }
        lastSuccess = defaults.object(forKey: Keys.lastSuccess) as? Date
        refreshFolderState()
    }

    var hasFolder: Bool { configuration != nil }
    var folderTitle: String { configuration?.folderName ?? "未选择文件夹" }
    var isAutomatic: Bool { configuration?.automatic ?? true }
    var folderName: String { configuration?.folderName ?? "" }

    var deviceID: String {
        if let value = defaults.string(forKey: Keys.deviceID), !value.isEmpty { return value }
        let value = "mac-" + UUID().uuidString.lowercased()
        defaults.set(value, forKey: Keys.deviceID)
        return value
    }

    @discardableResult
    func chooseFolder() -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "选择同步文件夹"
        panel.message = "选择与 iPhone 相同的 iCloud 云盘文件夹。"
        if let cloud = FileManager.default.url(forUbiquityContainerIdentifier: nil) {
            panel.directoryURL = cloud
        } else {
            let cloudDocs = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
            if FileManager.default.fileExists(atPath: cloudDocs.path) {
                panel.directoryURL = cloudDocs
            }
        }
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            try setFolder(url)
            return true
        } catch {
            issue = error.localizedDescription
            return false
        }
    }

    func setFolder(_ url: URL) throws {
        let bookmark = try CourseBookmark.make(for: url)
        let updated = PersonalDataSyncConfiguration(bookmark: bookmark, folderName: url.lastPathComponent,
                                                    identity: PersonalDataSyncConfiguration.identity(for: url),
                                                    automatic: true)
        persist(updated)
        configuration = updated
        status = ""
        issue = nil
        refreshFolderState()
        Task { [weak self] in await self?.sync() }
    }

    func clearFolder() {
        guard !isSyncing else { return }
        defaults.removeObject(forKey: Keys.configuration)
        defaults.removeObject(forKey: Keys.lastSuccess)
        configuration = nil
        status = ""
        issue = nil
        lastSuccess = nil
        folderLocationText = nil
        folderIsICloudDrive = false
    }

    func setAutomatic(_ value: Bool) {
        guard var updated = configuration, updated.automatic != value else { return }
        updated.automatic = value
        persist(updated)
        configuration = updated
    }

    func sync(automatic: Bool = false) async {
        guard !isSyncing, let configuration else { return }
        if automatic {
            guard configuration.automatic else { return }
            let now = Date()
            if let lastSuccess, now.timeIntervalSince(lastSuccess) < 60 { return }
            if now.timeIntervalSince(lastAttempt) < 60 { return }
        }
        lastAttempt = Date()
        isSyncing = true
        status = "正在读取 iCloud 记录…"
        issue = nil
        defer { isSyncing = false }
        do {
            let resolved = try CourseBookmark.resolve(configuration.bookmark)
            let root = resolved.url
            let scoped = root.startAccessingSecurityScopedResource()
            defer { if scoped { root.stopAccessingSecurityScopedResource() } }
            try performSync(root: root, configuration: configuration, staleBookmark: resolved.isStale)
            status = "已同步：\(configuration.folderName)"
            refreshFolderState()
        } catch {
            status = "同步未完成"
            issue = error.localizedDescription
        }
    }

    private func performSync(root: URL, configuration: PersonalDataSyncConfiguration, staleBookmark: Bool) throws {
        let captured = try capture()
        let baselineKey = StudySource.hash(configuration.identity)
        let baseline = try baselines.load(baselineKey)
        let remotePayloads = try PortableICloudSyncStore.readPayloads(in: root)
        var remote = PortableSyncPayload()
        for payload in remotePayloads { remote = remote.merged(with: payload) }
        var local = captured.recordingDeletions(since: baseline)
        local.courseKey = ""
        let merged = local.merged(with: remote)
        try apply(merged)
        let stillLocal = try capture()
        let retained = stillLocal.recordingDeletions(since: captured).merged(with: merged)
        try PortableICloudSyncStore.write(retained, deviceID: deviceID, in: root)
        try baselines.save(retained, key: baselineKey)
        if staleBookmark, let bookmark = try? CourseBookmark.make(for: root) {
            var updated = configuration
            updated.bookmark = bookmark
            updated.identity = PersonalDataSyncConfiguration.identity(for: root)
            persist(updated)
            self.configuration = updated
        }
        let now = Date()
        lastSuccess = now
        defaults.set(now, forKey: Keys.lastSuccess)
    }

    private func capture() throws -> PortableSyncPayload {
        if let issue = annotations.issue { throw ReaderError.course(issue) }
        var payload = PortableSyncPayload()
        payload.annotations = annotations.items
        payload.studies = try ai.allStudyRecords()
        return payload
    }

    private func apply(_ payload: PortableSyncPayload) throws {
        let deleted = payload.deletedKeys ?? [:]
        let removedAnnotations = Set(annotations.items.filter {
            deleted["annotation:" + $0.id.uuidString] != nil
        }.map(\.id))
        if !removedAnnotations.isEmpty {
            annotations.removeForSync(removedAnnotations)
            if let issue = annotations.issue { throw ReaderError.course(issue) }
        }
        annotations.merge(payload.annotations)
        if let issue = annotations.issue { throw ReaderError.course(issue) }

        guard let study = ai.study else { throw ReaderError.course(ai.issue ?? "无法打开本地讲解库。") }
        let existing = try study.records()
        let removedStudies = Set(existing.filter {
            deleted["study:" + $0.id.uuidString] != nil
        }.map(\.id))
        try ai.applySyncedStudies(payload.studies, deleting: removedStudies)
    }

    private func persist(_ configuration: PersonalDataSyncConfiguration) {
        if let data = try? JSONEncoder().encode(configuration) {
            defaults.set(data, forKey: Keys.configuration)
        }
    }

    private func refreshFolderState() {
        guard let configuration, let resolved = try? CourseBookmark.resolve(configuration.bookmark) else {
            folderLocationText = nil
            folderIsICloudDrive = false
            return
        }
        let location = AssistantRelayFolder.locate(resolved.url)
        folderLocationText = location.displayName
        folderIsICloudDrive = location.isICloudDrive
    }
}

struct MacPersonalSyncSettingsView: View {
    @ObservedObject var sync: MacPersonalSyncService

    var body: some View {
        Form {
            Section("iCloud 文件夹") {
                LabeledContent("同步文件夹") {
                    HStack(spacing: 8) {
                        Text(sync.folderTitle)
                            .foregroundStyle(sync.hasFolder ? .primary : .secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button(sync.hasFolder ? "更换" : "选择") { sync.chooseFolder() }
                        if sync.hasFolder {
                            Button("移除", role: .destructive) { sync.clearFolder() }
                                .disabled(sync.isSyncing)
                        }
                    }
                }
                if let location = sync.folderLocationText {
                    LabeledContent("位置") {
                        Text(location)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.trailing)
                    }
                }
                if sync.hasFolder {
                    Toggle("打开应用时自动同步", isOn: Binding(
                        get: { sync.isAutomatic },
                        set: { sync.setAutomatic($0) }
                    ))
                }
                HStack(spacing: 10) {
                    Button(sync.isSyncing ? "正在同步…" : "立即同步") {
                        Task { await sync.sync() }
                    }
                    .disabled(!sync.hasFolder || sync.isSyncing)
                    if let last = sync.lastSuccess {
                        Text("上次成功：" + last.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if !sync.status.isEmpty {
                    Text(sync.status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let issue = sync.issue {
                    Label(issue, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(StudyAppearance.dangerText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if sync.hasFolder, !sync.folderIsICloudDrive {
                    Text("这个文件夹不在 iCloud 云盘 中，iPhone 无法读取。请改选 iCloud 云盘里的文件夹。")
                        .font(.caption)
                        .foregroundStyle(StudyAppearance.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section("说明") {
                Text("在 iPhone 的「设置 → 个人数据同步」选择同一个 iCloud 云盘文件夹后，Mac 与 iPhone 会同步课程/网页笔记与高亮、AI 讲解记录，并合并不同设备的新增、修改和删除。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("不会同步 API Key、AI 服务配置，以及单文件 PDF 的页面标注与提问记录。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .macSettingsChrome()
    }
}
