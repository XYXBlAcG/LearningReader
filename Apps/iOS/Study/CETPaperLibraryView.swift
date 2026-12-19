import SwiftUI
import AICore
import LearningCore

/// Downloads a CET past paper from the public catalog, parses the paper and
/// answer PDFs, and imports the result into the selected English course.
struct CETPaperLibraryView: View {
    let source: CourseSource
    var onSaved: ((EnglishPaper) -> Void)? = nil

    @EnvironmentObject private var model: ReaderModel
    @EnvironmentObject private var toast: ToastCenter
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var relay = AssistantRelayClient.shared
    @AppStorage("cetAutoImportRelay") private var autoImportRelay = false
    @AppStorage("cetLibrarySource") private var librarySourceRaw = LibrarySource.privateCatalog.rawValue
    @AppStorage("cetPrivateRepository") private var privateRepositorySlug = CETPrivateRepository.defaultSlug
    @AppStorage("cetPrivateBranch") private var privateBranch = CETPrivateRepository.defaultBranch

    @State private var catalog: CETPaperCatalog?
    @State private var band = "cet4"
    @State private var busyID: String?
    @State private var status = ""
    @State private var issue: String?
    @State private var preview: Preview?
    @State private var attempt: Attempt?
    @State private var saving = false
    @State private var saveIssue: String?
    @State private var privateCatalog: CETConvertedCatalog?
    @State private var privateCatalogIssue: String?
    @State private var privateLoading = false
    @State private var convertedPreview: ConvertedPreview?
    @State private var repositoryEditor = false
    @State private var repositoryDraft = ""
    @State private var branchDraft = ""
    @State private var showGitHubLogin = false

    private enum LibrarySource: String, CaseIterable, Identifiable {
        case publicCatalog
        case privateCatalog

        var id: String { rawValue }

        var title: String {
            switch self {
            case .publicCatalog: return "公开题库"
            case .privateCatalog: return "我的题库"
            }
        }
    }

    private var librarySource: LibrarySource {
        LibrarySource(rawValue: librarySourceRaw) ?? .publicCatalog
    }

    private struct Preview: Identifiable {
        let id = UUID()
        let output: CETPaperParser.Output
        let resultID: UUID?
    }

    private struct ConvertedPreview: Identifiable {
        let id = UUID()
        let paper: EnglishPaper
        let paperID: String
        let questionCount: Int?
        let objectiveCount: Int?
        let answerCount: Int?
        let audioPath: String?
        let audioRepository: String?
        let audioBranch: String?
        let audioIdentity: String?
        let warnings: [String]
    }

    private struct Attempt {
        let session: CETPaperCatalog.Session
        let set: CETPaperCatalog.PaperSet
        let setName: String
    }

