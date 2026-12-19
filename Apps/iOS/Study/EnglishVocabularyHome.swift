import SwiftUI
import LearningCore
import PracticeCore
import AICore
import UniformTypeIdentifiers

struct EnglishVocabularyHome: View {
    private enum Library: Hashable {
        case course(String)
        case personal(String)
    }

    let onOpenCourseLibrary: (String?, Data?) -> Void
    @EnvironmentObject private var model: ReaderModel
    @EnvironmentObject private var practice: PracticeWorkspace
    @Environment(\.dismiss) private var dismiss
    @AppStorage("selectedEnglishCourse") private var rememberedCourse = ""
    @AppStorage("selectedVocabularyList") private var rememberedLocal = ""
    @State private var library: Library?
    @State private var courseRecalls: [RecallExercise] = []
    @State private var loading = false
    @State private var pasting = false
    @State private var importing = false
    @State private var incoming: EnglishQuizIncoming?
    @State private var issue: String?
    @State private var startsAfterImport = false
    @State private var studying = false

    private var lists: [String: [RecallExercise]] {
        Dictionary(grouping: practice.items.compactMap { item -> RecallExercise? in
            guard let source = item.source, source.kind == VocabularyImport.sourceKind, !item.isRemoved else { return nil }
            return .init(title: item.title, question: item.question, answer: item.answer, source: source)
        }, by: { $0.source.path })
    }

    private var listNames: [String] {
        lists
            .map { name, recalls in
                (name, recalls.compactMap { recall in
                    practice.items.first { $0.source?.anchor == recall.source.anchor }?.createdAt
                }.max() ?? .distantPast)
            }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
    }

    private var course: CourseSource? {
        guard case .course(let id) = library else { return nil }
        return model.library.sources.first { $0.id == id }
    }

    private var recalls: [RecallExercise] {
        guard let library else { return [] }
        switch library {
        case .course: return courseRecalls
        case .personal(let name): return lists[name] ?? []
        }
    }

    private var title: String {
        if case .personal(let name) = library { return name }
        return course?.title ?? "选择词库"
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        header
                        if loading { ProgressView("正在读取词库") }
                        if let issue { Text(issue).font(.footnote).foregroundStyle(.secondary) }
                        if !loading {
                            VocabularyPlanCard(recalls: recalls, onEmpty: { pasting = true })
                                .padding(.vertical, 4)
                            if let course {
                                Button { onOpenCourseLibrary(course.id, nil) } label: {
                                    HStack(spacing: 8) {
                                        Text("课文与 Quiz")
                                            .font(.subheadline)
                                            .foregroundStyle(.primary)
                                        Spacer(minLength: 8)
                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(26)
                    .frame(minHeight: geometry.size.height, alignment: .top)
                    .frame(maxWidth: 620)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(AppTheme.surfaceGrouped.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "chevron.backward") { dismiss() }.labelStyle(.iconOnly)
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu("导入词库", systemImage: "plus") {
                        Button("粘贴词表", systemImage: "list.bullet.clipboard") { pasting = true }
                        Button("从文件导入", systemImage: "folder") { importing = true }
                        Button("课文与 Quiz", systemImage: "book") { onOpenCourseLibrary(course?.id ?? (rememberedCourse.isEmpty ? nil : rememberedCourse), nil) }
                    }
                }
            }
            .tint(.primary)
            .task {
                await model.start()
                if !rememberedLocal.isEmpty, lists[rememberedLocal] != nil { select(.personal(rememberedLocal)) }
                else if model.library.sources.contains(where: { $0.id == rememberedCourse }) { select(.course(rememberedCourse)) }
                else if let id = practice.items.last(where: { $0.subject == .english && $0.source?.kind != VocabularyImport.sourceKind })?.source?.courseID,
                        model.library.sources.contains(where: { $0.id == id }) { select(.course(id)) }
                else if let known = model.library.sources.first(where: { $0.repository?.fullName.split(separator: "/").last?.lowercased() == "englishlearning" }) { select(.course(known.id)) }
                else if let name = listNames.first { select(.personal(name)) }
            }
            .task(id: library) { await loadCourse() }
            .sheet(isPresented: $pasting, onDismiss: presentImportedSession) {
                VocabularyPasteView { name, started in
                    select(.personal(name))
                    startsAfterImport = started
                    pasting = false
                }
            }
            .sheet(item: $incoming, onDismiss: presentImportedSession) { request in
                VocabularyPasteView(initialName: request.title, initialText: request.text) { name, started in
                    select(.personal(name))
                    startsAfterImport = started
                    incoming = nil
                }
            }
            .fullScreenCover(isPresented: $studying) { EnglishVocabularySession() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .tabSeparatedText, EnglishQuizImport.documentType]) { result in
                Task { await readImport(result) }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("英语词卡").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            Menu(title, systemImage: "chevron.up.chevron.down") {
                ForEach(listNames, id: \.self) { name in
                    Button(name) { select(.personal(name)) }
                }
                ForEach(model.library.sources) { source in
                    Button(source.title) { select(.course(source.id)) }
                }
                Button("导入词库", systemImage: "plus") { pasting = true }
            }
            .font(.headline).foregroundStyle(.secondary)
        }
        .padding(.top, 22)
    }

    private func presentImportedSession() {
        guard startsAfterImport else { return }
        startsAfterImport = false
        studying = true
    }
}

private extension EnglishVocabularyHome {
    struct EnglishQuizIncoming: Identifiable {
        var id = UUID()
        let title: String
        let text: String
    }

