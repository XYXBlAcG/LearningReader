import SwiftUI
import LearningCore

struct SyncSettingsView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var journal: LearningJournal
    @ObservedObject var classroom: ClassroomWorkspace
    @EnvironmentObject private var ai: AIWorkspace
    @EnvironmentObject private var toast: ToastCenter
    @EnvironmentObject private var sync: PersonalSyncCoordinator
    @Environment(\.dismiss) private var dismiss
    @AppStorage("syncQuestionAssessments") private var existingAssessments = false
    @State private var mode: PersonalSyncTransport = .github
    @State private var repository = ""
    @State private var branch = "zhixu"
    @State private var timeZoneID = TimeZone.current.identifier
    @State private var automatic = false
    @State private var useTime = false
    @State private var earliestTime = PersonalSyncTime(hour: 22, minute: 30)
    @State private var assessments = false
    @State private var englishRecords = false
    @State private var allowPublic = false
    @State private var issue: String?
    @State private var account = ""
    @State private var login = false
    @State private var confirmPath: String?
    @State private var choosingFolder = false
    @State private var folderName = ""
    @State private var iCloudAutomatic = true

    var body: some View {
        NavigationStack {
            Form {
                Section("当前同步") {
                    LabeledContent("正在使用", value: activeTargetLabel)
                    if let last = sync.lastSuccess {
                        LabeledContent("上次成功", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                    Text(alternateNote)
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("同步方式") {
                    Picker("同步方式", selection: $mode) {
                        Text("iCloud 文件夹").tag(PersonalSyncTransport.iCloud)
                        Text("GitHub").tag(PersonalSyncTransport.github)
                    }
                    .pickerStyle(.segmented)
                    Text(mode == .iCloud
                         ? "把笔记、批注、AI 讲解、课堂记录和学习日志写入你选择的 iCloud Drive 文件夹。每台设备各选一次同一个文件夹，系统负责同步文件。"
                         : "把个人数据写入你自己的私有 GitHub 仓库分支，需要登录 GitHub。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if mode == .iCloud {
                    Section("iCloud 文件夹") {
                        LabeledContent("文件夹", value: folderName.isEmpty ? "尚未选择" : folderName)
                        Button(folderName.isEmpty ? "选择 iCloud Drive 文件夹" : "更换文件夹") { choosingFolder = true }
                        Toggle("打开应用时自动同步", isOn: $iCloudAutomatic)
                            .onChange(of: iCloudAutomatic) { _, value in updateICloudAutomatic(value) }
                        Text("请选择 iCloud Drive 中的文件夹（不是“我的 iPhone”）。该文件夹对同一 Apple ID 可见，请不要选择共享给他人的文件夹。API Key 不会同步；在另一台设备上选择同一个文件夹后，启动或回到前台时会自动合并。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Section("GitHub 账号") {
                        LabeledContent("账号", value: account.isEmpty ? "未登录" : account)
                        Button(account.isEmpty ? "登录 GitHub" : "重新登录 GitHub") { login = true }
                            .buttonStyle(SecondaryTextButtonStyle())
                    }
                    Section("同步目标") {
                        TextField("仓库 owner/repository", text: $repository)
                            .onChange(of: repository) { _, _ in
                                if repository != sync.configuration?.repository.fullName { allowPublic = false }
                            }
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        if let current = model.selected?.repository {
                            Button("使用当前课程仓库") { repository = current.fullName }
                        }
                        TextField("同步分支", text: $branch)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Toggle("允许公开仓库同步", isOn: $allowPublic)
                        if allowPublic {
                            Text("公开仓库的所有分支都可以被他人阅读，包括其中的个人记录。").font(.caption)
                        }
                        Toggle("同步作答自评", isOn: $assessments)
                        Toggle("同步英语作答与成绩", isOn: $englishRecords)
                        Toggle("每天自动同步", isOn: $automatic)
                        Picker("每日同步时区", selection: $timeZoneID) {
                            ForEach(Array(Set(TimeZone.knownTimeZoneIdentifiers + [timeZoneID])).sorted(), id: \.self) {
                                Text($0).tag($0)
                            }
                        }
                        .pickerStyle(.navigationLink)
                        if automatic {
                            Toggle("指定每天最早同步时间", isOn: $useTime)
                            if useTime {
                                DatePicker("最早同步", selection: timeSelection, displayedComponents: .hourAndMinute)
                                    .environment(\.timeZone, syncZone)
                            }
                        }
                        Button("保存设置") { if save() { toast.show("个人同步设置已保存") } }
                            .disabled(repository.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }.disabled(sync.syncing)
                }
                Section("同步状态") {
                    if mode == .iCloud {
                        if let configuration = sync.iCloudConfiguration {
                            LabeledContent("已保存的目标", value: configuration.folderName)
                        }
                    } else if let configuration = sync.configuration {
                        LabeledContent("已保存的目标", value: "\(configuration.repository.fullName)（\(configuration.branch)）")
                        if let zone = sync.effectiveTimeZoneID {
                            LabeledContent("同步时区", value: zone)
                        }
                    }
                    if let report = sync.lastConflictReport {
                        LabeledContent("上次冲突", value: "\(report.conflicts.count) 项（" +
                                       report.detectedAt.formatted(date: .abbreviated, time: .shortened) + "）")
                        if let path = report.archivePath {
                            ShareLink(item: URL(fileURLWithPath: path)) {
                                Label("导出冲突备份", systemImage: "square.and.arrow.up")
                            }
                        }
                        Text("冲突已按较新版本自动解决，另一版本已备份，不参与同步。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button(sync.syncing ? "正在同步…" : "立即同步") { run() }
                        .disabled(sync.syncing || (mode == .iCloud
                            ? sync.iCloudConfiguration == nil
                            : (account.isEmpty || repository.isEmpty)))
                    if !sync.status.isEmpty { Text(sync.status).font(.caption).foregroundStyle(.secondary) }
                    if let issue = issue ?? sync.issue { Text(issue).foregroundStyle(AppTheme.dangerText) }
                    if let path = sync.externalPath {
                        Button("确认覆盖此文件", role: .destructive) { confirmPath = path }
                            .disabled(sync.syncing)
                    }
                }
            }
            .appSettingsChrome()
            .navigationTitle("个人数据同步")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task {
                loadAccount()
                mode = sync.transport
                if let configuration = sync.iCloudConfiguration {
                    folderName = configuration.folderName
                    iCloudAutomatic = configuration.automatic
                }
                if let configuration = sync.configuration {
                    repository = configuration.repository.fullName
                    branch = configuration.branch
                    timeZoneID = configuration.timeZoneID
                    automatic = configuration.automatic
                    useTime = configuration.earliestTime != nil
                    if let time = configuration.earliestTime { earliestTime = time }
                    assessments = configuration.assessments
                    englishRecords = configuration.englishRecords == true
                    allowPublic = configuration.allowPublic == true
                } else {
                    repository = model.selected?.repository?.fullName ?? ""
                    assessments = existingAssessments
                }
            }
            .onChange(of: login) { _, shown in if !shown { loadAccount() } }
            .onChange(of: mode) { _, value in
                guard value != sync.transport else { return }
                if sync.selectTransport(value) {
                    if value == .iCloud, folderName.isEmpty, let configuration = sync.iCloudConfiguration {
                        folderName = configuration.folderName
                    }
                    Task {
                        await sync.sync(model: model, ai: ai, journal: journal, classroom: classroom, automatic: false)
                    }
                } else {
                    mode = sync.transport
                    issue = value == .iCloud ? "请先选择 iCloud 同步文件夹。" : "请先填写并保存 GitHub 同步目标。"
                }
            }
            .onChange(of: sync.transport) { _, value in
                if mode != value { mode = value }
            }
            .sheet(isPresented: $login) { ConnectionView(model: model) }
            .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
                chooseFolder(result)
            }
            .confirmationDialog("覆盖此文件？", isPresented: Binding(get: { confirmPath != nil }, set: { if !$0 { confirmPath = nil } }),
                                presenting: confirmPath) { path in
                Button("覆盖", role: .destructive) { run(forcePath: path) }
            } message: { path in Text(path) }
            .dismissKeyboardToolbar()
        }
    }

    private var activeTargetLabel: String {
        switch sync.transport {
        case .iCloud:
            return sync.iCloudConfiguration.map { "iCloud：" + $0.folderName } ?? "iCloud 未配置"
        case .github:
            return sync.configuration.map { "GitHub：" + $0.repository.fullName + " " + $0.branch } ?? "GitHub 未配置"
        }
    }

    private var alternateNote: String {
        switch sync.transport {
        case .iCloud:
            if let configuration = sync.configuration {
                return "GitHub（\(configuration.repository.fullName) \(configuration.branch)）已保留，切换后继续使用。"
            }
            return "GitHub 尚未配置。"
        case .github:
            if let configuration = sync.iCloudConfiguration {
                return "iCloud（\(configuration.folderName)）已保留，切换后继续使用。"
            }
            return "iCloud 尚未配置。"
        }
    }

    private var syncZone: TimeZone {
        let isExistingTarget = sync.configuration?.repository.fullName.caseInsensitiveCompare(repository) == .orderedSame
            && sync.configuration?.branch == branch
        return TimeZone(identifier: (isExistingTarget ? sync.effectiveTimeZoneID : nil) ?? timeZoneID) ?? .current
    }

    private var timeSelection: Binding<Date> {
        let calendar = PersonalSyncDay.calendar(syncZone.identifier)
        return Binding(get: {
            PersonalSyncDay.earliest(.now, zone: syncZone.identifier, time: earliestTime, tomorrow: false)
        }, set: { date in
            earliestTime = .init(hour: calendar.component(.hour, from: date), minute: calendar.component(.minute, from: date))
        })
    }

    private func loadAccount() {
        account = (try? Credentials.read()?.login) ?? ""
    }

    @discardableResult
    private func save() -> Bool {
        do {
            let configuration = try PersonalSyncConfiguration(repository: Repository(repository),
                branch: branch.trimmingCharacters(in: .whitespacesAndNewlines), timeZoneID: timeZoneID,
                automatic: automatic, assessments: assessments, allowPublic: allowPublic, englishRecords: englishRecords,
                earliestTime: useTime ? earliestTime : nil)
            if sync.configuration != configuration { try sync.configure(configuration) }
            else { sync.selectTransport(.github) }
            issue = nil
            return true
        } catch {
            issue = error.localizedDescription
            return false
        }
    }

    private func chooseFolder(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let bookmark = try CourseBookmark.make(for: url)
            let configuration = ICloudSyncConfiguration(bookmark: bookmark, folderName: url.lastPathComponent,
                                                        identity: ICloudSyncConfiguration.identity(for: url),
                                                        automatic: iCloudAutomatic)
            try sync.configureICloud(configuration)
            folderName = configuration.folderName
            issue = nil
            toast.show("已设置 iCloud 同步文件夹")
        } catch {
            issue = error.localizedDescription
        }
    }

    private func updateICloudAutomatic(_ value: Bool) {
        guard var configuration = sync.iCloudConfiguration, configuration.automatic != value else { return }
        configuration.automatic = value
        try? sync.configureICloud(configuration)
    }

    private func run(forcePath: String? = nil) {
        if mode != sync.transport {
            guard sync.selectTransport(mode) else {
                issue = mode == .iCloud ? "请先选择 iCloud 同步文件夹。" : "请先填写并保存 GitHub 同步目标。"
                return
            }
        }
        if mode == .iCloud {
            guard sync.iCloudConfiguration != nil else { issue = "请先选择 iCloud 同步文件夹。"; return }
        } else if forcePath == nil {
            guard save() else { return }
        }
        Task { await sync.sync(model: model, ai: ai, journal: journal, classroom: classroom,
                               automatic: false, forcePath: forcePath) }
    }
}
