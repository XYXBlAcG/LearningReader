import SwiftUI
import LearningCore

@MainActor
final class ReaderModel: ObservableObject {
    @Published private(set) var library = CourseLibrary()
    @Published private(set) var snapshot: CourseSnapshot?
    @Published private(set) var syncing = false
    @Published private(set) var authenticating = false
    @Published private(set) var authorized = false
    @Published private(set) var account = ""
    @Published private(set) var status = "添加课程，开始学习"
    @Published private(set) var lastSyncFailure: String?
    #if os(iOS)
    @Published var syncPresentation:CourseSyncProgress?
    private var credentialRefresh: Task<String, Error>?
    #endif
    @Published var issue: String?
    @Published var draft: CourseDraft?
    @Published var preparing = false
    @Published var workflowRunning = false
    @Published var workflowLog: String?
    private let client:GitHubClient
    private let authorization = DeviceAuthorization()
    private let oauth = GitHubOAuth()
    private let browser = InAppBrowser()
    private let directory: URL
    private var generation = UUID()
    private var lastAttempt = Date.distantPast
    private var started = false
    private var activeLocalURL: URL?
    private var activeLocalScoped = false
    private(set) var legacyState: [String: String] = [:]
    private var operation: Task<Void, Never>?
    var selected: CourseSource? { library.sources.first { $0.id == library.selectedID } }
    var legacyReadingState: Bool {
        if selected?.repositoryID == LegacyMigration.repositoryID { return true }
        #if os(macOS)
        return selected?.localPath != nil && selected?.localPath == UserDefaults.standard.string(forKey: "learningProject")
        #else
        return false
        #endif
    }
    private var libraryURL: URL { directory.appendingPathComponent("library.json") }

