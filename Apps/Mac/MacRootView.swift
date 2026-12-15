import SwiftUI
import LearningCore
import AICore
import PracticeCore

struct MacRootView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var ai: MacAIService
    @ObservedObject var annotations: AnnotationWorkspace
    @StateObject private var reader = ReaderController()
    @StateObject private var toast = ToastCenter()
    @State private var showsCourses = false
    @AppStorage("assistantVisible") private var showsAssistant = false
    @AppStorage("readerFontScale") private var readerFontScale = 1.0
    @AppStorage("readerLineHeight") private var readerLineHeight = 1.8
    @AppStorage("readerWidth") private var readerWidth = 46.0
    @AppStorage("settingsTab") private var settingsTab = "general"
    @Environment(\.openSettings) private var openSettings
    @State private var showsSearch = false
    @State private var pendingAnnotation: CourseAnnotation?
    @State private var removingCourse: CourseSource?
    @State private var searchIndex: CourseSearchIndex?
    @State private var searchIndexLoading = false
    @State private var indexedSnapshot: String?
    @State private var tocSections: [MacTOCSection] = []
    @State private var indexTask: Task<Void, Never>?
    @State private var assistantTab: MacAssistantTab = .ai
    @State private var sidebarSelection: MacSidebarSelection?
    @State private var readerLoadFailure: String?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @StateObject private var courseSync = MacCourseSyncService()
    @State private var syncSource: CourseSource?
    @AppStorage("appearance") private var appearance = AppearancePreference.system

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            MacSidebar(sources: model.library.sources,
                       selectedCourseID: model.library.selectedID,
                       syncing: model.syncing,
                       status: model.status,
                       lastSyncFailure: model.lastSyncFailure,
                       isLoadingTOC: model.selected != nil && model.snapshot == nil && model.lastSyncFailure == nil,
                       sections: tocSections,
                       selection: $sidebarSelection,
                       onAddCourse: { showsCourses = true },
                       onSelectCourse: { source in Task { await model.select(source) } },
                       onRefreshCourse: { source in
                           guard source.id == model.library.selectedID else { return }
                           Task { await model.refreshSelected() }
                       },
                       onRemoveCourse: { source in removingCourse = source },
                       onRetrySync: {
                           guard let source = model.selected else { return }
                           Task { await model.select(source) }
                       },
                       onOpen: { target in
                           guard let source = model.selected else { return }
                           open(target, source: source)
                       })
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
        } detail: {
            readerArea
        }
        .inspector(isPresented: $showsAssistant) {
            MacAssistantPanel(service: ai,
                              annotations: annotations,
                              courseID: model.selected?.id ?? "",
                              documentKind: reader.state?.documentKind ?? "",
                              documentPath: reader.state?.path ?? "",
                              tab: $assistantTab,
                              onOpenNote: { note in openNote(note) },
                              onEditNote: { note in pendingAnnotation = note },
                              onDeleteNote: { note in
                                  if annotations.delete(note) {
                                      toast.show("已删除笔记与标记", icon: "trash")
                                      reader.refreshAnnotations()
                                  }
                              },
                              onAsk: { question in askAboutCurrentPage(question) })
                .inspectorColumnWidth(min: 320, ideal: 380, max: 520)
        }
        .preferredColorScheme(appearance.scheme)
        .tint(StudyAppearance.accent)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    reader.send("back")
                } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(reader.state?.canBack != true)
                .help("后退（⌘[）")
                .accessibilityLabel("后退")
                Button {
                    reader.send("forward")
                } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(reader.state?.canForward != true)
                .help("前进（⌘]）")
                .accessibilityLabel("前进")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    if reader.state?.outline == true {
                        reader.send("outline")
                    } else {
                        reader.send("outlinePanel")
                    }
                } label: {
                    Image(systemName: "sidebar.right")
                }
                .disabled(reader.state?.hasDocument != true)
                .help("显示或隐藏本页目录（⇧⌘O）")
                .accessibilityLabel("本页目录")
                Button {
                    openCourseSync()
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
                .disabled(model.selected == nil || model.syncing)
                .help("同步课程（本地 Git 课程）")
                .accessibilityLabel("同步课程")
                Button {
                    if !showsAssistant { assistantTab = .ai }
                    withAnimation(.easeInOut(duration: 0.18)) { showsAssistant.toggle() }
                } label: {
                    Image(systemName: "text.bubble")
                }
                .help("显示或隐藏 AI 讲解（⌘K）")
                .accessibilityLabel("AI 讲解")
                Button {
                    showsSearch = true
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .help("在课程中搜索（⌘F）")
                .accessibilityLabel("搜索")
            }
        }
        .sheet(isPresented: $showsCourses) {
            CourseLibraryView(model: model, onOpenCourse: { source in
                Task { await model.select(source) }
            })
            .frame(width: 640, height: 600)
        }
        .sheet(item: $syncSource) { source in
            MacCourseSyncSheet(service: courseSync, source: source) {
                Task { await model.refreshSelected() }
            }
            .frame(width: 760, height: 620)
        }
        .sheet(isPresented: $showsSearch) {
            MacSearchView(index: searchIndex, loading: searchIndexLoading) { target in
                guard let source = model.selected else { return }
                open(target, source: source)
            }
        }
        .sheet(item: $pendingAnnotation) { item in
            AnnotationEditor(item: item)
                .environmentObject(annotations)
                .environmentObject(toast)
                .frame(minWidth: 500, minHeight: 540)
        }
        .alert("知序", isPresented: Binding(
            get: { model.issue != nil && !(model.snapshot != nil && model.issue == model.lastSyncFailure) },
            set: { if !$0 { model.issue = nil } }
        )) {
            Button("知道了") { model.issue = nil }
        } message: {
            Text(model.issue ?? "")
        }
        .alert("笔记", isPresented: Binding(get: { annotations.issue != nil }, set: { if !$0 { annotations.issue = nil } })) {
            Button("知道了") { annotations.issue = nil }
        } message: {
            Text(annotations.issue ?? "")
        }
        .confirmationDialog("移除课程及本机文件？", isPresented: Binding(
            get: { removingCourse != nil },
            set: { if !$0 { removingCourse = nil } }
        ), titleVisibility: .visible) {
            Button("移除", role: .destructive) {
                if let source = removingCourse {
                    removingCourse = nil
                    Task { await model.remove(source) }
                }
            }
            Button("取消", role: .cancel) { removingCourse = nil }
        } message: {
            Text("会删除离线课程副本，已保存的笔记不受影响。")
        }
        .task {
            #if DEBUG
            DebugControl.shared.attach(reader: reader, toast: toast)
            #endif
            reader.annotationData = { annotations.marks(courseID: model.selected?.id ?? "") }
            reader.onAnnotation = { ids in
                guard let id = ids.first.flatMap({ UUID(uuidString: $0) }),
                      let item = annotations.items.first(where: { $0.id == id }) else { return }
                pendingAnnotation = item
            }
            reader.onExplainSelection = { explainSelection() }
            reader.onAnnotateSelection = { annotateSelection() }
            reader.onHighlightSelection = { highlightSelection() }
            reader.onSearch = { showsSearch = true }
            reader.onAnnotationStatus = { ids in
                let next = Set(ids)
                if annotations.unresolved != next { annotations.unresolved = next }
            }
            await model.start()
            reader.refreshAnnotations()
        }
        .onReceive(annotations.$items) { _ in
            Task { @MainActor in reader.refreshAnnotations() }
        }
        .onChange(of: model.snapshot?.id, initial: true) {
            readerLoadFailure = nil
            buildIndexes()
        }
        .onChange(of: reader.ready) { _, ready in
            if ready { readerLoadFailure = nil }
        }
        .onChange(of: model.library.selectedID) { _, id in
            reader.reset()
            sidebarSelection = id.map(MacSidebarSelection.course)
        }
        .onChange(of: reader.state?.path) { _, path in
            guard let path, let state = reader.state, state.hasDocument else { return }
            let value = MacSidebarSelection.document(kind: state.documentKind ?? "note", path: path)
            if sidebarSelection != value { sidebarSelection = value }
        }
        .onChange(of: readerFontScale) { reader.reloadTypography() }
        .onChange(of: readerLineHeight) { reader.reloadTypography() }
        .onChange(of: readerWidth) { reader.reloadTypography() }
        .focusedSceneValue(\.readerActions, readerActions)
    }

    private var readerActions: MacReaderActions {
        MacReaderActions(
            addCourse: {
                guard pendingAnnotation == nil, !showsSearch, !showsCourses else { return }
                showsCourses = true
            },
            search: {
                guard pendingAnnotation == nil, !showsSearch, !showsCourses else { return }
                showsSearch = true
            },
            toggleAssistant: {
                guard pendingAnnotation == nil, !showsSearch, !showsCourses else { return }
                if !showsAssistant {
                    assistantTab = .ai
                    withAnimation(.easeInOut(duration: 0.18)) { showsAssistant = true }
                } else if assistantTab == .notes {
                    assistantTab = .ai
                } else {
                    withAnimation(.easeInOut(duration: 0.18)) { showsAssistant = false }
                }
            },
            syncCourse: { openCourseSync() },
            back: { reader.send("back") },
            forward: { reader.send("forward") },
            previousDocument: { reader.send("previous") },
            nextDocument: { reader.send("next") },
            toggleImmersive: { reader.send("immersive") },
            toggleFocusParagraph: { reader.send("focusParagraph") },
            openGlossary: { reader.send("glossary") },
            openCounterpart: { reader.send("counterpart") },
            toggleOutline: {
                if reader.state?.outline == true, reader.state?.panel != "graph" {
                    reader.send("outline")
                } else {
                    reader.send("outlinePanel")
                }
            },
            annotateSelection: {
                guard pendingAnnotation == nil, !showsSearch, !showsCourses else { return }
                annotateSelection()
            },
            highlightSelection: {
                guard pendingAnnotation == nil, !showsSearch, !showsCourses else { return }
                highlightSelection()
            },
            adjustFontScale: { delta in
                let defaults = UserDefaults.standard
                let current = defaults.object(forKey: "readerFontScale") as? Double ?? 1
                defaults.set(min(1.4, max(0.8, current + delta)), forKey: "readerFontScale")
                reader.reloadTypography()
            },
            resetTypography: {
                let defaults = UserDefaults.standard
                defaults.set(1.0, forKey: "readerFontScale")
                defaults.set(1.8, forKey: "readerLineHeight")
                defaults.set(46.0, forKey: "readerWidth")
                reader.reloadTypography()
                reader.send("resetZoom")
            },
            openReaderSettings: {
                settingsTab = "reading"
                openSettings()
            },
            canGoBack: reader.state?.canBack == true,
            canGoForward: reader.state?.canForward == true,
            hasDocument: reader.state?.hasDocument == true,
            outlineOpen: reader.state?.outline == true && reader.state?.panel != "graph",
            canSyncCourse: model.selected != nil && !model.syncing,
            counterpartTitle: reader.state?.counterpart ?? ""
        )
    }

    @ViewBuilder private var readerArea: some View {
        if let snapshot = model.snapshot, let source = model.selected {
            ZStack {
                ReaderSurface(snapshot: snapshot, sourceID: source.id,
                              legacy: model.legacyReadingState, legacyState: model.legacyState,
                              controller: reader, onError: { readerLoadFailure = $0 })
                    .id(source.id + snapshot.id)
                if let failure = readerLoadFailure {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 30))
                            .foregroundStyle(.secondary)
                        Text("阅读器加载失败")
                            .font(.headline)
                        Text(failure)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                        Button("重试") {
                            readerLoadFailure = nil
                            reader.reload()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background)
                } else if !reader.ready {
                    ProgressView()
                        .controlSize(.large)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.background)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.15), value: reader.ready)
            .navigationTitle(reader.state?.title ?? source.title)
            .navigationSubtitle(source.title)
        } else if let source = model.selected {
            if !model.syncing, let failure = model.lastSyncFailure {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 30))
                        .foregroundStyle(.secondary)
                    Text("课程加载失败")
                        .font(.headline)
                    Text(failure)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                    Button("重试") { Task { await model.refreshSelected() } }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(source.title)
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(model.status)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(source.title)
            }
        } else {
            ContentUnavailableView {
                Label("开始阅读", systemImage: "books.vertical")
            } description: {
                Text("添加 GitHub 仓库、本地文件夹或 iCloud Drive 课程。")
            } actions: {
                Button("添加课程") { showsCourses = true }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private func buildIndexes() {
        indexTask?.cancel()
        guard let snapshot = model.snapshot else {
            indexedSnapshot = nil
            tocSections = []
            searchIndex = nil
            searchIndexLoading = false
            return
        }
        guard indexedSnapshot != snapshot.id else { return }
        let id = snapshot.id
        searchIndex = nil
        searchIndexLoading = true
        indexTask = Task { @MainActor in
            async let search = MacSearchIndexLoader.load(from: snapshot)
            let sections = try? await BackgroundWork.run { () -> [MacTOCSection] in
                guard let data = snapshot.course.indices["index.json"] else { throw ReaderError.invalidIndex }
                let navigation = try CourseNavigationIndex(data: data)
                return snapshot.course.manifest.sections.map { section in
                    MacTOCSection(id: section.kind.rawValue + ":" + section.path,
                                  title: section.title,
                                  nodes: navigation.tree(kind: section.kind, sectionRoot: section.path))
                }
            }
            let index = await search
            guard !Task.isCancelled, model.snapshot?.id == id else { return }
            searchIndex = index
            searchIndexLoading = false
            tocSections = sections ?? []
            indexedSnapshot = id
            if sections == nil { model.issue = ReaderError.invalidIndex.localizedDescription }
        }
    }

    private func open(_ target: ReaderDocumentTarget, source: CourseSource) {
        if reader.state?.path == target.path, reader.state?.documentKind == target.kind.rawValue, target.anchor.isEmpty {
            return
        }
        if reader.loadedSourceID == source.id, reader.loadedSnapshotID == model.snapshot?.id, reader.state != nil {
            reader.open(target)
        } else {
            reader.pendingOpen = (source.id, target)
        }
    }

    private func openNote(_ note: CourseAnnotation) {
        guard let kind = DocumentKind(rawValue: note.source.kind) else { return }
        reader.open(ReaderDocumentTarget(kind: kind, path: note.source.path, anchor: note.source.anchor))
    }

    private func openCourseSync() {
        guard let source = model.selected else { return }
        guard source.localPath != nil else {
            toast.show("GitHub 来源课程暂不支持推送；请在课程库中刷新。", icon: "info.circle")
            return
        }
        courseSync.reset()
        syncSource = source
    }

    private func explainSelection() {
        Task {
            do {
                let detail = try await reader.selectionDetail()
                guard !detail.text.isEmpty, let course = model.selected, let state = reader.state else {
                    toast.show("请先在正文中选中文字", icon: "text.cursor")
                    return
                }
                let document = ai.settings.includeDocumentByDefault ? (try? await reader.articleText()) ?? "" : ""
                let source = StudySource(courseID: course.id, kind: state.documentKind ?? "note", path: state.path,
                                         anchor: detail.anchor,
                                         fingerprint: StudySource.hash(document.isEmpty ? detail.text : document))
                let material = AIMaterial(title: state.title, text: detail.text, document: document,
                                          source: source, chapter: AIMessage.Chapter(source: source, title: state.title))
                ai.explain(material, includeDocument: !document.isEmpty)
                assistantTab = .ai
                withAnimation(.easeInOut(duration: 0.18)) { showsAssistant = true }
            } catch {
                model.issue = error.localizedDescription
            }
        }
    }

    private func askAboutCurrentPage(_ question: String) -> Bool {
        guard let course = model.selected else {
            toast.show("请先打开一篇课程文档", icon: "doc.text")
            return false
        }
        let state = reader.state
        let title = state?.title ?? course.title
        let kind = state?.documentKind ?? ""
        let path = state?.path ?? ""
        Task {
            let document = ai.settings.includeDocumentByDefault ? (try? await reader.articleText()) ?? "" : ""
            let source = path.isEmpty ? nil : StudySource(courseID: course.id, kind: kind, path: path, anchor: "",
                                                          fingerprint: StudySource.hash(document.isEmpty ? title : document))
            _ = ai.ask(question, document: document, title: title, source: source)
        }
        assistantTab = .ai
        return true
    }

    private func highlightSelection() {
        Task {
            do {
                let detail = try await reader.selectionDetail()
                guard !detail.text.isEmpty, let course = model.selected, let state = reader.state else {
                    toast.show("请先在正文中选中文字", icon: "text.cursor")
                    return
                }
                var item = CourseAnnotation(source: StudySource(courseID: course.id, kind: state.documentKind ?? "note",
                                                               path: state.path, anchor: detail.anchor),
                                            quote: detail.text)
                item.prefix = detail.prefix
                item.suffix = detail.suffix
                if annotations.save(item) {
                    toast.show("已高亮", icon: "highlighter")
                    reader.refreshAnnotations()
                }
            } catch {
                model.issue = error.localizedDescription
            }
        }
    }

    private func annotateSelection() {
        Task {
            do {
                let detail = try await reader.selectionDetail()
                guard !detail.text.isEmpty, let course = model.selected, let state = reader.state else {
                    toast.show("请先在正文中选中文字", icon: "text.cursor")
                    return
                }
                var item = CourseAnnotation(source: StudySource(courseID: course.id, kind: state.documentKind ?? "note",
                                                               path: state.path, anchor: detail.anchor),
                                            quote: detail.text)
                item.prefix = detail.prefix
                item.suffix = detail.suffix
                pendingAnnotation = item
            } catch {
                model.issue = error.localizedDescription
            }
        }
    }
}
