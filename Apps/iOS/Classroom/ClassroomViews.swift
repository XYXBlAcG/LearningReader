import SwiftUI
import UniformTypeIdentifiers
import QuickLook
import PDFKit
import PhotosUI
import AICore
import LearningCore

extension ClassroomInboxCourse {
    init(_ source: CourseSource) {
        self.init(id: source.id, key: source.learningKey, title: source.title)
    }
}

struct ClassroomLibraryView: View {
    @ObservedObject var workspace: ClassroomWorkspace
    @ObservedObject var model: ReaderModel
    let source: LearningLocation?
    @Environment(\.dismiss) private var dismiss
    @State private var selection: ClassroomLesson?
    @State private var pendingDelete: ClassroomLesson?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        openToday(model.selected.map(ClassroomInboxCourse.init))
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "square.and.pencil")
                                .font(.body)
                                .foregroundStyle(.secondary)
                                .frame(width: 28, height: 28)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("今日手记").font(.headline).foregroundStyle(.primary)
                                Text(model.selected?.title ?? "待归档").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Menu {
                        ForEach(model.library.sources) { course in
                            Button(course.title) { openToday(ClassroomInboxCourse(course)) }
                        }
                        Button("待归档手记", systemImage: "tray") { openToday(nil) }
                    } label: {
                        Label("切换今日课程", systemImage: "chevron.up.chevron.down")
                    }
                } header: {
                    Text("今天")
                }
                Section("课堂记录") {
                    if workspace.lessons.isEmpty {
                        ContentUnavailableView("还没有课堂记录", systemImage: "book.closed",
                                               description: Text("点「今日手记」收下课堂照片、文件或速记。"))
                    }
                    ForEach(workspace.lessons.sorted { $0.date > $1.date }) { lesson in
                        Button { selection = lesson } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(lesson.title).foregroundStyle(.primary)
                                    Text(lesson.date.formatted(date: .abbreviated, time: .omitted) +
                                         "，\(lesson.attachments.count) 份资料").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("删除", role: .destructive) { pendingDelete = lesson }
                        }
                    }
                }
                if let issue = workspace.issue { Text(issue).font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("课堂收件箱")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task { await workspace.refreshInbox(courses: model.library.sources.map(ClassroomInboxCourse.init), selected: model.selected?.id) }
            .sheet(item: $selection) { ClassroomEditor(initial: $0, workspace: workspace, model: model) }
            .confirmationDialog("删除这节课堂记录？", isPresented: Binding(
                get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
            ), titleVisibility: .visible, presenting: pendingDelete) { lesson in
                Button("删除“\(lesson.title)”", role: .destructive) {
                    let id = lesson.id
                    pendingDelete = nil
                    Task { @MainActor in
                        await Task.yield()
                        withAnimation(.snappy(duration: 0.22)) { workspace.delete(id) }
                    }
                }
                Button("取消", role: .cancel) {}
            } message: { lesson in
                Text("将删除 \(lesson.attachments.count) 份资料和课堂整理，无法撤销。")
            }
        }
    }

    private func openToday(_ course: ClassroomInboxCourse?) {
        do {
            selection = try workspace.today(course: course, source: source?.courseID == course?.id ? source : nil)
        } catch { workspace.issue = error.localizedDescription }
    }
}

struct ClassroomEditor: View {
    @ObservedObject var workspace: ClassroomWorkspace
    @ObservedObject var model: ReaderModel
    @EnvironmentObject private var ai: AIWorkspace
    @EnvironmentObject private var toast: ToastCenter
    @Environment(\.dismiss) private var dismiss
    @State private var lesson: ClassroomLesson
    @State private var selected: Set<UUID>
    @State private var knownAttachments: Set<UUID>
    @State private var keywords = ""
    @FocusState private var typing: Bool
    @State private var importFiles = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var imageSource: AIImageSource?
    @State private var preview: ClassroomCitation.Target?
    @State private var draft: ClassroomDraft?
    @State private var chat: ClassroomChatSession?
    @State private var chapterPicker = false
    @State private var pagePicker: ClassroomAttachment?
    @State private var notesEditor = false
    @State private var expandedKeywords = false
    @State private var notesText = ""
    @State private var noteEditor = false
    @State private var editingNote: ClassroomNote?
    @State private var pendingDelete: PendingDelete?

