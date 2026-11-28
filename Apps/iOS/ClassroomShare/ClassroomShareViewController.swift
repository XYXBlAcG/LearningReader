import SwiftUI
import UniformTypeIdentifiers
import UIKit

final class ClassroomShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        guard let context = extensionContext else { return }
        let screen = ClassroomShareView(incoming: ShareCapture(items: context.inputItems.compactMap { $0 as? NSExtensionItem })) { saved in
            if saved { context.completeRequest(returningItems: nil) }
            else { context.cancelRequest(withError: CocoaError(.userCancelled)) }
        }
        let host = UIHostingController(rootView: screen)
        addChild(host)
        view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)
    }
}

@MainActor
private final class ShareCapture: ObservableObject {
    private let items: [NSExtensionItem]
    private let staging = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let bookmarkKey = "classroomInboxFolder"
    private var folder: URL?
    @Published var notes = ""
    @Published var courseID: String?
    @Published private(set) var files: [ClassroomCaptureFile] = []
    @Published private(set) var courses: [ClassroomInboxCourse] = []
    @Published private(set) var connected = false
    @Published private(set) var loading = true
    @Published private(set) var saving = false
    @Published private(set) var issue: String?
    @Published private(set) var rejected: [String] = []
    @Published private(set) var quizFiles: [(name: String, data: Data)] = []

    init(items: [NSExtensionItem]) { self.items = items }

    deinit { try? FileManager.default.removeItem(at: staging) }

