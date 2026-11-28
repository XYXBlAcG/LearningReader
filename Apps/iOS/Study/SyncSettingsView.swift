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
    @State private var repository = ""
    @State private var branch = "zhixu"
    @State private var timeZoneID = TimeZone.current.identifier
    @State private var automatic = false
    @State private var assessments = false
    @State private var englishRecords = false
    @State private var allowPublic = false
    @State private var issue: String?
    @State private var account = ""
    @State private var login = false
    @State private var confirmPath: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("GitHub 账号") {
                    LabeledContent("账号", value: account.isEmpty ? "未登录" : account)
                    Button(account.isEmpty ? "登录 GitHub" : "重新登录 GitHub") { login = true }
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
                    Button("保存设置") { if save() { toast.show("个人同步设置已保存") } }
                        .disabled(repository.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }.disabled(sync.syncing)
                Section("同步状态") {
                    if let configuration = sync.configuration {
                        LabeledContent("已保存的目标", value: configuration.repository.fullName + " · " + configuration.branch)
                        if let zone = sync.effectiveTimeZoneID {
                            LabeledContent("同步时区", value: zone)
                        }
                    }
                    if let last = sync.lastSuccess {
                        LabeledContent("上次成功", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                    Button(sync.syncing ? "正在同步…" : "立即同步") { run() }
                        .disabled(sync.syncing || account.isEmpty || repository.isEmpty)
                    if !sync.status.isEmpty { Text(sync.status).font(.caption).foregroundStyle(.secondary) }
                    if let issue = issue ?? sync.issue { Text(issue).foregroundStyle(.red) }
                    if let path = sync.externalPath {
                        Button("确认覆盖此文件", role: .destructive) { confirmPath = path }
                            .disabled(sync.syncing)
                    }
                }
            }
            .navigationTitle("个人数据同步")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task {
                loadAccount()
                if let configuration = sync.configuration {
                    repository = configuration.repository.fullName
                    branch = configuration.branch
                    timeZoneID = configuration.timeZoneID
                    automatic = configuration.automatic
                    assessments = configuration.assessments
                    englishRecords = configuration.englishRecords == true
                    allowPublic = configuration.allowPublic == true
                } else {
                    repository = model.selected?.repository?.fullName ?? ""
                    assessments = existingAssessments
                }
            }
            .onChange(of: login) { _, shown in if !shown { loadAccount() } }
            .sheet(isPresented: $login) { ConnectionView(model: model) }
            .confirmationDialog("覆盖此文件？", isPresented: Binding(get: { confirmPath != nil }, set: { if !$0 { confirmPath = nil } }),
                                presenting: confirmPath) { path in
                Button("覆盖", role: .destructive) { run(forcePath: path) }
            } message: { path in Text(path) }
            .dismissKeyboardToolbar()
        }
    }

    private func loadAccount() {
        account = (try? Credentials.read()?.login) ?? ""
    }

    @discardableResult
    private func save() -> Bool {
        do {
            let configuration = try PersonalSyncConfiguration(repository: Repository(repository),
                branch: branch.trimmingCharacters(in: .whitespacesAndNewlines), timeZoneID: timeZoneID,
                automatic: automatic, assessments: assessments, allowPublic: allowPublic, englishRecords: englishRecords)
            if sync.configuration != configuration { try sync.configure(configuration) }
            issue = nil
            return true
        } catch {
            issue = error.localizedDescription
            return false
        }
    }

    private func run(forcePath: String? = nil) {
        if forcePath == nil {
            guard save() else { return }
        }
        Task { await sync.sync(model: model, ai: ai, journal: journal, classroom: classroom,
                               automatic: false, forcePath: forcePath) }
    }
}
