import SwiftUI
import LearningCore
import AICore

struct SyncSettingsView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var journal: LearningJournal
    @ObservedObject var classroom: ClassroomWorkspace
    @EnvironmentObject private var ai: AIWorkspace
    @EnvironmentObject private var study: StudyWorkspace
    @EnvironmentObject private var annotations: AnnotationWorkspace
    @EnvironmentObject private var practice: PracticeWorkspace
    @Environment(\.dismiss) private var dismiss
    @AppStorage("syncClientID") private var clientID = ""
    @AppStorage("syncRepo") private var repositoryName = ""
    @AppStorage("syncBranch") private var branch = "zhixu"
    @AppStorage("syncMainRepo") private var mainRepositoryName = ""
    @State private var challenge: DeviceChallenge?
    @State private var loginTask: Task<Void, Never>?
    @State private var syncing = false
    @State private var status = ""
    @State private var issue: String?
    @State private var account = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("GitHub 同步账号") {
                    LabeledContent("账号", value: account.isEmpty ? "未连接" : account)
                    TextField("同步 GitHub App Client ID", text: $clientID).autocorrectionDisabled()
                    Button(account.isEmpty ? "连接同步 GitHub App" : "重新连接") { connect() }
                        .disabled(clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || syncing)
                    if account.isEmpty { Button("退出同步账号", role: .destructive) { signOut() } }
                }
                if let challenge {
                    Section("在 GitHub 确认") {
                        Text(challenge.user_code).font(.title2.monospaced()).textSelection(.enabled)
                        Link("打开 GitHub 验证页面", destination: challenge.verification_uri)
                        Text("确认后返回知序，连接会自动完成。").font(.caption)
                    }
                }
                Section("同步仓库") {
                    TextField("owner/repository（留空使用当前课程仓库）", text: $repositoryName).autocorrectionDisabled().textInputAutocapitalization(.never)
                    TextField("分支", text: $branch).autocorrectionDisabled().textInputAutocapitalization(.never)
                    TextField("主仓库（AI 配置）", text: $mainRepositoryName).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Text("数据只写入 .zhixu/，使用独立分支，不改课程文件。主仓库用于跨设备同步 AI 配置。").font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Button(syncing ? "正在同步…" : "立即同步") { sync() }
                        .disabled(syncing || account.isEmpty || model.selected == nil)
                    if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
                    if let issue { Text(issue).foregroundStyle(.red) }
                }
                Section {
                    Text("需要单独创建一个 GitHub App：Contents 读写、Metadata 只读，并安装到课程仓库。课程仓库保持原有公开/私有状态；公开仓库的 .zhixu/ 也会公开。").font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("个人数据同步")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task { loadAccount() }
            .onDisappear { loginTask?.cancel() }
        }
    }

    private func loadAccount() {
        if let credential = try? SyncCredentials.read() { account = credential.login ?? "已连接" }
    }

    private func connect() {
        loginTask?.cancel()
        let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        loginTask = Task {
            do {
                let authorization = DeviceAuthorization()
                let value = try await authorization.begin(clientID: id)
                await MainActor.run { challenge = value }
                var credential = try await authorization.authorize(challenge: value, clientID: id)
                credential.login = try await GitHubClient().login(token: credential.accessToken)
                try SyncCredentials.save(credential)
                await MainActor.run { account = credential.login ?? "已连接"; challenge = nil; issue = nil }
            } catch is CancellationError { await MainActor.run { challenge = nil } }
            catch { await MainActor.run { challenge = nil; issue = error.localizedDescription } }
        }
    }

    private func signOut() {
        try? SyncCredentials.save(nil)
        account = ""
    }

    private func sync() {
        guard let course = model.selected, let repository = course.repository else {
            issue = "当前课程不是 GitHub 课程，无法同步。"
            return
        }
        guard let credential = try? SyncCredentials.read() else { issue = "请先连接同步 GitHub App。"; return }
        let target = (try? Repository(repositoryName.isEmpty ? repository.fullName : repositoryName)) ?? repository
        let main = (try? Repository(mainRepositoryName.isEmpty ? target.fullName : mainRepositoryName)) ?? target
        let courseKey = course.repositoryID.map { "github:\($0):\(course.branch):\(course.configuration.root)" } ?? "local:" + course.id
        syncing = true; issue = nil; status = "准备同步…"
        Task {
            do {
                let client = GitHubSyncClient()
                let branchName = branch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "zhixu" : branch
                try await ensureBranch(client: client, repository: target, branch: branchName, token: credential.accessToken)
                let remoteFile = try await client.read(repository: target, path: ".zhixu/data.json", branch: branchName, token: credential.accessToken)
                let remote = remoteFile.flatMap { try? JSONDecoder().decode(SyncPayload.self, from: $0.data) } ?? SyncPayload()
                var local = SyncPayload()
                local.courseKey = courseKey
                local.annotations = annotations.items
                local.studies = study.allRecords()
                local.lessons = classroom.lessons
                local.journal = journal.archive
                let merged = local.merged(with: remote)
                let data = try JSONEncoder().encode(merged)
                let sha = try await writeWithRetry(client: client, repository: target, path: ".zhixu/data.json", branch: branchName, message: "知序同步：\(course.title)", data: data, sha: remoteFile?.sha, token: credential.accessToken)
                await MainActor.run {
                    annotations.merge(merged.annotations)
                    study.merge(merged.studies)
                    classroom.merge(merged.lessons)
                    journal.merge(merged.journal)
                    status = "已同步 · \(sha.prefix(8))"
                }
                try await syncSettings(client: client, repository: main, branch: branchName, token: credential.accessToken)
                await MainActor.run { syncing = false }
            } catch {
                await MainActor.run { syncing = false; issue = error.localizedDescription; status = "同步失败，本机数据保留" }
            }
        }
    }

    private func ensureBranch(client: GitHubSyncClient, repository: Repository, branch: String, token: String) async throws {
        if try await client.branchHead(repository: repository, branch: branch, token: token) != nil { return }
        let metadata = try await GitHubClient().metadata(repository: repository, token: token)
        guard let head = try await client.branchHead(repository: repository, branch: metadata.default_branch, token: token) else { throw ReaderError.unavailable(404) }
        try await client.createBranch(repository: repository, branch: branch, from: head, token: token)
    }

    private func writeWithRetry(client: GitHubSyncClient, repository: Repository, path: String, branch: String, message: String, data: Data, sha: String?, token: String) async throws -> String {
        do { return try await client.write(repository: repository, path: path, branch: branch, message: message, data: data, sha: sha, token: token) }
        catch {
            let latest = try await client.read(repository: repository, path: path, branch: branch, token: token)
            return try await client.write(repository: repository, path: path, branch: branch, message: message, data: data, sha: latest?.sha, token: token)
        }
    }

    private func syncSettings(client: GitHubSyncClient, repository: Repository, branch: String, token: String) async throws {
        try await ensureBranch(client: client, repository: repository, branch: branch, token: token)
        let file = try await client.read(repository: repository, path: ".zhixu/config/ai.json", branch: branch, token: token)
        let remote = file.flatMap { try? JSONDecoder().decode(AISettings.self, from: $0.data) } ?? AISettings()
        if (remote.updatedAt ?? .distantPast) > (ai.settings.updatedAt ?? .distantPast) {
            await MainActor.run { ai.update(remote) }
        }
        var upload = ai.settings
        upload.updatedAt = Date()
        let data = try JSONEncoder().encode(upload)
        _ = try await writeWithRetry(client: client, repository: repository, path: ".zhixu/config/ai.json", branch: branch, message: "知序同步：AI 配置", data: data, sha: file?.sha, token: token)
    }
}