    var canSave: Bool {
        connected && !loading && !saving && (!quizFiles.isEmpty || !files.isEmpty || !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    func prepare() async {
        guard loading else { return }
        defer { loading = false }
        if let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) {
            var stale = false
            if let resolved = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale), !stale,
               let context = try? Self.access(resolved, operation: { try $0.readContext() }) {
                apply(context, from: resolved)
            }
        }
        var texts: [String] = []
        for item in items {
            let providers = item.attachments ?? []
            if providers.isEmpty, let text = item.attributedContentText?.string, !text.isEmpty { texts.append(text) }
            for provider in providers {
                guard !Task.isCancelled else { return }
                do {
                    let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
                    let markdown = types.first { $0.identifier == EnglishQuizShareInbox.markdownIdentifier }
                    let hintedKind = ClassroomCaptureKind(type: nil, filename: provider.suggestedName ?? "")
                    let candidate = markdown ?? types.first { ClassroomCaptureKind(type: $0, filename: "") != nil }
                        ?? types.first { ($0 == .data && hintedKind != nil) || $0 == .fileURL }
                    if let candidate, candidate == .fileURL {
                        guard files.count + quizFiles.count < 12 else { throw CocoaError(.fileReadTooLarge) }
                        let file = try await loadSharedURL(provider)
                        if !receiveQuiz(file) { files.append(file) }
                        continue
                    }
                    guard let type = candidate,
                          let kind = ClassroomCaptureKind(type: type, filename: provider.suggestedName ?? "") else {
                        throw CocoaError(.fileReadUnknown)
                    }
                    let isMarkdownFile = markdown != nil || ["md", "markdown"].contains(URL(fileURLWithPath: provider.suggestedName ?? "").pathExtension.lowercased())
                    if kind == .text, !isMarkdownFile, provider.canLoadObject(ofClass: NSString.self) {
                        let text = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                            provider.loadObject(ofClass: NSString.self) { item, error in
                                if let error { continuation.resume(throwing: error) }
                                else if let string = item as? NSString { continuation.resume(returning: String(string)) }
                                else { continuation.resume(throwing: CocoaError(.fileReadUnknown)) }
                            }
                        }
                        if !receiveQuiz(Data(text.utf8), name: provider.suggestedName ?? "课文复习.md") { texts.append(text) }
                    } else {
                        guard files.count + quizFiles.count < 12 else { throw CocoaError(.fileReadTooLarge) }
                        let file = try await loadFile(provider, type: type, kind: kind)
                        if !receiveQuiz(file) { files.append(file) }
                    }
                } catch {
                    rejected.append(provider.suggestedName ?? "无法读取的分享项目")
                }
            }
        }
        notes = texts.filter { !receiveQuiz(Data($0.utf8), name: "课文复习.md") }.joined(separator: "\n\n")
    }

    private func receiveQuiz(_ file: ClassroomCaptureFile) -> Bool {
        guard file.kind == .text, let data = try? EnglishQuizShareInbox.readFile(file.url) else { return false }
        return receiveQuiz(data, name: file.name)
    }

    private func receiveQuiz(_ data: Data, name: String) -> Bool {
        guard EnglishQuizShareInbox.matches(data) else { return false }
        if !quizFiles.contains(where: { $0.data == data }) {
            if quizFiles.count + files.count < 12 { quizFiles.append((name, data)) }
            else { rejected.append(name) }
        }
        return true
    }

    func connect(_ url: URL) {
        do {
            let context = try Self.access(url) { inbox in
                let context = try inbox.readContext()
                let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
                UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
                return context
            }
            apply(context, from: url)
            issue = nil
        } catch { issue = "请选择「我的 iPhone／iPad → 知序 → 课堂收件箱」。请先打开知序一次。" }
    }

    func save() async -> Bool {
        guard canSave, let folder else { return false }
        saving = true
        defer { saving = false }
        let course = courses.first { $0.id == courseID }
        let notes = notes
        let files = files
        let quizFiles = quizFiles
        do {
            try await Task.detached {
                try Self.access(folder) { inbox in
                    _ = try inbox.readContext()
                    if !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !files.isEmpty {
                        _ = try inbox.enqueue(course: course, notes: notes, files: files)
                    }
                    let quizzes = EnglishQuizShareInbox(root: inbox.root)
                    for file in quizFiles { try quizzes.enqueue(file.data, name: file.name) }
                }
            }.value
            return true
        } catch {
            issue = "无法存入课堂收件箱：" + error.localizedDescription
            return false
        }
    }

    private func apply(_ context: ClassroomInbox.Context, from url: URL) {
        folder = url
        connected = true
        courses = context.courses
        courseID = context.selected
    }

    nonisolated private static func access<Value>(_ url: URL, operation: (ClassroomInbox) throws -> Value) throws -> Value {
        guard url.lastPathComponent == ClassroomInbox.folderName, url.startAccessingSecurityScopedResource() else { throw CocoaError(.fileReadNoPermission) }
        defer { url.stopAccessingSecurityScopedResource() }
        var coordinatorError: NSError?
        var result: Result<Value, Error>?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordinatorError) { folder in
            result = Result { try operation(ClassroomInbox(root: folder)) }
        }
        if let coordinatorError { throw coordinatorError }
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        return try result.get()
    }

    private func loadFile(_ provider: NSItemProvider, type: UTType, kind: ClassroomCaptureKind) async throws -> ClassroomCaptureFile {
        let staging = staging
        let suggested = provider.suggestedName
        return try await withCheckedThrowingContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                do {
                    if let error { throw error }
                    guard let url else { throw CocoaError(.fileNoSuchFile) }
                    var name = URL(fileURLWithPath: suggested ?? url.lastPathComponent).lastPathComponent
                    if URL(fileURLWithPath: name).pathExtension.isEmpty, let ext = type.preferredFilenameExtension ?? (url.pathExtension.isEmpty ? nil : url.pathExtension) {
                        name += "." + ext
                    }
                    let folder = staging.appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let target = folder.appendingPathComponent(name)
                    try ClassroomCaptureFile(url: url, name: name, kind: kind).copy(to: target)
                    continuation.resume(returning: .init(url: target, name: name, kind: kind))
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    private func loadSharedURL(_ provider: NSItemProvider) async throws -> ClassroomCaptureFile {
        let staging = staging
        return try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, error in
                do {
                    if let error { throw error }
                    let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                    guard let url, url.isFileURL else { throw CocoaError(.fileReadUnknown) }
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let file = try ClassroomCaptureFile(url: url)
                    let folder = staging.appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let target = folder.appendingPathComponent(file.name)
                    try file.copy(to: target)
                    continuation.resume(returning: .init(url: target, name: file.name, kind: file.kind))
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
}

private struct ClassroomShareView: View {
    @ObservedObject var incoming: ShareCapture
    let finish: (Bool) -> Void
    @State private var picking = false

    var body: some View {
        NavigationStack {
            Form {
                if !incoming.connected {
                    Section {
                        Button("连接课堂收件箱", systemImage: "folder") { picking = true }
                    } footer: {
                        Text("首次设定请选「我的 iPhone／iPad → 知序 → 课堂收件箱」。")
                    }
                }
                if incoming.loading {
                    ProgressView("正在读取分享资料")
                } else if !incoming.quizFiles.isEmpty && incoming.files.isEmpty && incoming.notes.isEmpty {
                    Section {
                        ForEach(incoming.quizFiles.indices, id: \.self) { index in
                            Label(incoming.quizFiles[index].name, systemImage: "text.book.closed")
                        }
                    } header: {
                        Text("英语课文复习")
                    } footer: {
                        Text("发送后回到知序，即可预览并导入。")
                    }
                } else {
                    Picker("归到当天课程", selection: $incoming.courseID) {
                        Text("待归档").tag(nil as String?)
                        ForEach(incoming.courses) { Text($0.title).tag(Optional($0.id)) }
                    }
                    Section("关键词") {
                        TextField("随手记一句", text: $incoming.notes, axis: .vertical).lineLimit(2...7)
                    }
                    if !incoming.files.isEmpty {
                        Section("资料") {
                            ForEach(Array(incoming.files.enumerated()), id: \.offset) { _, file in
                                Label(file.name, systemImage: file.kind == .image ? "photo" : "doc")
                            }
                        }
                    }
                    if !incoming.quizFiles.isEmpty {
                        Section("英语复习包") {
                            ForEach(incoming.quizFiles.indices, id: \.self) { index in
                                Label(incoming.quizFiles[index].name, systemImage: "text.book.closed")
                            }
                        }
                    }
                    if !incoming.rejected.isEmpty {
                        Section("未读取的项目") {
                            ForEach(incoming.rejected.indices, id: \.self) { Text(incoming.rejected[$0]).font(.footnote) }
                        }
                    }
                }
                if incoming.saving { ProgressView("正在收好资料") }
                if let issue = incoming.issue { Text(issue).font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle(incoming.quizFiles.isEmpty ? "知序 · 课堂收件箱" : "分享给知序")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { finish(false) }.disabled(incoming.saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(incoming.quizFiles.isEmpty ? "收下" : "发送到知序") {
                        Task { if await incoming.save() { finish(true) } }
                    }.disabled(!incoming.canSave)
                }
            }
        }
        .task { await incoming.prepare() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            if let url = try? result.get() { incoming.connect(url) }
        }
    }
}