    private func select(_ value: Library) {
        library = value
        switch value {
        case .course(let id): rememberedCourse = id
        case .personal(let name): rememberedLocal = name
        }
    }

    func loadCourse() async {
        guard case .course(let id) = library, let source = model.library.sources.first(where: { $0.id == id }) else {
            courseRecalls = []
            loading = false
            return
        }
        loading = true
        defer { loading = false }
        do {
            let snapshot = try await model.agentSnapshot(courseID: id)
            let reviews = try await BackgroundWork.run { try EnglishQuizReview.catalog(in: snapshot.course) }
            try Task.checkCancellation()
            guard case .course(id) = library else { return }
            courseRecalls = reviews.flatMap { path, review in review.entries.map { $0.recall(path: path, source: source) } }
        } catch is CancellationError {
        } catch {
            guard case .course(id) = library else { return }
            issue = error.localizedDescription
            courseRecalls = []
        }
    }

    func readImport(_ result: Result<URL, Error>) async {
        do {
            let url = try result.get()
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            let text = String(decoding: data, as: UTF8.self)
            let input = try VocabularyImport(name: url.deletingPathExtension().lastPathComponent, text: text)
            practice.saveVocabulary(input.recalls, enroll: true)
            guard practice.issue == nil else { return }
            select(.personal(input.name))
        } catch { issue = error.localizedDescription }
    }
}

struct VocabularyPasteView: View {
    var initialName = ""
    var initialText = ""
    let completion: (String, Bool) -> Void
    @EnvironmentObject private var practice: PracticeWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var text = ""
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("词库名称") {
                    TextField("例如：PPT 指定搭配", text: $name)
                }
                Section {
                    TextEditor(text: $text).frame(minHeight: 220)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("词表")
                } footer: {
                    Text("每行一个词，英文与中文释义用制表符分隔。")
                }
                if let issue { Text(issue).foregroundStyle(AppTheme.dangerText).font(.footnote) }
                Button(practice.englishSession?.current == nil ? "保存并开始" : "保存词库") { save() }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .navigationTitle("导入词库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            }
            .onAppear {
                if name.isEmpty { name = initialName }
                if text.isEmpty { text = initialText }
            }
            .alert("导入词库", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
                Button("好") { issue = nil }
            } message: { Text(issue ?? "") }
        }
    }

    private func save() {
        do {
            let input = try VocabularyImport(name: name, text: text)
            practice.saveVocabulary(input.recalls, enroll: true)
            if let problem = practice.issue { issue = problem; return }
            let started = practice.englishSession?.current == nil
            if started {
                practice.beginVocabulary(input.recalls)
                if let problem = practice.issue { issue = problem; return }
            }
            completion(input.name, started && practice.englishSession?.current != nil)
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}