    init(initial: ClassroomLesson, workspace: ClassroomWorkspace, model: ReaderModel) {
        self.workspace = workspace
        self.model = model
        _lesson = State(initialValue: initial)
        _selected = State(initialValue: Set(initial.attachments.filter(\.supportsAnalysis).map(\.id)))
        _knownAttachments = State(initialValue: Set(initial.attachments.map(\.id)))
    }

    private var saved: ClassroomLesson { workspace.lessons.first { $0.id == lesson.id } ?? lesson }

    var body: some View {
        NavigationStack {
            Form {
                Section("随手记") {
                    HStack(alignment: .bottom) {
                        TextField("关键词、问题或老师的补充", text: $keywords, axis: .vertical)
                            .lineLimit(1...6).focused($typing)
                        Button("存入手记", systemImage: "arrow.up.circle.fill") { saveKeywords() }
                            .labelStyle(.iconOnly).font(.title2).buttonStyle(.borderless)
                            .disabled(keywords.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    Button("展开写长手记", systemImage: "arrow.up.left.and.arrow.down.right") {
                        typing = false
                        expandedKeywords = true
                    }.buttonStyle(.borderless)
                    HStack(spacing: 12) {
                        PhotosPicker(selection: $photos, maxSelectionCount: 12, matching: .images) {
                            Label("相册", systemImage: "photo.on.rectangle")
                        }
                        Button("文件", systemImage: "folder") { importFiles = true }
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button("拍照", systemImage: "camera") { imageSource = .camera }
                        }
                    }.buttonStyle(.bordered).disabled(importing)
                    if importing { ProgressView("正在收集资料") }
                    if !lesson.keywords.isEmpty {
                        Button {
                            notesText = lesson.keywords
                            notesEditor = true
                        } label: { Text(lesson.keywords).lineLimit(5).foregroundStyle(.primary) }
                    }
                    ForEach(timeline) { entry in
                        switch entry {
                        case .note(let note):
                            noteRow(note)
                                .contextMenu {
                                    Button("编辑随手记", systemImage: "pencil") { editingNote = note }
                                    Button("删除随手记", systemImage: "trash", role: .destructive) { pendingDelete = .note(note) }
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button("删除", systemImage: "trash", role: .destructive) { pendingDelete = .note(note) }
                                    Button("编辑", systemImage: "pencil") { editingNote = note }.tint(AppTheme.accentText)
                                }
                        case .attachment(let item): attachmentRow(item)
                        }
                    }
                }
                Section("正式笔记") {
                    let note = saved.resolvedNoteMarkdown
                    if note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(saved.noteMarkdown == "" ? "正式笔记已清空。" : "还没有正式笔记，可以自己写，也可以把整理草稿设为正式笔记。")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("写正式笔记", systemImage: "square.and.pencil") { noteEditor = true }
                            .buttonStyle(.borderless)
                    } else {
                        Button { noteEditor = true } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(noteExcerpt(note)).lineLimit(6).foregroundStyle(.primary).multilineTextAlignment(.leading)
                                HStack {
                                    if saved.noteMarkdown == nil { Text("来自已确认的整理草稿") }
                                    Spacer(minLength: 8)
                                    Text("编辑正式笔记")
                                    Image(systemName: "chevron.right").font(.caption2)
                                }
                                .font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                Section("整理") {
                    if workspace.running == lesson.id {
                        ProgressView(workspace.status)
                        Button("暂停整理", role: .cancel) { workspace.cancel() }
                    } else {
                        Button("一键整理", systemImage: "sparkles") {
                            if saveKeywords() { workspace.generate(saved, selected: selected, ai: ai) }
                        }
                        .disabled(workspace.running != nil || importing ||
                                  (saved.combinedKeywords.isEmpty && keywords.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && selected.isEmpty))
                        Button("问 AI", systemImage: "bubble.left") { openChat() }
                            .disabled(workspace.running != nil || (saved.combinedKeywords.isEmpty && selected.isEmpty && courseContext == nil))
                    }
                    if !workspace.status.isEmpty, workspace.running == nil {
                        Text(workspace.status).font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(saved.drafts.reversed()) { item in
                        Button { draft = item } label: {
                            VStack(alignment: .leading) {
                                Text(item.confirmed ? "已确认笔记" : "整理草稿")
                                Text(item.date.formatted()).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .contextMenu {
                            Button("删除草稿", systemImage: "trash", role: .destructive) { pendingDelete = .draft(item) }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("删除", systemImage: "trash", role: .destructive) { pendingDelete = .draft(item) }
                        }
                    }
                }
                Section("课堂信息") {
                    TextField("课堂标题", text: $lesson.title)
                    DatePicker("时间", selection: $lesson.date)
                    Picker("所属课程", selection: Binding(get: { lesson.course?.id ?? lesson.source?.courseID }, set: { value in
                        if lesson.source?.courseID != value { lesson.source = nil }
                        lesson.course = model.library.sources.first { $0.id == value }.map(ClassroomInboxCourse.init)
                        persist()
                    })) {
                        Text("待归档").tag(nil as String?)
                        ForEach(model.library.sources) { Text($0.title).tag(Optional($0.id)) }
                    }
                    if let course = model.selected, let snapshot = model.snapshot,
                       lesson.course?.id == nil || lesson.course?.id == course.id {
                        Button(lesson.source?.title ?? "关联当前课程章节", systemImage: "link") { chapterPicker = true }
                            .sheet(isPresented: $chapterPicker) {
                                ChapterPickerView(documents: snapshot.course.documents, selected: lesson.source?.path) { document in
                                    lesson.course = ClassroomInboxCourse(course)
                                    lesson.source = LearningLocation(course: course, kind: document.kind.rawValue,
                                        path: document.path, title: URL(fileURLWithPath: document.path).deletingPathExtension().lastPathComponent)
                                    persist()
                                }
                            }
                    }
                }
                if workspace.deletedAttachment != nil {
                    Section { Button("撤销删除资料", systemImage: "arrow.uturn.backward") { workspace.undoDeleteAttachment() } }
                }
                if let issue = workspace.issue { Text(issue).font(.footnote).foregroundStyle(AppTheme.dangerText) }
            }
            .navigationTitle(lesson.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { if saveKeywords(), persist() { dismiss() } }
                }
            }
        }
        .onChange(of: lesson.title) { _, _ in _ = persist() }
        .onChange(of: lesson.date) { _, _ in _ = persist() }
        .onChange(of: saved.attachments) { _, attachments in
            let ids = Set(attachments.map(\.id))
            selected.formIntersection(ids)
            selected.formUnion(attachments.filter { $0.supportsAnalysis && !knownAttachments.contains($0.id) }.map(\.id))
            knownAttachments = ids
        }
        .task(id: photos) { if !photos.isEmpty { await importPhotos(photos) } }
        .sheet(item: $imageSource) { value in AIPhotoFlow(source: value) { image in addPhoto(image) } }
        .fileImporter(isPresented: $importFiles, allowedContentTypes: ClassroomCaptureKind.supportedTypes, allowsMultipleSelection: true) { result in
            if let urls = try? result.get() { importDocuments(urls) }
            else if case .failure(let error) = result { workspace.issue = error.localizedDescription }
        }
        .sheet(item: $preview) { target in ClassroomSourceSheet(target: target, workspace: workspace) }
        .sheet(item: $draft) { ClassroomDraftEditor(lessonID: lesson.id, initial: $0, workspace: workspace) }
        .sheet(item: $chat) { ClassroomChatView(session: $0) }
        .sheet(item: $pagePicker) { PDFPagePickerView(attachment: $0, lessonID: lesson.id, workspace: workspace) }
        .sheet(isPresented: $notesEditor) {
            ClassroomNotesEditor(text: $notesText, workspace: workspace, onDone: { lesson.keywords = notesText; return persist() })
        }
        .sheet(isPresented: $noteEditor) {
            ClassroomFormalNoteEditor(lessonID: lesson.id, initial: saved.resolvedNoteMarkdown, workspace: workspace)
        }
        .sheet(item: $editingNote) { note in
            ClassroomNoteItemEditor(lessonID: lesson.id, note: note, workspace: workspace)
        }
        .fullScreenCover(isPresented: $expandedKeywords) {
            ClassroomNotesEditor(text: $keywords, workspace: workspace, onDone: saveKeywords, cancelTitle: "返回")
        }
        .confirmationDialog(deleteTitle, isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible, presenting: pendingDelete) { item in
            switch item {
            case .note(let note):
                Button("删除随手记", role: .destructive) {
                    pendingDelete = nil
                    if workspace.deleteNote(note.id, from: lesson.id) { toast.show("随手记已删除") }
                }
            case .draft(let draft):
                Button("删除草稿", role: .destructive) {
                    pendingDelete = nil
                    if workspace.deleteDraft(draft.id, from: lesson.id) { toast.show("草稿已删除") }
                }
            }
            Button("取消", role: .cancel) {}
        } message: { item in
            switch item {
            case .note(let note): Text(note.text)
            case .draft(let draft): Text((draft.confirmed ? "已确认笔记" : "整理草稿") + "，删除后无法恢复。")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .dismissKeyboardToolbar()
    }

    private enum Entry: Identifiable {
        case note(ClassroomNote), attachment(ClassroomAttachment)

        var id: UUID {
            switch self { case .note(let note): note.id; case .attachment(let item): item.id }
        }

        var date: Date {
            switch self { case .note(let note): note.date; case .attachment(let item): item.capturedAt ?? .distantPast }
        }
    }

    private enum PendingDelete: Identifiable {
        case note(ClassroomNote), draft(ClassroomDraft)

        var id: UUID {
            switch self { case .note(let note): note.id; case .draft(let draft): draft.id }
        }
    }

    private var deleteTitle: String {
        guard let pendingDelete else { return "" }
        switch pendingDelete {
        case .note: return "删除这条随手记？"
        case .draft: return "删除这份整理草稿？"
        }
    }

    private func noteExcerpt(_ markdown: String) -> String {
        let lines = markdown.split(separator: "\n").compactMap { raw -> String? in
            var line = String(raw).trimmingCharacters(in: .whitespaces)
            while line.hasPrefix("#") { line.removeFirst() }
            if let prefix = [">", "- ", "* "].first(where: { line.hasPrefix($0) }) { line.removeFirst(prefix.count) }
            line = line.trimmingCharacters(in: .whitespaces)
            return line.isEmpty || line == "$$" ? nil : line
        }
        let joined = lines.joined(separator: " ")
        return joined.isEmpty ? markdown : joined
    }

    private func noteRow(_ note: ClassroomNote) -> some View {
        Button { editingNote = note } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(note.date, format: .dateTime.hour().minute()).font(.caption).foregroundStyle(.secondary)
                Text(note.text).foregroundStyle(.primary).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var timeline: [Entry] {
        ((saved.notes ?? []).map(Entry.note) + saved.attachments.map(Entry.attachment)).sorted {
            if $0.date != $1.date { return $0.date < $1.date }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    private func attachmentRow(_ item: ClassroomAttachment) -> some View {
        HStack {
            Button { preview = .init(attachment: item, page: nil) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Label(item.name, systemImage: item.kind == .image ? "photo" : "doc.text")
                    if let date = item.capturedAt {
                        Text(date, format: .dateTime.hour().minute()).font(.caption).foregroundStyle(.secondary)
                    }
                    if let pages = item.selectedPages {
                        Text("整理选中 \(pages.count) 页").font(.caption).foregroundStyle(.secondary)
                    } else if !item.supportsAnalysis {
                        Text("可预览，整理需 PDF 或 PPTX").font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain)
            if item.supportsAnalysis {
                Button {
                    if selected.contains(item.id) { selected.remove(item.id) }
                    else { selected.insert(item.id) }
                } label: {
                    Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                }.buttonStyle(.borderless).accessibilityLabel(selected.contains(item.id) ? "从整理中移除" : "加入整理")
            }
        }
        .contextMenu {
            if item.kind.supportsPages(name: item.name) {
                Button("选择整理页面", systemImage: "square.stack") { pagePicker = item }
            }
            Button("删除资料", systemImage: "trash", role: .destructive) { workspace.deleteAttachment(item, from: lesson.id) }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("删除", role: .destructive) { workspace.deleteAttachment(item, from: lesson.id) }
            if item.kind.supportsPages(name: item.name) { Button("选页") { pagePicker = item } }
        }
    }

    private var courseContext: String? {
        guard let source = lesson.source, model.selected?.id == source.courseID, let snapshot = model.snapshot else { return nil }
        return snapshot.course.documents.first { $0.kind.rawValue == source.kind && $0.path == source.path }?.source
    }

    private func openChat() {
        guard saveKeywords() else { return }
        if let existing = workspace.chat(lessonID: lesson.id) { chat = existing; return }
        let current = saved
        let sources = current.attachments.filter { selected.contains($0.id) }
        let context = courseContext
        Task {
            do {
                let messages = try await workspace.contextMessages(current, sources: sources, courseContext: context)
                let images = messages.contains { $0.image != nil }
                guard let profile = ai.settings.profile(forImage: images) else { throw images ? AIError.imageUnsupported : AIError.configuration }
                let system = AIPrompts.system(settings: ai.settings, image: images) + "\n" + AIPrompts.classroom
                let session = ClassroomChatSession(lesson: current, context: messages, profile: profile, key: try ai.key(for: profile), system: system)
                workspace.keep(session)
                chat = session
            } catch { workspace.issue = error.localizedDescription }
        }
    }

    @discardableResult
    private func saveKeywords() -> Bool {
        guard !keywords.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return true }
        do {
            _ = try workspace.record(notes: keywords, lessonID: lesson.id)
            keywords = ""
            toast.show("已记下")
            return true
        } catch { workspace.issue = error.localizedDescription; return false }
    }

    private func addPhoto(_ image: AIImage) {
        imageSource = nil
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("课堂照片.jpg")
            try image.data.write(to: url)
            _ = try workspace.record(files: [.init(url: url, name: url.lastPathComponent, kind: .image)], lessonID: lesson.id)
            toast.show("已收下照片")
        } catch { workspace.issue = error.localizedDescription }
    }

    private func importPhotos(_ items: [PhotosPickerItem]) async {
        importing = true
        var files: [ClassroomCaptureFile] = []
        var failures = 0
        defer {
            importing = false
            for file in files { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
            photos = []
        }
        for item in items {
            do {
                guard let photo = try await item.loadTransferable(type: ClassroomPhotoTransfer.self) else {
                    failures += 1
                    continue
                }
                files.append(photo.file)
            } catch { failures += 1 }
        }
        guard !Task.isCancelled else { return }
        do {
            if !files.isEmpty {
                _ = try workspace.record(files: files, lessonID: lesson.id)
                toast.show("已收下 \(files.count) 张照片")
            }
            if failures > 0 { workspace.issue = "有 \(failures) 张照片无法读取。" }
        } catch { workspace.issue = error.localizedDescription }
    }

    private func importDocuments(_ urls: [URL]) {
        var accessed: [URL] = []
        defer { accessed.forEach { $0.stopAccessingSecurityScopedResource() } }
        do {
            let files = try urls.map { url in
                if url.startAccessingSecurityScopedResource() { accessed.append(url) }
                return try ClassroomCaptureFile(url: url)
            }
            _ = try workspace.record(files: files, lessonID: lesson.id)
            toast.show("已收下 \(files.count) 份资料")
        } catch { workspace.issue = error.localizedDescription }
    }

    @discardableResult
    private func persist() -> Bool {
        var current = saved
        current.title = lesson.title
        current.date = lesson.date
        current.source = lesson.source
        current.course = lesson.course
        current.keywords = lesson.keywords
        return workspace.save(current)
    }
}

struct ClassroomDraftEditor:View {
    let lessonID:UUID
    @ObservedObject var workspace:ClassroomWorkspace
    @State private var draft:ClassroomDraft
    @State private var editing=false
    @State private var preview: ClassroomCitation.Target?
    @State private var exporting=false
    @State private var document:StudyDataDocument?
    @State private var prompt: Prompt?
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var toast: ToastCenter
    init(lessonID:UUID,initial:ClassroomDraft,workspace:ClassroomWorkspace){self.lessonID=lessonID;self.workspace=workspace;_draft=State(initialValue:initial)}
    private enum Prompt:Int,Identifiable {
        case apply, delete
        var id:Int { rawValue }
    }
    private var promptTitle:String {
        guard let prompt else { return "" }
        switch prompt {
        case .apply: return "设为正式笔记"
        case .delete: return "删除这份整理草稿？"
        }
    }
    var body:some View {
        NavigationStack{VStack{
            Picker("内容模式",selection:$editing){Text("阅读").tag(false);Text("编辑").tag(true)}.pickerStyle(.segmented).padding(.horizontal)
            if editing {LongTextEditor(text:$draft.text).frame(maxWidth:.infinity,maxHeight:.infinity)}else {
                MarkdownContentView(markdown: ClassroomCitation.markdown(draft.text, sources: draft.sources, pages: draft.citedPages),
                    onLink: { preview = ClassroomCitation.resolve($0, sources: draft.sources, pages: draft.citedPages) },
                    localLinkHost: ClassroomCitation.host)
            }
            DisclosureGroup("来源与关键词") {Text("关键词快照："+draft.keywords).font(.caption);Text("模型："+draft.model).font(.caption);ForEach(Array(draft.sources.enumerated()),id:\.element.id){index,item in Button("S\(index+1) "+item.name){preview = .init(attachment: item, page: nil)}}}.padding()
            if let issue=workspace.issue {Text(issue).foregroundStyle(AppTheme.dangerText)}
        }.navigationTitle(draft.confirmed ? "个人笔记":"整理草稿").toolbar{
            ToolbarItem(placement:.cancellationAction){Button("保存"){save(confirm: false)}}
            ToolbarItemGroup(placement:.confirmationAction){
                Menu {
                    Button("设为正式笔记",systemImage:"doc.text"){prompt = .apply}
                    Button("导出课堂压缩包",systemImage:"square.and.arrow.up"){exportArchive()}
                    Divider()
                    Button("删除草稿",systemImage:"trash",role:.destructive){prompt = .delete}
                } label:{Image(systemName:"ellipsis.circle")}
                Button("确认笔记"){save(confirm: true)}
            }
        }.sheet(item: $preview) { target in ClassroomSourceSheet(target: target, workspace: workspace) }
        .confirmationDialog(promptTitle,isPresented:Binding(get:{prompt != nil},set:{if !$0{prompt=nil}}),titleVisibility:.visible,presenting:prompt){item in
            switch item {
            case .apply:
                Button("覆盖当前正式笔记"){apply(.replace)}
                Button("追加到正式笔记"){apply(.append)}
            case .delete:
                Button("删除草稿",role:.destructive){deleteDraft()}
            }
            Button("取消",role:.cancel){}
        } message:{item in
            switch item {
            case .apply: Text("覆盖会替换当前正式笔记，追加会在正文末尾另起一段。")
            case .delete: Text("草稿会从历史中移除，无法恢复。")
            }
        }
        .fileExporter(isPresented:$exporting,document:document,contentType:.zip,defaultFilename:"知序课堂"){result in if case .failure(let error)=result {workspace.issue=error.localizedDescription}}
        .dismissKeyboardToolbar()
        .interactiveDismissDisabled()}
    }
    @discardableResult
    private func persistDraft(confirm: Bool = false) -> Bool {
        guard var lesson = workspace.lessons.first(where: { $0.id == lessonID }),
              let index = lesson.drafts.firstIndex(where: { $0.id == draft.id }) else {
            workspace.issue = "找不到这份课堂草稿。"
            return false
        }
        var saved = draft
        if confirm { saved.confirmed = true }
        lesson.drafts[index] = saved
        guard workspace.save(lesson) else { return false }
        draft = saved
        return true
    }
    private func save(confirm: Bool) {
        guard persistDraft(confirm: confirm) else { return }
        toast.show(confirm ? "笔记已确认" : "已保存")
        dismiss()
    }
    private func apply(_ mode: ClassroomDraftApplyMode) {
        guard persistDraft(), workspace.applyDraft(draft.id, lessonID: lessonID, mode: mode) else { return }
        switch mode {
        case .replace: toast.show("已设为正式笔记")
        case .append: toast.show("已追加到正式笔记")
        }
    }
    private func deleteDraft() {
        guard workspace.deleteDraft(draft.id, from: lessonID) else { return }
        toast.show("草稿已删除")
        dismiss()
    }
    private func exportArchive(){
        guard let lesson=workspace.lessons.first(where:{$0.id==lessonID}) else{return}
        do{document=StudyDataDocument(data:try ClassroomArchive.package(lesson:lesson,draft:draft,file:{try workspace.file($0)}));exporting=true}
        catch{workspace.issue=error.localizedDescription}
    }
}
struct ClassroomFormalNoteEditor: View {
    let lessonID: UUID
    @ObservedObject var workspace: ClassroomWorkspace
    @State private var text: String
    @State private var editing: Bool
    @State private var confirmClear = false
    @State private var showSaveIssue = false
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var toast: ToastCenter

    init(lessonID: UUID, initial: String, workspace: ClassroomWorkspace) {
        self.lessonID = lessonID
        self.workspace = workspace
        _text = State(initialValue: initial)
        _editing = State(initialValue: initial.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("内容模式", selection: $editing) {
                    Text("阅读").tag(false)
                    Text("编辑").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
                if editing {
                    helperBar
                    LongTextEditor(text: $text)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if empty {
                    ContentUnavailableView {
                        Label("还没有正式笔记", systemImage: "doc.text")
                    } description: {
                        Text("切到编辑开始写，也可以在整理草稿里设为正式笔记。")
                    } actions: {
                        Button("开始写") { editing = true }
                    }
                } else {
                    MarkdownContentView(markdown: text)
                }
                if showSaveIssue, let issue = workspace.issue {
                    Text(issue).font(.footnote).foregroundStyle(AppTheme.dangerText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal).padding(.bottom, 6)
                }
            }
            .navigationTitle("正式笔记")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItemGroup(placement: .confirmationAction) {
                    Menu {
                        Button("清空正式笔记", systemImage: "trash", role: .destructive) { confirmClear = true }
                            .disabled(text.isEmpty)
                    } label: { Image(systemName: "ellipsis.circle") }
                    Button("保存") { save() }
                }
            }
            .confirmationDialog("清空正式笔记？", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("清空", role: .destructive) { clear() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("清空后正文会被移除，整理草稿仍保留在历史里。")
            }
            .dismissKeyboardToolbar()
            .interactiveDismissDisabled()
        }
    }

    private var helperBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "textformat")
                Text(verbatim: "支持 Markdown：## 小标题、- 要点、> 引用，公式用 $…$ 或 $$…$$")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    helper("小标题", "## ")
                    helper("要点", "- ")
                    helper("引用", "> ")
                    helper("公式", "$$\n\n$$")
                }
                .padding(.horizontal)
            }
        }
        .padding(.bottom, 8)
    }

    private func helper(_ title: String, _ snippet: String) -> some View {
        Button(title) { append(snippet) }
            .buttonStyle(.bordered)
            .controlSize(.small)
    }

    private func append(_ snippet: String) {
        if empty {
            text = snippet
        } else if text.hasSuffix("\n\n") {
            text += snippet
        } else if text.hasSuffix("\n") {
            text += "\n" + snippet
        } else {
            text += "\n\n" + snippet
        }
    }

    private func save() {
        guard workspace.saveNoteMarkdown(text, lessonID: lessonID) else { showSaveIssue = true; return }
        toast.show("正式笔记已保存")
        dismiss()
    }

    private func clear() {
        guard workspace.saveNoteMarkdown("", lessonID: lessonID) else { showSaveIssue = true; return }
        text = ""
        toast.show("已清空正式笔记")
        dismiss()
    }
}
struct ClassroomNoteItemEditor: View {
    let lessonID: UUID
    let note: ClassroomNote
    @ObservedObject var workspace: ClassroomWorkspace
    @State private var text: String
    @State private var showSaveIssue = false
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var toast: ToastCenter

    init(lessonID: UUID, note: ClassroomNote, workspace: ClassroomWorkspace) {
        self.lessonID = lessonID
        self.note = note
        self.workspace = workspace
        _text = State(initialValue: note.text)
    }

    var body: some View {
        NavigationStack {
            LongTextEditor(text: $text)
                .safeAreaInset(edge: .top) {
                    if showSaveIssue, let issue = workspace.issue {
                        Text(issue).font(.footnote).foregroundStyle(AppTheme.dangerText)
                            .frame(maxWidth: .infinity).padding(10)
                    }
                }
                .navigationTitle("编辑随手记")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            if workspace.updateNote(note.id, text: text, in: lessonID) {
                                toast.show("随手记已保存")
                                dismiss()
                            } else { showSaveIssue = true }
                        }
                    }
                }
                .dismissKeyboardToolbar()
        }
    }
}
struct ClassroomPreviewSheet:View {
    let url:URL
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        NavigationStack {
            ClassroomPreview(url:url)
                .toolbar { ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}} }
        }
    }
}
struct ClassroomPreview:UIViewControllerRepresentable {
    let url:URL
    func makeCoordinator()->Coordinator{Coordinator(url)}
    func makeUIViewController(context:Context)->QLPreviewController{let controller=QLPreviewController();controller.dataSource=context.coordinator;return controller}
    func updateUIViewController(_ controller:QLPreviewController,context:Context){}
    final class Coordinator:NSObject,QLPreviewControllerDataSource {
        let url:URL
        init(_ url:URL){self.url=url}
        func numberOfPreviewItems(in controller:QLPreviewController)->Int{1}
        func previewController(_ controller:QLPreviewController,previewItemAt index:Int)->QLPreviewItem{url as NSURL}
    }
}