    var body: some View {
        NavigationStack {
            List {
                Section("题库") {
                    Picker("题库", selection: $librarySourceRaw) {
                        ForEach(LibrarySource.allCases) { source in
                            Text(source.title).tag(source.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("级别") {
                    Picker("级别", selection: $band) {
                        Text("四级").tag("cet4")
                        Text("六级").tag("cet6")
                    }
                    .pickerStyle(.segmented)
                }

                if relay.isConfigured {
                    Section("Mac 接力") {
                        if relayResults.isEmpty {
                            Text("没有待确认的真题。").font(.caption).foregroundStyle(.secondary)
                        } else {
                            ForEach(relayResults) { result in
                                relayRow(result)
                            }
                        }
                        Toggle("自动导入 Mac 准备的真题", isOn: $autoImportRelay)
                            .font(.callout)
                    }
                }

                if librarySource == .publicCatalog {
                    publicCatalogContent
                } else {
                    privateCatalogContent
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppTheme.pageBackground)
            .navigationTitle("四六级真题库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    PanelCloseButton(label: "关闭") { dismiss() }
                }
            }
            .overlay(alignment: .top) { busyBanner }
            .sheet(item: $preview) { preview in
                previewSheet(preview)
            }
            .sheet(item: $convertedPreview) { preview in
                convertedPreviewSheet(preview)
            }
            .sheet(isPresented: $showGitHubLogin) {
                ConnectionView(model: model)
            }
            .alert("无法自动导入", isPresented: issueAlert) {
                if attempt != nil {
                    Button("让 Mac 准备") {
                        if let attempt { sendToMac(attempt) }
                    }
                }
                Button("关闭", role: .cancel) { issue = nil; attempt = nil }
            } message: {
                Text(issue ?? "")
            }
            .alert("题库仓库", isPresented: $repositoryEditor) {
                TextField("owner/repo", text: $repositoryDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("分支", text: $branchDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("保存") { saveRepository() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("私有题库需要 GitHub 登录；仓库格式为 owner/repo。")
            }
            .task {
                loadCatalog()
                if librarySource == .privateCatalog { loadPrivateCatalog() }
                await relay.poll()
                if autoImportRelay { autoImportFirstResult() }
            }
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(8))
                    if Task.isCancelled { break }
                    await relay.poll()
                }
            }
            .onReceive(relay.$unreadResults) { _ in
                if autoImportRelay { autoImportFirstResult() }
            }
            .onChange(of: autoImportRelay) { _, _ in
                autoImportFirstResult()
            }
            .onChange(of: librarySourceRaw) { _, value in
                if LibrarySource(rawValue: value) == .privateCatalog {
                    loadPrivateCatalog()
                }
            }
            .onChange(of: model.authorized) { _, authorized in
                if authorized, librarySource == .privateCatalog {
                    loadPrivateCatalog(refresh: true)
                }
            }
        }
        .tint(AppTheme.primaryFill)
    }

    @ViewBuilder
    private var publicCatalogContent: some View {
        if let catalog {
            let sessions = orderedSessions(catalog)
            if sessions.isEmpty {
                ContentUnavailableView("这个级别暂时没有真题", systemImage: "graduationcap")
            } else {
                ForEach(sessions) { session in
                    Section(session.title) {
                        ForEach(session.sets) { set in
                            row(session, set)
                        }
                    }
                }
            }
        } else if issue == nil {
            Section {
                ProgressView("正在读取真题目录")
                    .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private var privateCatalogContent: some View {
        if !model.authorized {
            Section("我的题库") {
                VStack(spacing: 12) {
                    Text("我的题库保存在你的私有 GitHub 仓库里，登录后即可读取。")
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                    Button("登录 GitHub") { showGitHubLogin = true }
                        .buttonStyle(SecondaryTextButtonStyle())
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 6)
            }
        } else if privateLoading && privateCatalog == nil {
            Section {
                ProgressView("正在读取我的题库")
                    .frame(maxWidth: .infinity)
            }
        } else if let privateCatalog {
            let sessions = orderedPrivateSessions(privateCatalog)
            if sessions.isEmpty {
                ContentUnavailableView("我的题库还没有试卷", systemImage: "tray",
                                       description: Text("转换完成后会出现在这里。"))
            } else {
                ForEach(sessions) { session in
                    Section(session.title) {
                        ForEach(session.papers) { paper in
                            privateRow(paper)
                        }
                    }
                }
            }
        } else if let privateCatalogIssue {
            Section("我的题库") {
                VStack(spacing: 12) {
                    Text(privateCatalogIssue)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                    Button("重试") { loadPrivateCatalog(refresh: true) }
                        .buttonStyle(CompactPrimaryButtonStyle())
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 6)
            }
        }

        if model.authorized {
            if let privateCatalogIssue, privateCatalog != nil {
                Section("刷新失败") {
                    Text(privateCatalogIssue).font(.caption).foregroundStyle(AppTheme.dangerText)
                }
            }
            Section("题库仓库") {
                LabeledContent("仓库", value: "\(privateRepositorySlug):\(privateBranch)")
                Button("修改题库仓库") {
                    repositoryDraft = privateRepositorySlug
                    branchDraft = privateBranch
                    repositoryEditor = true
                }
                Button("刷新我的题库") { loadPrivateCatalog(refresh: true) }
                    .disabled(privateLoading)
            }
        }
    }

    private var issueAlert: Binding<Bool> {
        Binding(
            get: { issue != nil && preview == nil },
            set: { if !$0 { issue = nil; attempt = nil } }
        )
    }

    @ViewBuilder
    private var busyBanner: some View {
        if busyID != nil {
            HStack(spacing: 10) {
                ProgressView()
                Text(status.isEmpty ? "正在准备真题…" : status)
                    .font(.callout)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .padding(.top, 6)
            .allowsHitTesting(false)
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    private func row(_ session: CETPaperCatalog.Session, _ set: CETPaperCatalog.PaperSet) -> some View {
        HStack(spacing: 12) {
            Button {
                prepare(session, set)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(set.title)
                    HStack(spacing: 8) {
                        badge(set.answerSummaryPath != nil ? "答案速查" : (set.answerPath != nil ? "含答案" : "无答案"),
                              good: set.answerSummaryPath != nil || set.answerPath != nil)
                        badge(set.audioPath != nil ? "含听力" : "无听力", good: set.audioPath != nil)
                    }
                    .font(.caption)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if relay.isConfigured {
                Button {
                    handOff(session, set)
                } label: {
                    Image(systemName: "desktopcomputer")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("让 Mac 准备这份真题")
            }
        }
        .disabled(busyID != nil || saving)
    }

    private func handOff(_ session: CETPaperCatalog.Session, _ set: CETPaperCatalog.PaperSet) {
        let setName = set.title.split(separator: " ").last.map(String.init) ?? "真题"
        sendToMac(Attempt(session: session, set: set, setName: setName))
    }

    private func badge(_ text: String, good: Bool) -> some View {
        Text(text)
            .foregroundStyle(good ? Color.secondary : AppTheme.warningText)
    }

    private func privateRow(_ paper: CETConvertedCatalog.Paper) -> some View {
        Button {
            preparePrivate(paper)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(paper.title)
                HStack(spacing: 8) {
                    badge("\(paper.questionCount ?? 0) 题", good: (paper.questionCount ?? 0) > 0)
                    badge("答案 \(paper.answerCount ?? 0) / 55", good: (paper.answerCount ?? 0) >= 55)
                    badge(paper.hasAudioContent ? "含听力" : "无听力", good: paper.hasAudioContent)
                    if !paper.notes.isEmpty {
                        badge("\(paper.notes.count) 条提示", good: false)
                    }
                }
                .font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busyID != nil || saving)
    }

    private func convertedPreviewSheet(_ preview: ConvertedPreview) -> some View {
        NavigationStack {
            List {
                Section("解析结果") {
                    Button {
                        savePrivate(preview)
                    } label: {
                        if saving { ProgressView() }
                        else { Label("导入到 \(source.title)", systemImage: "square.and.arrow.down") }
                    }
                    .disabled(saving)
                    LabeledContent("试卷", value: preview.paper.title)
                    LabeledContent("题目", value: "\(preview.paper.sections.reduce(0) { $0 + $1.items.count }) 题")
                    if let count = preview.answerCount {
                        LabeledContent("客观题答案", value: "\(count) / 55")
                    }
                    LabeledContent("题组", value: "\(preview.paper.sections.count)")
                    LabeledContent("听力", value: preview.audioPath == nil ? "没有绑定音频" : "导入后下载音频")
                    ForEach(preview.paper.sections) { section in
                        HStack {
                            Text(section.title)
                            Spacer()
                            Text("\(section.items.count) 题")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if !preview.warnings.isEmpty {
                    Section("转换提示") {
                        ForEach(Array(preview.warnings.enumerated()), id: \.offset) { _, warning in
                            Text(warning).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppTheme.pageBackground)
            .navigationTitle("解析结果")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    PanelCloseButton(label: "关闭") { self.convertedPreview = nil }
                }
            }
            .alert("导入失败", isPresented: Binding(
                get: { saveIssue != nil },
                set: { if !$0 { saveIssue = nil } }
            )) {
                Button("好", role: .cancel) { saveIssue = nil }
            } message: {
                Text(saveIssue ?? "")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func previewSection(_ preview: Preview) -> some View {
        Section("解析结果") {
            Button {
                save(preview)
            } label: {
                if saving { ProgressView() }
                else { Label("导入到 \(source.title)", systemImage: "square.and.arrow.down") }
            }
            .disabled(saving)
            LabeledContent("试卷", value: preview.output.paper.title)
            LabeledContent("客观题答案", value: "\(preview.output.answerCount) / 55")
            LabeledContent("题组", value: "\(preview.output.paper.sections.count)")
            LabeledContent("听力", value: preview.output.audioURL == nil ? "没有公开音频" : "音频已下载")
            ForEach(preview.output.paper.sections) { section in
                HStack {
                    Text(section.title)
                    Spacer()
                    Text("\(section.items.count) 题")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !preview.output.warnings.isEmpty {
                ForEach(Array(preview.output.warnings.enumerated()), id: \.offset) { _, warning in
                    Text(warning).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func previewSheet(_ preview: Preview) -> some View {
        NavigationStack {
            List {
                previewSection(preview)
            }
            .scrollContentBackground(.hidden)
            .background(AppTheme.pageBackground)
            .navigationTitle("解析结果")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    PanelCloseButton(label: "关闭") { self.preview = nil }
                }
            }
            .alert("导入失败", isPresented: Binding(
                get: { saveIssue != nil },
                set: { if !$0 { saveIssue = nil } }
            )) {
                Button("好", role: .cancel) { saveIssue = nil }
            } message: {
                Text(saveIssue ?? "")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var relayResults: [AssistantRelayResult] {
        relay.unreadResults.filter {
            AssistantRelayClient.resultMode($0) == "cet-import" || $0.artifacts?["paper"] != nil
        }
    }

    private func relayRow(_ result: AssistantRelayResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(result.title ?? "Mac 准备的真题")
            if let summary = result.summary {
                Text(summary).font(.caption).foregroundStyle(.secondary)
            }
            if result.status == .failed {
                Text(result.error ?? "Mac 未能准备这份真题。")
                    .font(.caption).foregroundStyle(AppTheme.dangerText)
            } else {
                Button("解析并导入", systemImage: "square.and.arrow.down") {
                    importRelay(result)
                }
                .disabled(busyID != nil || saving)
                Text("确认后才会写入当前课程。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func autoImportFirstResult() {
        guard autoImportRelay, busyID == nil, preview == nil, !saving,
              let result = relayResults.first(where: { $0.status == .done }) else { return }
        importRelay(result)
    }

    private func importRelay(_ result: AssistantRelayResult) {
        guard busyID == nil, !saving else { return }
        guard let payload = result.payload,
              let root = relay.rootURL,
              let paperName = result.artifacts?["paper"],
              let paperURL = relay.artifactURL(for: result, name: paperName) else {
            issue = "Mac 结果缺少试卷文件，请让它重新准备。"
            return
        }
        let answerURL = result.artifacts?["answer"].flatMap { relay.artifactURL(for: result, name: $0) }
        let audioURL = result.artifacts?["audio"].flatMap { relay.artifactURL(for: result, name: $0) }
        let band = EnglishPaper.Exam.Band(rawValue: payload["band"] ?? "") ?? .cet4
        let year = Int(payload["year"] ?? "") ?? 0
        let month = Int(payload["month"] ?? "") ?? 0
        let set = payload["set"] ?? "真题"
        let id = payload["paperID"] ?? "cet-\(year)-\(month)-relay"
        busyID = result.taskID.uuidString
        status = "读取 Mac 准备的真题…"
        issue = nil
        preview = nil
        Task {
            do {
                let output = try await BackgroundWork.run {
                    let scoped = root.startAccessingSecurityScopedResource()
                    defer { if scoped { root.stopAccessingSecurityScopedResource() } }
                    let input = CETPaperParser.Input(
                        paperPDF: paperURL, answerPDF: answerURL, audioURL: audioURL,
                        band: band, year: year, month: month, set: set, id: id
                    )
                    return try CETPaperParser.parse(input)
                }
                preview = Preview(output: output, resultID: result.taskID)
                busyID = nil
                status = ""
            } catch {
                busyID = nil
                status = ""
                issue = error.localizedDescription
            }
        }
    }

    private func loadCatalog() {
        guard catalog == nil else { return }
        do {
            catalog = try CETPaperCatalog.bundled()
        } catch {
            issue = error.localizedDescription
        }
    }

    private func orderedSessions(_ catalog: CETPaperCatalog) -> [CETPaperCatalog.Session] {
        catalog.sessions
            .filter { $0.band.rawValue == band }
            .sorted { left, right in
                if left.year != right.year { return left.year > right.year }
                if left.month != right.month { return left.month > right.month }
                return left.band.rawValue < right.band.rawValue
            }
    }

    private func orderedPrivateSessions(_ catalog: CETConvertedCatalog) -> [CETConvertedCatalog.Session] {
        catalog.sessions.filter { $0.band.rawValue == band }
    }

    private func loadPrivateCatalog(refresh: Bool = false) {
        guard model.authorized, !privateLoading else { return }
        guard let repository = CETPrivateRepository(slug: privateRepositorySlug,
                                                    branch: privateBranch) else {
            privateCatalogIssue = CETPrivateCatalogError.invalidRepository.localizedDescription
            return
        }
        privateLoading = true
        privateCatalogIssue = nil
        Task {
            do {
                let token = try await model.githubAccessToken()
                let client = CETPrivateCatalogClient(token: token,
                                                     cacheDirectory: privateCacheDirectory())
                privateCatalog = try await client.catalog(repository: repository, refresh: refresh)
            } catch {
                privateCatalogIssue = privateError(error)
            }
            privateLoading = false
        }
    }

    private func preparePrivate(_ paper: CETConvertedCatalog.Paper) {
        guard busyID == nil, !saving else { return }
        guard let repository = CETPrivateRepository(slug: privateRepositorySlug,
                                                    branch: privateBranch) else {
            issue = CETPrivateCatalogError.invalidRepository.localizedDescription
            return
        }
        busyID = paper.id
        status = "读取我的题库…"
        issue = nil
        convertedPreview = nil
        Task {
            do {
                let token = try await model.githubAccessToken()
                let client = CETPrivateCatalogClient(token: token,
                                                     cacheDirectory: privateCacheDirectory())
                let markdown = try await client.paperMarkdown(paper, repository: repository)
                status = "解析试卷…"
                let decoded = try await BackgroundWork.run {
                    guard let decoded = try EnglishPaper.readForImport(markdown: markdown) else {
                        throw CETPrivateCatalogError.invalidCatalog("试卷 JSON 不是知序格式。")
                    }
                    return decoded
                }
                convertedPreview = ConvertedPreview(
                    paper: decoded,
                    paperID: paper.id,
                    questionCount: paper.questionCount,
                    objectiveCount: paper.objectiveCount,
                    answerCount: paper.answerCount,
                    audioPath: paper.hasAudioContent ? paper.audioPath : nil,
                    audioRepository: paper.hasAudioContent ? paper.resolvedAudioRepository : nil,
                    audioBranch: paper.hasAudioContent ? paper.resolvedAudioBranch : nil,
                    audioIdentity: paper.audioIdentity,
                    warnings: paper.notes
                )
                busyID = nil
                status = ""
            } catch {
                busyID = nil
                status = ""
                issue = privateError(error)
            }
        }
    }

    private func savePrivate(_ preview: ConvertedPreview) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                _ = try await EnglishPaperStore.save(preview.paper, source: source, model: model)
                if let audioPath = preview.audioPath {
                    do {
                        if let identity = preview.audioIdentity,
                           let sibling = privateCatalog?.papers.first(where: {
                               $0.id != preview.paperID && $0.audioIdentity == identity
                                   && $0.resolvedAudioBranch == (preview.audioBranch ?? "main")
                           }),
                           let shared = EnglishAudioLibrary.shared.localAudioURL(paperID: sibling.id) {
                            for entry in preview.paper.audioClips {
                                _ = try await Task.detached(priority: .userInitiated) {
                                    try EnglishAudioLibrary.shared.shareAudio(
                                        from: shared,
                                        paperID: preview.paper.id,
                                        clipID: entry.clip.id
                                    )
                                }.value
                            }
                        } else {
                            let directory = try audioDownloadDirectory()
                            let ext = (audioPath as NSString).pathExtension
                            let target = directory.appendingPathComponent(
                                "audio-\(safeFileComponent(preview.paperID)).\(ext.isEmpty ? "mp3" : ext)")
                            try await CETPaperDownloader().downloadAsset(
                                path: audioPath,
                                repository: preview.audioRepository ?? CETPaperCatalog.primaryRepository,
                                branch: preview.audioBranch ?? "main",
                                to: target,
                                name: "听力音频"
                            )
                            for entry in preview.paper.audioClips {
                                _ = try await Task.detached(priority: .userInitiated) {
                                    try EnglishAudioLibrary.shared.importAudio(
                                        from: target,
                                        paperID: preview.paper.id,
                                        clipID: entry.clip.id
                                    )
                                }.value
                            }
                        }
                    } catch {
                        toast.show("试卷已导入，音频下载失败：\(error.localizedDescription)")
                    }
                }
                toast.show("真题已导入")
                onSaved?(preview.paper)
                self.convertedPreview = nil
                dismiss()
            } catch {
                saveIssue = error.localizedDescription
            }
        }
    }

    private func saveRepository() {
        let slug = repositoryDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let branch = branchDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard CETPrivateRepository(slug: slug, branch: branch) != nil else {
            privateCatalogIssue = CETPrivateCatalogError.invalidRepository.localizedDescription
            return
        }
        privateRepositorySlug = slug
        privateBranch = branch
        privateCatalog = nil
        loadPrivateCatalog(refresh: true)
    }

    private func privateError(_ error: Error) -> String {
        if let reader = error as? ReaderError, case .authorization = reader {
            return "我的题库需要 GitHub 登录。请重新登录后再试。"
        }
        return error.localizedDescription
    }

    private func privateCacheDirectory() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("LearningReader/CETPrivate", isDirectory: true)
    }

    private func audioDownloadDirectory() throws -> URL {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                                  in: .userDomainMask).first else {
            throw CETPrivateCatalogError.invalidResponse("听力音频")
        }
        let directory = base.appendingPathComponent("LearningReader/CETAudio", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func safeFileComponent(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        return String(value.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" })
    }

    private func prepare(_ session: CETPaperCatalog.Session, _ set: CETPaperCatalog.PaperSet) {
        guard busyID == nil, !saving else { return }
        busyID = set.id
        status = "下载真题…"
        issue = nil
        preview = nil
        attempt = nil
        let setName = set.title.split(separator: " ").last.map(String.init) ?? "真题"
        Task {
            do {
                let directory = FileManager.default.temporaryDirectory
                    .appendingPathComponent("CETPapers", isDirectory: true)
                    .appendingPathComponent(set.id, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let downloaded = try await CETPaperDownloader().download(set, to: directory) { fraction, label in
                    Task { @MainActor in
                        status = fraction > 0 ? "\(label) \(Int(fraction * 100))%" : label
                    }
                }
                status = "解析试卷与答案…"
                let answerURL = downloaded.summaryAnswerURL ?? downloaded.answerURL
                let input = CETPaperParser.Input(
                    paperPDF: downloaded.paperURL,
                    answerPDF: answerURL,
                    audioURL: downloaded.audioURL,
                    band: session.band,
                    year: session.year,
                    month: session.month,
                    set: setName,
                    id: set.id
                )
                let output = try await BackgroundWork.run { try CETPaperParser.parse(input) }
                preview = Preview(output: output, resultID: nil)
                busyID = nil
                status = ""
            } catch {
                busyID = nil
                status = ""
                issue = error.localizedDescription
                attempt = Attempt(session: session, set: set, setName: setName)
            }
        }
    }

    private func sendToMac(_ attempt: Attempt) {
        do {
            _ = try AssistantRelayClient.shared.enqueueCETImport(
                band: attempt.session.band.rawValue,
                year: attempt.session.year,
                month: attempt.session.month,
                set: attempt.setName,
                paperPath: attempt.set.paperPath,
                answerPath: attempt.set.answerSummaryPath ?? attempt.set.answerPath,
                audioPath: attempt.set.audioPath,
                paperID: attempt.set.id
            )
            toast.show("已交给 Mac，完成后会出现在真题库里")
        } catch {
            toast.show(error.localizedDescription)
        }
    }

    private func save(_ preview: Preview) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                _ = try await EnglishPaperStore.save(preview.output.paper, source: source, model: model)
                if let audio = preview.output.audioURL {
                    do {
                        for entry in preview.output.paper.audioClips {
                            _ = try await Task.detached(priority: .userInitiated) {
                                try EnglishAudioLibrary.shared.importAudio(
                                    from: audio,
                                    paperID: preview.output.paper.id,
                                    clipID: entry.clip.id
                                )
                            }.value
                        }
                    } catch {
                        toast.show("试卷已导入，音频绑定失败：\(error.localizedDescription)")
                    }
                }
                toast.show("真题已导入")
                if let resultID = preview.resultID,
                   let result = relay.unreadResults.first(where: { $0.taskID == resultID }) {
                    relay.consume(result)
                }
                onSaved?(preview.output.paper)
                self.preview = nil
                dismiss()
            } catch {
                saveIssue = error.localizedDescription
            }
        }
    }
}