    init(directory:URL?=nil,client:GitHubClient=GitHubClient()) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.directory = directory ?? support.appendingPathComponent("LearningReader")
        self.client=client
    }

    func start() async {
        guard !started else { return }
        started = true
        do {
            let credential = try Credentials.read()
            authorized = credential != nil
            account = credential?.login ?? ""
            library = try CourseLibrary.read(at: libraryURL)
            if library.sources.isEmpty, let migrated = try LegacyMigration.migrate(to: directory) {
                library.sources = [migrated]
                library.selectedID = migrated.id
                try library.save(at: libraryURL)
            }
            #if os(macOS)
            if let path = UserDefaults.standard.string(forKey: "learningProject") {
                legacyState = LegacyDesktopState.read(directory: LegacyDesktopState.directory, port: UserDefaults.standard.integer(forKey: "readerPort:" + path))
                if library.sources.isEmpty, FileManager.default.fileExists(atPath: path) {
                    let source = CourseSource.local(URL(fileURLWithPath: path), configuration: .standard)
                    library.sources = [source]
                    library.selectedID = source.id
                    try library.save(at: libraryURL)
                }
            }
            #endif
            if let source = selected { await select(source) }
        } catch {
            #if os(iOS)
            started = false
            #endif
            issue = error.localizedDescription
            status = "准备失败，请重试"
        }
    }

    #if os(iOS)
    func installedCourses() throws -> [CourseSource] {
        try library.sources.isEmpty ? CourseLibrary.read(at: libraryURL).sources : library.sources
    }
    #endif

    #if DEBUG
    @discardableResult
    func debugAddLocalCourse(at url: URL) throws -> CourseSource {
        let source = CourseSource.local(url, configuration: .standard)
        if let index = library.sources.firstIndex(where: { $0.id == source.id }) {
            library.sources[index] = source
        } else {
            library.sources.append(source)
        }
        library.selectedID = source.id
        try library.save(at: libraryURL)
        return source
    }
    #endif

    func signIn(clientID: String, web: Bool = false, onChallenge: @escaping (DeviceChallenge) -> Void) async throws {
        guard !authenticating, !syncing else { return }
        authenticating = true
        defer { authenticating = false }
        let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        var credential = web
            ? try await signInWithBrowser(clientID: id)
            : try await signInWithDeviceFlow(clientID: id, onChallenge: onChallenge)
        credential.login = try await client.login(token: credential.accessToken)
        try Credentials.save(credential)
        authorized = true
        account = credential.login ?? ""
    }

    private func signInWithBrowser(clientID: String) async throws -> GitHubCredential {
        let redirect = GitHubOAuthConfig.redirectURI
        let exchange = GitHubOAuthConfig.exchangeURL
        let secret = GitHubOAuthConfig.devSecret
        guard !clientID.isEmpty, !redirect.isEmpty, !exchange.isEmpty || !secret.isEmpty else {
            throw AuthorizationError.invalidClient
        }
        let pkce = GitHubOAuth.PKCE()
        let state = UUID().uuidString
        let url = try oauth.authorizationURL(clientID: clientID, redirectURI: redirect, state: state, pkce: pkce)
        defer { browser.cancel() }
        guard let callback = try await browser.open(url: url, callbackScheme: "zhixu") else {
            throw AuthorizationError.declined
        }
        let code = try oauth.callbackCode(from: callback, expectedState: state)
        UserDefaults.standard.set(clientID, forKey: "githubClientID")
        return try await oauth.exchange(
            code: code,
            clientID: clientID,
            redirectURI: redirect,
            verifier: pkce.verifier,
            clientSecret: secret.isEmpty ? nil : secret,
            serviceURL: exchange.isEmpty ? nil : URL(string: exchange)
        )
    }

    private func signInWithDeviceFlow(clientID: String, onChallenge: @escaping (DeviceChallenge) -> Void) async throws -> GitHubCredential {
        let challenge = try await authorization.begin(clientID: clientID)
        UserDefaults.standard.set(clientID, forKey: "githubClientID")
        onChallenge(challenge)
        defer { browser.cancel() }
        return try await authorization.authorize(challenge: challenge, clientID: clientID)
    }

    /// Opens GitHub's device verification page inside the app so the user never leaves 知序.
    func openVerificationPage(_ challenge: DeviceChallenge) {
        browser.cancel()
        var components = URLComponents(url: challenge.verification_uri, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "user_code", value: challenge.user_code)]
        let url = components?.url ?? challenge.verification_uri
        Task { try? await browser.open(url: url, callbackScheme: nil) }
    }

    func signOut() {
        #if os(iOS)
        syncPresentation=nil
        #endif
        lastSyncFailure = nil
        operation?.cancel()
        generation = UUID()
        syncing = false
        do {
            try Credentials.save(nil)
            authorized = false
            account = ""
            status = "已退出登录，离线内容保留"
        } catch { issue = error.localizedDescription }
    }

    func select(_ source: CourseSource) async {
        #if os(iOS)
        syncPresentation=nil
        #endif
        lastSyncFailure = nil
        operation?.cancel()
        generation = UUID()
        let ticket = generation
        snapshot = nil
        syncing = false
        deactivateLocal()
        do {
            if source.localPath != nil { _ = try activateLocal(source) }
            library.selectedID = source.id
            try library.save(at: libraryURL)
            if source.localPath == nil {
                let store = SnapshotStore(directory: sourceDirectory(source))
                let prepared = try await BackgroundWork.run {
                    let base=try store.current()
                    return try base.map{try CourseWorkspace(directory:store.directory.appendingPathComponent("workspace")).snapshot(base:$0,configuration:source.configuration)}
                }
                guard generation == ticket else { return }
                snapshot = prepared
            }
            #if os(macOS)
            if let root = activeLocalURL, source.localPath != nil {
                let store = SnapshotStore(directory: sourceDirectory(source))
                let cached = try await BackgroundWork.run {
                    store.cachedLocal(root: root, configuration: source.configuration)
                }
                guard generation == ticket else { return }
                if snapshot == nil { snapshot = cached }
            }
            #endif
            status = snapshot == nil ? "正在准备课程…" : "离线内容已就绪"
            #if os(iOS)
            if snapshot == nil || !source.isPrivate || authorized {sync(automatic:snapshot != nil)}
            #else
            sync()
            #endif
        } catch {
            guard generation == ticket else { return }
            issue = error.localizedDescription
            status = "无法读取课程"
        }
    }

    func refreshSelected() async {
        guard let source = selected else { return }
        if source.localPath != nil {
            await select(source)
            return
        }
        sync(automatic: false, presentsProgress: true)
        await operation?.value
    }

    func sync(automatic: Bool = false, presentsProgress: Bool? = nil) {
        guard let source = selected, !syncing, !authenticating, !workflowRunning else { return }
        if automatic && Date().timeIntervalSince(lastAttempt) < 60 { return }
        lastAttempt = Date()
        syncing = true
        lastSyncFailure = nil
        let ticket = generation
        #if os(iOS)
        let presents=presentsProgress ?? !automatic
        let progressID=syncPresentation?.id ?? UUID()
        var presented=source.localPath==nil && presents
        if presented{syncPresentation = .init(id:progressID,course:source.title,phase:.checking)}
        #endif
        operation = Task {
            defer { if generation == ticket { syncing = false } }
            do {
                let prepared: CourseSnapshot
                let store = SnapshotStore(directory: sourceDirectory(source))
                if source.localPath != nil {
                    status = "正在读取本地课程…"
                    if activeLocalURL == nil { _ = try activateLocal(source) }
                    guard let root = activeLocalURL else { throw ReaderError.invalidPath }
                    try CourseLocalAccess.ensureAvailable(root)
                    prepared = try await BackgroundWork.run {
                        try store.openLocal(root: root, configuration: source.configuration)
                    }
                } else if let repository = source.repository {
                    status = "正在检查课程更新…"
                    let token = try await accessToken(required: source.isPrivate)
                    let revision = try await client.latestCommit(repository: repository, branch: source.branch, token: token)
                    try Task.checkCancellation()
                    guard generation == ticket else { return }
                    if revision == snapshot?.revision {
                        lastSyncFailure = nil
                        status = "已是最新（" + Date().formatted(date: .omitted, time: .shortened) + "）"
                        #if os(iOS)
                        if syncPresentation?.id==progressID{syncPresentation?.phase = .completed;syncPresentation?.upToDate=true;syncPresentation?.detail="课程已是最新，可继续离线阅读。"}
                        #endif
                        return
                    }
                    status = "正在下载课程…"
                    #if os(iOS)
                    if presents {
                        presented=true
                        syncPresentation = .init(id:progressID,course:source.title,phase:.downloading)
                    }
                    #endif
                    let archive = try await client.download(revision: revision, repository: repository, token: token)
                    defer { try? FileManager.default.removeItem(at: archive) }
                    try Task.checkCancellation()
                    guard generation == ticket else { return }
                    status = "正在生成目录与知识关联…"
                    #if os(iOS)
                    if syncPresentation?.id==progressID{syncPresentation?.phase = .indexing}
                    #endif
                    prepared = try await BackgroundWork.run {
                        let base=try store.install(archive: archive, revision: revision, configuration: source.configuration)
                        return try CourseWorkspace(directory:store.directory.appendingPathComponent("workspace")).snapshot(base:base,configuration:source.configuration)
                    }
                } else { throw ReaderError.invalidRepository }
                try Task.checkCancellation()
                guard generation == ticket, library.selectedID == source.id else { return }
                snapshot = prepared
                if let index = library.sources.firstIndex(where: { $0.id == source.id }) { library.sources[index].title = prepared.course.manifest.title }
                try library.save(at: libraryURL)
                lastSyncFailure = nil
                status = "已同步（" + Date().formatted(date: .omitted, time: .shortened) + "）"
                #if os(iOS)
                if syncPresentation?.id==progressID{syncPresentation?.phase = .completed;syncPresentation?.detail="更新完成，课程和本地文件已就绪。"}
                #endif
            } catch is CancellationError { }
            catch {
                guard generation == ticket else { return }
                status = snapshot == nil ? "下载未完成" : "同步未完成，离线内容保留"
                lastSyncFailure = error.localizedDescription
                #if os(iOS)
                if syncPresentation?.id==progressID{let failedPhase=syncPresentation?.phase;syncPresentation?.failureStage=failedPhase;syncPresentation?.phase = .failed;syncPresentation?.detail=error.localizedDescription+(snapshot==nil ? "":"\n已下载的离线内容仍可阅读。")}
                else if !presented && !automatic{issue=error.localizedDescription}
                #else
                if !automatic {issue=error.localizedDescription}
                #endif
            }
        }
    }

    func preview(repository value: String, branch: String, root: String, markdown: Bool, excluding: [String]) async {
        guard !preparing else { return }
        preparing = true
        defer { preparing = false }
        do {
            let repository = try Repository(value)
            let metadata: GitHubClient.Metadata
            do { metadata = try await client.metadata(repository: repository) }
            catch {
                switch error {
                case ReaderError.authorization, ReaderError.unavailable(404):
                    let token = try await accessToken(required: true)
                    metadata = try await client.metadata(repository: repository, token: token)
                default: throw error
                }
            }
            let selectedBranch = branch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? metadata.default_branch : branch.trimmingCharacters(in: .whitespacesAndNewlines)
            let configuration = ImportConfiguration(root: root.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")), markdown: markdown, excluding: excluding)
            let source = CourseSource.remote(repository: try Repository(metadata.full_name), repositoryID: metadata.id, branch: selectedBranch, configuration: configuration, isPrivate: metadata.private)
            let token = try await accessToken(required: metadata.private)
            let revision = try await client.latestCommit(repository: repository, branch: selectedBranch, token: token)
            let archive = try await client.download(revision: revision, repository: repository, token: token)
            defer { try? FileManager.default.removeItem(at: archive) }
            let staging = FileManager.default.temporaryDirectory.appendingPathComponent("course-preview-" + UUID().uuidString)
            var retained = false
            defer { if !retained { try? FileManager.default.removeItem(at: staging) } }
            let prepared = try await BackgroundWork.run { try SnapshotStore(directory: staging).install(archive: archive, revision: revision, configuration: configuration) }
            if Task.isCancelled { try? FileManager.default.removeItem(at: staging); return }
            draft = .init(source: source, snapshot: prepared, staging: staging)
            retained = true
        } catch is CancellationError { }
        catch { issue = error.localizedDescription }
    }

    func previewLocal(_ url: URL, markdown: Bool, excluding: [String]) async {
        guard !preparing else { return }
        preparing = true
        defer { preparing = false }
        do {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            try CourseLocalAccess.ensureAvailable(url)
            let bookmark = try? CourseBookmark.make(for: url)
            let source = CourseSource.local(url, configuration: .init(root: "", markdown: markdown, excluding: excluding), bookmark: bookmark)
            let staging = FileManager.default.temporaryDirectory.appendingPathComponent("course-preview-" + UUID().uuidString)
            var retained = false
            defer { if !retained { try? FileManager.default.removeItem(at: staging) } }
            let prepared = try await BackgroundWork.run { try SnapshotStore(directory: staging).openLocal(root: url, configuration: source.configuration) }
            if Task.isCancelled { try? FileManager.default.removeItem(at: staging); return }
            draft = .init(source: source, snapshot: prepared, staging: staging)
            retained = true
        } catch is CancellationError { }
        catch { issue = error.localizedDescription }
    }

    @discardableResult
    func acceptDraft(selectAfterImport: Bool = true) async -> CourseSource? {
        guard let draft else { return nil }
        do {
            var source = draft.source
            source.title = draft.snapshot.course.manifest.title
            let destination = sourceDirectory(source)
            if source.localPath == nil && !FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: draft.staging, to: destination)
            }
            var updated = library
            if let index = updated.sources.firstIndex(where: { $0.id == source.id }) { updated.sources[index] = source }
            else { updated.sources.append(source) }
            try updated.save(at: libraryURL)
            library = updated
            discardDraft()
            if selectAfterImport { await select(source) }
            return source
        } catch {
            issue = error.localizedDescription
            return nil
        }
    }

    func discardDraft() {
        if let draft { try? FileManager.default.removeItem(at: draft.staging) }
        draft = nil
    }

    func remove(_ source: CourseSource) async {
        guard !syncing else { return }
        do {
            let updated = library.sources.filter { $0.id != source.id }
            let removingSelected = library.selectedID == source.id
            if removingSelected { deactivateLocal() }
            library.sources = updated
            if removingSelected { generation = UUID(); operation?.cancel(); snapshot = nil; library.selectedID = nil }
            try library.save(at: libraryURL)
            let path = sourceDirectory(source)
            if FileManager.default.fileExists(atPath: path.path) { try FileManager.default.removeItem(at: path) }
            if removingSelected, let next = updated.first { await select(next) }
            else if updated.isEmpty { status = "添加课程，开始学习" }
        } catch { issue = error.localizedDescription }
    }

    #if os(macOS)
    func runWorkflow() async {
        guard selected?.localPath != nil, let snapshot, let workflow = snapshot.course.manifest.workflow, !workflowRunning, !syncing, !authenticating else { return }
        workflowRunning = true
        defer { workflowRunning = false }
        workflowLog = nil
        do { try await LocalWorkflow.run(workflow, root: snapshot.course.root) { [weak self] in self?.workflowLog = $0 } }
        catch { workflowLog = error.localizedDescription }
    }
    #endif

    func agentSnapshot(courseID:String) async throws->CourseSnapshot {
        guard let source=library.sources.first(where:{$0.id==courseID}) else{throw ReaderError.course("课程不存在，请先列出课程")}
        if selected?.id==courseID,let snapshot{return snapshot}
        let store=SnapshotStore(directory:sourceDirectory(source))
        if let path=source.localPath {
            let resolved=try source.localBookmark.map{try CourseBookmark.resolve($0).url} ?? URL(fileURLWithPath:path)
            let access=resolved.startAccessingSecurityScopedResource();defer{if access{resolved.stopAccessingSecurityScopedResource()}}
            try CourseLocalAccess.ensureAvailable(resolved)
            return try store.openLocal(root:resolved,configuration:source.configuration)
        }
        guard let snapshot=try await BackgroundWork.run({try store.current()}) else{throw ReaderError.course("课程尚未缓存，请先在目录中同步该课程")}
        return try await BackgroundWork.run{try CourseWorkspace(directory:store.directory.appendingPathComponent("workspace")).snapshot(base:snapshot,configuration:source.configuration)}
    }
    #if os(iOS)
    func refreshStoredCourse(_ source: CourseSource) async throws -> (CourseSnapshot, Bool) {
        guard let repository = source.repository else { throw ReaderError.invalidRepository }
        let token = try await accessToken(required: source.isPrivate)
        let revision = try await client.latestCommit(repository: repository, branch: source.branch, token: token)
        let store = SnapshotStore(directory: sourceDirectory(source))
        if let current = try await BackgroundWork.run({ try store.current() }), current.revision == revision {
            return (try await agentSnapshot(courseID: source.id), false)
        }
        let archive = try await client.download(revision: revision, repository: repository, token: token)
        defer { try? FileManager.default.removeItem(at: archive) }
        try Task.checkCancellation()
        let prepared = try await BackgroundWork.run {
            let base = try store.install(archive: archive, revision: revision, configuration: source.configuration)
            return try CourseWorkspace(directory: store.directory.appendingPathComponent("workspace")).snapshot(base: base, configuration: source.configuration)
        }
        if selected?.id == source.id, !syncing { snapshot = prepared }
        return (prepared, true)
    }

    #endif

    func replaceLocalSnapshot(_ prepared:CourseSnapshot,source:CourseSource) {
        guard selected?.id==source.id else{return}
        operation?.cancel();generation=UUID();syncing=false
        #if os(iOS)
        syncPresentation=nil
        #endif
        snapshot=prepared;status="本地内容已保存"
    }

    func sourceDirectory(_ source: CourseSource) -> URL { directory.appendingPathComponent("courses/" + source.id) }

    private func activateLocal(_ source: CourseSource) throws -> URL? {
        deactivateLocal()
        if let data = source.localBookmark {
            let resolved = try CourseBookmark.resolve(data)
            let scoped = resolved.url.startAccessingSecurityScopedResource()
            activeLocalURL = resolved.url
            activeLocalScoped = scoped
            if resolved.isStale, let index = library.sources.firstIndex(where: { $0.id == source.id }) {
                library.sources[index].localBookmark = try? CourseBookmark.make(for: resolved.url)
                try? library.save(at: libraryURL)
            }
            return resolved.url
        }
        if let path = source.localPath {
            let url = URL(fileURLWithPath: path)
            let scoped = url.startAccessingSecurityScopedResource()
            activeLocalURL = url
            activeLocalScoped = scoped
            return url
        }
        return nil
    }

    private func deactivateLocal() {
        if activeLocalScoped { activeLocalURL?.stopAccessingSecurityScopedResource() }
        activeLocalURL = nil
        activeLocalScoped = false
    }

    func githubAccessToken() async throws -> String {
        guard let token = try await accessToken(required: true) else { throw ReaderError.authorization }
        return token
    }

    private func accessToken(required: Bool) async throws -> String? {
        guard required else { return nil }
        guard let credential = try Credentials.read() else { throw ReaderError.authorization }
        if let expiresAt = credential.expiresAt, expiresAt.timeIntervalSinceNow < 60 {
            #if os(iOS)
            if let credentialRefresh { return try await credentialRefresh.value }
            let task = Task {
                let renewed = try await authorization.refresh(credential)
                guard try Credentials.read()?.accessToken == credential.accessToken else { throw ReaderError.authorization }
                try Credentials.save(renewed)
                return renewed.accessToken
            }
            credentialRefresh = task
            defer { credentialRefresh = nil }
            return try await task.value
            #else
            let renewed = try await authorization.refresh(credential)
            try Credentials.save(renewed)
            return renewed.accessToken
            #endif
        }
        return credential.accessToken
    }
}

struct CourseDraft: Identifiable {
    let id = UUID()
    let source: CourseSource
    let snapshot: CourseSnapshot
    let staging: URL
}
