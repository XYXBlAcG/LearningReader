import SwiftUI
import LearningCore
import AICore
import PracticeCore

struct SyncSettingsView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var journal: LearningJournal
    @ObservedObject var classroom: ClassroomWorkspace
    @EnvironmentObject private var ai: AIWorkspace
    @EnvironmentObject private var study: StudyWorkspace
    @EnvironmentObject private var annotations: AnnotationWorkspace
    @Environment(\.dismiss) private var dismiss
    @AppStorage("syncMainRepo") private var mainRepositoryName = ""
    @AppStorage("syncQuestionAssessments") private var syncAssessments = false
    @State private var syncing = false
    @State private var status = ""
    @State private var issue: String?
    @State private var account = ""
    @State private var login = false
    @State private var externalPath: String?

    private var targetName: String {
        model.selected?.repository?.fullName ?? "当前课程不是 GitHub 仓库"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("GitHub 账号") {
                    LabeledContent("账号", value: account.isEmpty ? "未登录" : account)
                    if account.isEmpty { Button("登录 GitHub") { login = true } }
                    else { Button("重新登录 GitHub") { login = true } }
                }
                Section("同步") {
                    LabeledContent("同步到", value: targetName)
                    LabeledContent("分支", value: "zhixu")
                    Toggle("同步作答自评", isOn: $syncAssessments)
                        .disabled(syncing)
                    if syncAssessments, model.selected?.isPrivate == false {
                        Text("公开仓库的自评记录也会公开。").font(.caption).foregroundStyle(.secondary)
                    }
                    Button(syncing ? "正在同步…" : "立即同步") { sync() }
                        .disabled(syncing || account.isEmpty || model.selected?.repository == nil)
                    if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
                    if let issue { Text(issue).foregroundStyle(.red) }
                    if let externalPath {
                        Button("仍然覆盖非知序文件", role: .destructive) {
                            self.externalPath = nil
                            sync(forcePath: externalPath)
                        }
                        .disabled(syncing)
                    }
                }
                Section {
                    Text("使用与课程相同的 GitHub 账号和仓库；只写仓库内的 .zhixu/，不改课程文件。知序只删除自己创建的文件；修改非知序文件前会警告。").font(.caption).foregroundStyle(.secondary)
                    Text("如果同步提示没有写入权限，请到 GitHub App 设置把 Contents 改为 Read and write，然后重新登录。").font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("个人数据同步")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task { loadAccount() }
            .onChange(of: login) { value in if !value { loadAccount() } }
            .sheet(isPresented: $login) { ConnectionView(model: model) }
            .dismissKeyboardToolbar()
        }
    }

    private func loadAccount() {
        do { account = try Credentials.read()?.login ?? "" }
        catch { account = "" }
    }

    private func sync(forcePath: String? = nil) {
        guard !syncing else { return }
        guard let course = model.selected, let repository = course.repository else {
            issue = "当前课程不是 GitHub 课程，无法同步。"
            return
        }
        let target = repository
        let main = (try? Repository(mainRepositoryName.isEmpty ? target.fullName : mainRepositoryName)) ?? target
        let courseKey = course.learningKey
        syncing = true; issue = nil; status = "准备同步…"; externalPath = nil
        Task {
            do {
                let token = try await model.githubAccessToken()
                let client = GitHubSyncClient()
                try await ensureBranch(client: client, repository: target, branch: "zhixu", token: token)
                let manifestFile = try await client.read(repository: target, path: ".zhixu/manifest.json", branch: "zhixu", token: token)
                var manifest = try SyncDecoding.manifest(manifestFile?.data)
                let remoteFile = try await client.read(repository: target, path: ".zhixu/data.json", branch: "zhixu", token: token)
                try validateOwnership(path: ".zhixu/data.json", remote: remoteFile, manifest: manifest, forcePath: forcePath)
                let remote = try SyncDecoding.payload(remoteFile?.data)
                guard remote.courseKey.isEmpty || remote.courseKey==courseKey else{throw ReaderError.course("远程数据不属于当前课程，已停止同步")}
                if let error=annotations.issue ?? study.issue ?? classroom.issue ?? journal.issue {throw ReaderError.course(error)}
                let baselines=SyncBaselineStore(),baselineKey=StudySource.hash(target.fullName+":"+courseKey)
                let baseline=try baselines.load(baselineKey)
                var local = SyncPayload()
                local.courseKey = courseKey
                local.annotations = annotations.items
                local.studies = try study.allRecordsChecked()
                local.lessons = classroom.lessons
                local.journal = journal.archive
                let merged = local.recordingDeletions(since:baseline).merged(with: remote)
                let data = try JSONEncoder().encode(merged)
                let sha = try await client.write(repository: target, path: ".zhixu/data.json", branch: "zhixu", message: "知序同步：\(course.title)", data: data, sha: remoteFile?.sha, token: token)
                manifest.files[".zhixu/data.json"] = SyncFileRecord(sha256: StudySource.hash(String(decoding: data, as: UTF8.self)))
                if syncAssessments {
                    let path = ".zhixu/assessments/" + StudySource.hash(courseKey) + ".json"
                    let file = try await client.read(repository: target, path: path, branch: "zhixu", token: token)
                    let remote = try file.map { try QuestionAssessmentSyncFile.decode($0.data, courseKey: courseKey) } ?? .init()
                    let mergedAssessments = try ai.assessments.snapshot().forCourse(courseKey).merged(with: remote)
                    if remote != mergedAssessments {
                        let encoded = try QuestionAssessmentSyncFile.encode(mergedAssessments, courseKey: courseKey)
                        _ = try await client.write(repository: target, path: path, branch: "zhixu", message: "知序同步：作答自评", data: encoded, sha: file?.sha, token: token)
                        manifest.files[path] = SyncFileRecord(sha256: StudySource.hash(String(decoding: encoded, as: UTF8.self)))
                    } else if let file {
                        manifest.files[path] = SyncFileRecord(sha256: StudySource.hash(String(decoding: file.data, as: UTF8.self)))
                    }
                    try ai.assessments.merge(mergedAssessments)
                }
                let targetManifestData = try JSONEncoder().encode(manifest)
                _ = try await client.write(repository: target, path: ".zhixu/manifest.json", branch: "zhixu", message: "知序同步：文件清单", data: targetManifestData, sha: manifestFile?.sha, token: token)
                await MainActor.run {
                    let deleted=merged.deletedKeys ?? [:]
                    for item in annotations.items where deleted["annotation:"+item.id.uuidString] != nil {_=annotations.delete(item)}
                    study.delete(Set(study.records.filter{deleted["study:"+$0.id.uuidString] != nil}.map(\.id)))
                    for item in classroom.lessons where deleted["lesson:"+item.id.uuidString] != nil {classroom.delete(item.id)}
                    journal.removeSyncedChapters(Set(journal.archive.chapters.filter{deleted["chapter:"+$0.id.uuidString] != nil}.map(\.id)))
                    annotations.merge(merged.annotations)
                    study.merge(merged.studies)
                    classroom.merge(merged.lessons)
                    journal.merge(merged.journal)
                    if mainRepositoryName.isEmpty { mainRepositoryName = main.fullName }
                    status = "个人记录已同步，正在同步配置…"
                }
                let mainManifestFile = try await client.read(repository: main, path: ".zhixu/manifest.json", branch: "zhixu", token: token)
                var mainManifest = try SyncDecoding.manifest(mainManifestFile?.data)
                let configFile = try await client.read(repository: main, path: ".zhixu/config/ai.json", branch: "zhixu", token: token)
                try validateOwnership(path: ".zhixu/config/ai.json", remote: configFile, manifest: mainManifest, forcePath: forcePath)
                let configData = try await syncSettings(client: client, repository: main, branch: "zhixu", token: token, existing: configFile)
                mainManifest.files[".zhixu/config/ai.json"] = SyncFileRecord(sha256: StudySource.hash(String(decoding: configData, as: UTF8.self)))
                let mainManifestData = try JSONEncoder().encode(mainManifest)
                _ = try await client.write(repository: main, path: ".zhixu/manifest.json", branch: "zhixu", message: "知序同步：文件清单", data: mainManifestData, sha: mainManifestFile?.sha, token: token)
                if let error=annotations.issue ?? study.issue ?? classroom.issue ?? journal.issue {throw ReaderError.course(error)}
                try baselines.save(merged,key:baselineKey)
                await MainActor.run { status="已同步 · \(sha.prefix(8))"; externalPath = nil; syncing = false }
            } catch {
                await MainActor.run {
                    syncing = false
                    status = "同步失败，本机数据保留"
                    if let ownership = error as? SyncOwnershipError, case .external(let path) = ownership {
                        externalPath = path
                        issue = ownership.localizedDescription
                    } else if let reader = error as? ReaderError, case .authorization = reader {
                        issue = "GitHub App 没有写入权限。请到 GitHub App 设置把 Contents 改为 Read and write，然后重新登录。"
                    } else {
                        issue = error.localizedDescription
                    }
                }
            }
        }
    }

    private func ensureBranch(client: GitHubSyncClient, repository: Repository, branch: String, token: String) async throws {
        if try await client.branchHead(repository: repository, branch: branch, token: token) != nil { return }
        let metadata = try await GitHubClient().metadata(repository: repository, token: token)
        guard let head = try await client.branchHead(repository: repository, branch: metadata.default_branch, token: token) else { throw ReaderError.unavailable(404) }
        try await client.createBranch(repository: repository, branch: branch, from: head, token: token)
    }

    private func validateOwnership(path: String, remote: GitHubFile?, manifest: SyncManifest, forcePath: String?) throws {
        guard let remote, manifest.files[path]?.createdBy != "zhixu", forcePath != path else { return }
        throw SyncOwnershipError.external(path)
    }

    private func syncSettings(client: GitHubSyncClient, repository: Repository, branch: String, token: String, existing: GitHubFile?) async throws -> Data {
        try await ensureBranch(client: client, repository: repository, branch: branch, token: token)
        let remote = try existing.map{try JSONDecoder().decode(AISettings.self,from:$0.data)} ?? AISettings()
        if (remote.updatedAt ?? .distantPast) > (ai.settings.updatedAt ?? .distantPast) {
            await MainActor.run { ai.update(remote) }
            if let issue=ai.issue{throw ReaderError.course(issue)}
        }
        var upload = ai.settings
        upload.updatedAt = Date()
        let data = try JSONEncoder().encode(upload)
        _ = try await client.write(repository: repository, path: ".zhixu/config/ai.json", branch: branch, message: "知序同步：AI 配置", data: data, sha: existing?.sha, token: token)
        return data
    }
}
