import SwiftUI
import AppKit
import LearningCore
import AICore
import PracticeCore
import WebContent

private enum MacReadingMode: String {
    case course, pdf, web
}

struct MacRootView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var ai: MacAIService
    @ObservedObject var annotations: AnnotationWorkspace
    @EnvironmentObject private var relay: MacRelayService
    @EnvironmentObject private var personalSync: MacPersonalSyncService
    @StateObject private var reader = ReaderController()
    @StateObject private var toast = ToastCenter()
    @StateObject private var pdf: MacPDFWorkspace
    @StateObject private var web: MacWebWorkspace
    @State private var showsCourses = false
    @State private var showsTaskCenter = false
    @State private var glossaryCatalog: CourseGlossaryCatalog?
    @State private var vocabularyCatalog: CourseVocabularyCatalog?
    @State private var termPresentation: MacTermPresentation?
    @AppStorage("assistantVisible") private var showsAssistant = true
    @AppStorage("macReadingMode") private var readingModeRaw = MacReadingMode.course.rawValue
    @AppStorage("macSidebarVisible") private var showsSidebar = true
    @AppStorage("settingsTab") private var settingsTab = "general"
    @Environment(\.openSettings) private var openSettings
    @State private var showsSearch = false
    @State private var showsAddCourse = false
    @State private var assistantDraft = ""
    @State private var assistantHintLevel: AIHintTier?
    @State private var pageExcerpt = ""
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
    @StateObject private var courseSync = MacCourseSyncService()
    @State private var syncSource: CourseSource?
    @State private var outlineAutoOpened = false
    @State private var tabBeforeOutline: MacAssistantTab = .ai
    @State private var outlineIssue: String?
    @State private var typographyReloadTask: Task<Void, Never>?
    @AppStorage("appearance") private var appearance = AppearancePreference.system

    init(model: ReaderModel, ai: MacAIService, annotations: AnnotationWorkspace) {
        _model = ObservedObject(wrappedValue: model)
        _ai = ObservedObject(wrappedValue: ai)
        _annotations = ObservedObject(wrappedValue: annotations)
        _pdf = StateObject(wrappedValue: MacPDFWorkspace(ai: ai))
        _web = StateObject(wrappedValue: MacWebWorkspace())
    }

    private var pdfMode: Bool { readingModeRaw == MacReadingMode.pdf.rawValue }
    private var webMode: Bool { readingModeRaw == MacReadingMode.web.rawValue }
    private var pdfPageTotal: Int { max(pdf.pageCount, 1) }

    var body: some View {
        VStack(spacing: 0) {
            titlebar
            HStack(spacing: 0) {
                if showsSidebar {
                    sidebarColumn
                }
                detailColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if showsAssistant {
                    inspectorColumn
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudyAppearance.macPaper)
        .ignoresSafeArea(.container, edges: .top)
        .navigationTitle(windowTitle)
        .preferredColorScheme(appearance.scheme)
        .tint(StudyAppearance.primaryFill)
        .sheet(isPresented: $showsCourses) {
            CourseLibraryView(model: model, onOpenCourse: { source in
                Task { await model.select(source) }
            })
            .frame(width: 640, height: 600)
        }
        .sheet(isPresented: $showsAddCourse) {
            AddCourseView(model: model, onAccepted: { _ in showsAddCourse = false })
                .frame(width: 520, height: 560)
        }
        .sheet(isPresented: $showsTaskCenter) {
            MacTaskCenterView(relay: relay, ai: ai)
                .frame(minWidth: 960, minHeight: 660)
        }
        .sheet(item: $syncSource) { source in
            MacCourseSyncSheet(service: courseSync, source: source) {
                Task { await model.refreshSelected() }
            }
            .frame(width: 760, height: 620)
        }
        .sheet(isPresented: $showsSearch) {
            MacSearchView(index: searchIndex, loading: searchIndexLoading,
                          recent: reader.state?.history ?? [],
                          courseTitle: model.selected?.title ?? "") { target in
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
        .sheet(item: $pdf.annotationEditor) { request in
            MacPDFAnnotationEditorSheet(request: request,
                                        onSave: { annotation in
                                            pdf.saveTextAnnotation(annotation, isNew: request.isNew)
                                        },
                                        onCancel: { pdf.annotationEditor = nil },
                                        onDelete: { id in pdf.deleteTextAnnotation(id) })
        }
        .sheet(item: $web.importChoice) { choice in
            MacWebImportPickerSheet(choice: choice,
                                    onChoose: { entry in web.acceptImport(choice, entry: entry) },
                                    onCancel: { web.cancelImportChoice() })
                .frame(width: 440, height: 380)
                .onDisappear { web.finishImportChoicePresentation() }
        }
        .sheet(item: $termPresentation) { presentation in
            MacTermLookupSheet(presentation: presentation, onOpenNote: { target in
                termPresentation = nil
                if let source = model.selected {
                    open(target, source: source)
                }
            })
            .frame(width: 580, height: 560)
        }
        .alert("知序", isPresented: modelIssuePresented) {
            Button("知道了") { model.issue = nil }
        } message: {
            Text(model.issue ?? "")
        }
        .alert("笔记", isPresented: annotationsIssuePresented) {
            Button("知道了") { annotations.issue = nil }
        } message: {
            Text(annotations.issue ?? "")
        }
        .alert("PDF", isPresented: pdfIssuePresented) {
            Button("知道了") { pdf.openError = nil }
        } message: {
            Text(pdf.openError ?? "")
        }
        .alert("网页", isPresented: webIssuePresented) {
            Button("知道了") { web.issue = nil }
        } message: {
            Text(web.issue ?? "")
        }
        .confirmationDialog("移除课程及本机文件？", isPresented: removingCoursePresented, titleVisibility: .visible) {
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
            if pdfMode {
                if !showsAssistant { showsAssistant = true }
                pdf.restoreLastFileIfNeeded()
            }
            if webMode, !showsAssistant { showsAssistant = true }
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
            reader.onContextualSelection = { contextualizeSelection() }
            reader.onAnnotateSelection = { annotateSelection() }
            reader.onHighlightSelection = { highlightSelection() }
            reader.onSearch = { showsSearch = true }
            web.annotationData = { annotations.marks(kind: "html") }
            web.onAnnotation = { ids in
                guard let id = ids.first.flatMap({ UUID(uuidString: $0) }),
                      let item = annotations.items.first(where: { $0.id == id }) else { return }
                web.clearSelection()
                pendingAnnotation = item
            }
            reader.onAnnotationStatus = { ids in
                let next = Set(ids)
                if annotations.unresolved != next { annotations.unresolved = next }
            }
            reader.onGlossary = { ids in openGlossary(ids) }
            reader.onVocabulary = { ids in openVocabulary(ids) }
            relay.updateCourses(model.library.sources)
            await model.start()
            relay.updateCourses(model.library.sources)
            reader.refreshAnnotations()
        }
        .onChange(of: model.library.sources.map(\.id)) { _, _ in
            relay.updateCourses(model.library.sources)
        }
        .onReceive(annotations.$items) { _ in
            Task { @MainActor in reader.refreshAnnotations() }
            web.refreshAnnotations()
        }
        .onChange(of: model.snapshot?.id, initial: true) {
            readerLoadFailure = nil
            pageExcerpt = ""
            buildIndexes()
            loadTermCatalogs()
        }
        .onChange(of: reader.ready) { _, ready in
            if ready {
                readerLoadFailure = nil
                refreshPageExcerpt()
            }
        }
        .onChange(of: model.library.selectedID) { _, id in
            reader.reset()
            sidebarSelection = id.map(MacSidebarSelection.course)
            ai.clearConversation()
            pageExcerpt = ""
        }
        .onChange(of: reader.state?.path) { _, _ in
            outlineIssue = nil
            syncSidebarSelectionToReader()
            let state = reader.state
            ai.clearConversationIfStale(courseID: model.selected?.id ?? "",
                                        kind: state?.documentKind ?? "",
                                        path: state?.path ?? "")
            pageExcerpt = ""
            if reader.ready { refreshPageExcerpt() }
        }
        .onChange(of: tocSections.map(\.id)) { _, _ in
            syncSidebarSelectionToReader()
        }
        .onChange(of: reader.state?.hasDocument) { _, has in
            if has != true { closeOutlineForMissingDocument() }
        }
        .onChange(of: web.annotationPath) { _, path in
            guard webMode, !path.isEmpty else { return }
            ai.clearConversationIfStale(courseID: "local-html", kind: "html", path: path)
        }
        .onChange(of: assistantTab) { _, value in
            if value != .outline { outlineAutoOpened = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: ReaderTypographySettings.didChangeNotification)) { _ in
            scheduleTypographyReload()
        }
        .onChange(of: ai.settings) { _, settings in
            if pdfMode { pdf.refreshSuggestions() }
            if settings.includeDocumentByDefault {
                refreshPageExcerpt()
            } else {
                pageExcerpt = ""
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            pdf.flushPendingSave()
            web.deactivate()
            Task { await personalSync.sync(automatic: true) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await personalSync.sync(automatic: true) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
            Task { await personalSync.sync(automatic: true) }
        }
        .task {
            await personalSync.sync(automatic: true)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                if Task.isCancelled { return }
                await personalSync.sync(automatic: true)
            }
        }
        .onDisappear {
            pdf.flushPendingSave()
            web.deactivate()
        }
        .focusedSceneValue(\.readerActions, readerActions)
    }

    private var readerActions: MacReaderActions {
        MacReaderActions(
            addCourse: {
                guard pendingAnnotation == nil, !showsSearch, !showsCourses, !showsAddCourse else { return }
                showsAddCourse = true
            },
            search: {
                guard pendingAnnotation == nil, !showsSearch, !showsCourses, !showsAddCourse else { return }
                showsSearch = true
            },
            toggleAssistant: {
                guard pendingAnnotation == nil, !showsSearch, !showsCourses, !showsAddCourse else { return }
                toggleAssistantPanel()
            },
            syncCourse: { openCourseSync() },
            back: {
                if webMode { web.goBack() } else { reader.send("back") }
            },
            forward: {
                if webMode { web.goForward() } else { reader.send("forward") }
            },
            previousDocument: { reader.send("previous") },
            nextDocument: { reader.send("next") },
            toggleImmersive: { reader.send("immersive") },
            toggleFocusParagraph: { reader.send("focusParagraph") },
            openGlossary: { reader.send("glossary") },
            openCounterpart: { reader.send("counterpart") },
            toggleOutline: { toggleOutlinePanel() },
            contextualSelection: {
                guard pendingAnnotation == nil, !showsSearch, !showsCourses else { return }
                contextualizeSelection()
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
                let current = ReaderTypographySettings.load()
                let next = ReaderTypography(scale: current.scale + delta,
                                            lineHeight: current.lineHeight,
                                            width: current.width).normalized
                guard next != current else { return }
                ReaderTypographySettings.save(next)
                ReaderTypographySettings.postDidChange()
                scheduleTypographyReload()
            },
            resetTypography: {
                let current = ReaderTypographySettings.load()
                let defaults = ReaderTypography.platformDefaults
                ReaderTypographySettings.save(defaults)
                if current != defaults {
                    ReaderTypographySettings.postDidChange()
                    scheduleTypographyReload(immediate: true)
                }
                reader.send("resetZoom")
            },
            openReaderSettings: {
                settingsTab = "reading"
                openSettings()
            },
            openDocument: {
                guard pendingAnnotation == nil, !showsSearch, !showsCourses, !showsAddCourse else { return }
                if pdfMode {
                    pdf.choosePDF()
                } else if webMode {
                    web.chooseLocalHTML(folder: false)
                } else {
                    showsAddCourse = true
                }
            },
            openPDF: { enterPDFMode() },
            openWeb: { enterWebMode() },
            exitPDF: {
                if webMode { exitWebMode() } else { exitPDFMode() }
            },
            togglePDFCapture: {
                guard pdfMode else { return }
                pdf.toggleCapture()
            },
            togglePDFAnnotation: {
                guard pdfMode else { return }
                pdf.toggleAnnotationMode()
            },
            canGoBack: webMode ? web.canGoBack : (reader.state?.canBack == true && !pdfMode),
            canGoForward: webMode ? web.canGoForward : (reader.state?.canForward == true && !pdfMode),
            hasDocument: reader.state?.hasDocument == true && !pdfMode && !webMode,
            outlineOpen: outlineVisible,
            canSyncCourse: model.selected != nil && !model.syncing && !pdfMode && !webMode,
            counterpartTitle: pdfMode || webMode ? "" : reader.state?.counterpart ?? "",
            isPDFMode: pdfMode,
            isWebMode: webMode
        )
    }

    private var modelIssuePresented: Binding<Bool> {
        Binding(get: { model.issue != nil && !(model.snapshot != nil && model.issue == model.lastSyncFailure) },
                set: { if !$0 { model.issue = nil } })
    }

    private var annotationsIssuePresented: Binding<Bool> {
        Binding(get: { annotations.issue != nil }, set: { if !$0 { annotations.issue = nil } })
    }

    private var pdfIssuePresented: Binding<Bool> {
        Binding(get: { pdf.openError != nil && pdf.document != nil }, set: { if !$0 { pdf.openError = nil } })
    }

    private var webIssuePresented: Binding<Bool> {
        Binding(get: { web.issue != nil }, set: { if !$0 { web.issue = nil } })
    }

    private var removingCoursePresented: Binding<Bool> {
        Binding(get: { removingCourse != nil }, set: { if !$0 { removingCourse = nil } })
    }

    private var windowTitle: String {
        if pdfMode {
            let name = pdf.file?.displayName ?? ""
            return name.isEmpty ? "单文件 PDF" : name
        }
        if webMode {
            let name = web.displayTitle
            return name.isEmpty ? "网页阅读" : name
        }
        if let title = reader.state?.title, !title.isEmpty { return title }
        return model.selected?.title ?? "知序"
    }

    @ViewBuilder private var sidebarColumn: some View {
        if pdfMode {
            MacPDFSidebarView(pdf: pdf)
                .frame(width: 220)
        } else if webMode {
            MacWebSidebarView(web: web)
                .frame(width: 220)
        } else {
            MacSidebar(sources: model.library.sources,
                       selectedCourseID: model.library.selectedID,
                       syncing: model.syncing,
                       status: model.status,
                       lastSyncFailure: model.lastSyncFailure,
                       isLoadingTOC: model.selected != nil && model.snapshot == nil && model.lastSyncFailure == nil,
                       sections: tocSections,
                       selection: $sidebarSelection,
                       onOpenTasks: { showsTaskCenter = true },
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
                       },
                       onOpenPDF: { enterPDFMode() },
                       onOpenWeb: { enterWebMode() })
                .frame(width: 220)
        }
    }

    @ViewBuilder private var detailColumn: some View {
        if pdfMode {
            MacPDFReaderArea(pdf: pdf,
                             onExplainSelection: {
                                 guard let selection = pdf.textSelection else { return }
                                 explainPDFSelection(selection, action: .explain, lowReasoning: false)
                             },
                             onContextualSelection: { contextualizeSelection() })
        } else if webMode {
            MacWebReaderArea(web: web,
                             onExplainSelection: {
                                 guard let selection = web.textSelection else { return }
                                 explainWebSelection(selection, action: .explain, lowReasoning: false)
                             },
                             onContextualSelection: { contextualizeSelection() },
                             onHighlight: { selection in addWebAnnotation(selection, note: false) },
                             onAnnotate: { selection in addWebAnnotation(selection, note: true) })
        } else {
            readerArea
        }
    }

    @ViewBuilder private var inspectorColumn: some View {
        if pdfMode {
            MacPDFAssistantPanel(pdf: pdf, ai: ai, onOpenAISettings: {
                settingsTab = "ai"
                openSettings()
            })
            .frame(width: 330)
        } else if webMode {
            MacAssistantPanel(service: ai,
                              annotations: annotations,
                              courseID: "local-html",
                              documentKind: "html",
                              documentPath: web.annotationPath,
                              tab: $assistantTab,
                              draft: $assistantDraft,
                              hintLevel: $assistantHintLevel,
                              pageExcerpt: ai.settings.includeDocumentByDefault ? web.pageText : "",
                              onOpenNote: { note in openWebNote(note) },
                              onEditNote: { note in pendingAnnotation = note },
                              onDeleteNote: { note in
                                  if annotations.delete(note) {
                                      toast.show("已删除笔记与标记", icon: "trash")
                                      web.refreshAnnotations()
                                  }
                              },
                              onAsk: { question, hintLevel, reasoning in
                                  askAboutWeb(question, hintLevel: hintLevel, reasoning: reasoning)
                              },
                              onOpenCitation: { citation in openWebCitation(citation) },
                              outlineItems: [],
                              outlineTitle: web.displayTitle,
                              onSelectOutline: { _ in })
                .frame(width: 330)
        } else {
            MacAssistantPanel(service: ai,
                              annotations: annotations,
                              courseID: model.selected?.id ?? "",
                              documentKind: reader.state?.documentKind ?? "",
                              documentPath: reader.state?.path ?? "",
                              tab: $assistantTab,
                              draft: $assistantDraft,
                              hintLevel: $assistantHintLevel,
                              pageExcerpt: pageExcerpt,
                              onOpenNote: { note in openNote(note) },
                              onEditNote: { note in pendingAnnotation = note },
                              onDeleteNote: { note in
                                  if annotations.delete(note) {
                                      toast.show("已删除笔记与标记", icon: "trash")
                                      reader.refreshAnnotations()
                                  }
                              },
                              onAsk: { question, hintLevel, reasoning in
                                  askAboutCurrentPage(question, hintLevel: hintLevel, reasoning: reasoning)
                              },
                              onOpenCitation: { citation in openCitation(citation) },
                              outlineItems: reader.state?.outlineItems ?? [],
                              outlineActiveID: reader.state?.activeOutlineID,
                              outlineTitle: reader.state?.title ?? "",
                              outlineIssue: outlineIssue,
                              onSelectOutline: { anchor in selectOutlineHeading(anchor) },
                              onDismissOutlineIssue: { outlineIssue = nil })
                .frame(width: 330)
        }
    }

    private var titlebar: some View {
        ZStack {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                StudyAppearance.macTitlebar
            }
            .overlay(alignment: .bottom) {
                Rectangle().fill(StudyAppearance.macHair).frame(height: 1)
            }

            Text(windowTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(StudyAppearance.appInkStrong)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 360)
                .allowsHitTesting(false)

            HStack(spacing: 2) {
                if pdfMode {
                    MacTitlebarButton(systemImage: "book.closed",
                                      help: "返回课程阅读（⌘1）",
                                      accessibilityLabel: "返回课程阅读") { exitPDFMode() }
                } else if webMode {
                    MacTitlebarButton(systemImage: "book.closed",
                                      help: "返回课程阅读（⌘1）",
                                      accessibilityLabel: "返回课程阅读") { exitWebMode() }
                    MacTitlebarButton(systemImage: "chevron.left",
                                      disabled: !web.canGoBack,
                                      help: "后退（⌘[）",
                                      accessibilityLabel: "后退") { web.goBack() }
                    MacTitlebarButton(systemImage: "chevron.right",
                                      disabled: !web.canGoForward,
                                      help: "前进（⌘]）",
                                      accessibilityLabel: "前进") { web.goForward() }
                    MacTitlebarButton(systemImage: "arrow.clockwise",
                                      disabled: web.source == nil,
                                      help: "刷新网页",
                                      accessibilityLabel: "刷新网页") { web.reload() }
                } else {
                    MacTitlebarButton(systemImage: "chevron.left",
                                      disabled: reader.state?.canBack != true,
                                      help: "后退（⌘[）",
                                      accessibilityLabel: "后退") { reader.send("back") }
                    MacTitlebarButton(systemImage: "chevron.right",
                                      disabled: reader.state?.canForward != true,
                                      help: "前进（⌘]）",
                                      accessibilityLabel: "前进") { reader.send("forward") }
                }
                Spacer(minLength: 12)
                if pdfMode {
                    pdfPageControls
                    MacTitlebarButton(systemImage: "sidebar.left",
                                      active: showsSidebar,
                                      help: showsSidebar ? "隐藏侧栏" : "显示侧栏",
                                      accessibilityLabel: "侧栏",
                                      accessibilityValue: showsSidebar ? "已显示" : "已隐藏") {
                        showsSidebar.toggle()
                    }
                    MacTitlebarButton(systemImage: pdf.annotationMode ? "xmark" : "highlighter",
                                      title: "标注",
                                      active: pdf.annotationMode,
                                      disabled: pdf.document == nil,
                                      help: pdf.annotationMode ? "退出连续标注模式（Esc）" : "进入连续标注模式：拖选文字自动高亮或下划线（⇧⌘3）",
                                      accessibilityLabel: "标注模式",
                                      accessibilityValue: pdf.annotationMode ? "已开启" : "未激活") {
                        pdf.toggleAnnotationMode()
                    }
                    MacTitlebarButton(systemImage: pdf.captureMode ? "xmark" : "crop",
                                      title: "截图问 AI",
                                      active: pdf.captureMode,
                                      disabled: pdf.document == nil,
                                      help: pdf.captureMode ? "取消框选（Esc）" : "框选页面区域并问 AI（⇧⌘2）",
                                      accessibilityLabel: "截图问 AI",
                                      accessibilityValue: pdf.captureMode ? "框选中" : "未激活") {
                        pdf.toggleCapture()
                    }
                    MacTitlebarButton(systemImage: "text.bubble",
                                      active: showsAssistant,
                                      help: "显示或隐藏 AI 问答（⌘K）",
                                      accessibilityLabel: "AI 问答",
                                      accessibilityValue: showsAssistant ? "已打开" : "已关闭") {
                        toggleAssistantPanel()
                    }
                } else if webMode {
                    MacTitlebarButton(systemImage: "sidebar.left",
                                      active: showsSidebar,
                                      help: showsSidebar ? "隐藏侧栏" : "显示侧栏",
                                      accessibilityLabel: "侧栏",
                                      accessibilityValue: showsSidebar ? "已显示" : "已隐藏") {
                        withAnimation(.easeInOut(duration: 0.18)) { showsSidebar.toggle() }
                    }
                    MacTitlebarButton(systemImage: "text.bubble",
                                      active: showsAssistant,
                                      help: "显示或隐藏 AI 讲解（⌘K）",
                                      accessibilityLabel: "AI 讲解",
                                      accessibilityValue: showsAssistant ? "已打开" : "已关闭") {
                        toggleAssistantPanel()
                    }
                } else {
                    MacTitlebarButton(systemImage: "sidebar.left",
                                      active: showsSidebar,
                                      help: showsSidebar ? "隐藏侧栏" : "显示侧栏",
                                      accessibilityLabel: "侧栏",
                                      accessibilityValue: showsSidebar ? "已显示" : "已隐藏") {
                        withAnimation(.easeInOut(duration: 0.18)) { showsSidebar.toggle() }
                    }
                    MacTitlebarButton(systemImage: "sidebar.right",
                                      active: outlineVisible,
                                      disabled: reader.state?.hasDocument != true,
                                      help: outlineVisible ? "隐藏本页目录（⇧⌘O）" : "显示本页目录（⇧⌘O）",
                                      accessibilityLabel: "本页目录",
                                      accessibilityValue: outlineVisible ? "已显示" : "已隐藏") {
                        toggleOutlinePanel()
                    }
                    MacTitlebarButton(systemImage: "arrow.triangle.2.circlepath",
                                      disabled: model.selected == nil || model.syncing,
                                      help: "同步课程（本地 Git 课程）",
                                      accessibilityLabel: "同步课程") {
                        openCourseSync()
                    }
                    MacTitlebarButton(systemImage: "text.bubble",
                                      active: showsAssistant,
                                      help: "显示或隐藏 AI 讲解（⌘K）",
                                      accessibilityLabel: "AI 讲解",
                                      accessibilityValue: showsAssistant ? "已打开" : "已关闭") {
                        toggleAssistantPanel()
                    }
                    MacTitlebarButton(systemImage: "magnifyingglass",
                                      help: "在课程中搜索（⌘F）",
                                      accessibilityLabel: "搜索") {
                        showsSearch = true
                    }
                }
            }
            .padding(.leading, 84)
            .padding(.trailing, 12)
        }
        .frame(height: 46)
        .background {
            ZStack {
                MacWindowDragView()
                MacTrafficLightAligner()
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
            }
        }
    }

    private var pdfPageControls: some View {
        let canBack = pdf.document != nil && pdf.currentPageIndex > 0
        let canNext = pdf.document != nil && pdf.currentPageIndex < max(pdf.pageCount - 1, 0)
        return HStack(spacing: 1) {
            MacTitlebarButton(systemImage: "chevron.left",
                              disabled: !canBack,
                              help: "上一页",
                              accessibilityLabel: "上一页") {
                pdf.goToPage(pdf.currentPageIndex - 1)
            }
            Text(verbatim: "\(pdf.currentPageNumber) / \(pdfPageTotal)")
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(StudyAppearance.appMuted)
                .frame(minWidth: 42)
                .accessibilityLabel("第 \(pdf.currentPageNumber) 页，共 \(pdfPageTotal) 页")
            MacTitlebarButton(systemImage: "chevron.right",
                              disabled: !canNext,
                              help: "下一页",
                              accessibilityLabel: "下一页") {
                pdf.goToPage(pdf.currentPageIndex + 1)
            }
        }
        .padding(.trailing, 4)
    }

    private var outlineVisible: Bool {
        showsAssistant && assistantTab == .outline && !pdfMode && !webMode
    }

    private func scheduleTypographyReload(immediate: Bool = false) {
        typographyReloadTask?.cancel()
        if immediate {
            typographyReloadTask = nil
            reader.reloadTypography()
            return
        }
        typographyReloadTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            reader.reloadTypography()
        }
    }

    private func syncSidebarSelectionToReader() {
        guard let path = reader.state?.path, let state = reader.state, state.hasDocument else { return }
        let kindRaw = state.documentKind ?? "note"
        if let kind = DocumentKind(rawValue: kindRaw), tocContains(kind: kind, path: path) {
            let value = MacSidebarSelection.document(kind: kindRaw, path: path)
            if sidebarSelection != value { sidebarSelection = value }
        } else if let id = model.library.selectedID {
            let value = MacSidebarSelection.course(id)
            if sidebarSelection != value { sidebarSelection = value }
        }
    }

    private func tocContains(kind: DocumentKind, path: String) -> Bool {
        func search(_ nodes: [CourseNavigationNode]) -> Bool {
            for node in nodes {
                if let item = node.item {
                    if item.target.kind == kind, item.target.path == path { return true }
                } else if search(node.children ?? []) {
                    return true
                }
            }
            return false
        }
        return tocSections.contains { search($0.nodes) }
    }

    private func enterPDFMode() {
        guard !pdfMode else { return }
        if webMode { web.deactivate() }
        ai.clearConversation()
        readingModeRaw = MacReadingMode.pdf.rawValue
        if !showsAssistant { showsAssistant = true }
        showsSidebar = true
        assistantTab = .ai
        pdf.restoreLastFileIfNeeded()
    }

    private func exitPDFMode() {
        guard pdfMode else { return }
        pdf.deactivate()
        ai.clearConversation()
        readingModeRaw = MacReadingMode.course.rawValue
        showsSidebar = true
        assistantTab = .ai
        if let id = model.library.selectedID { sidebarSelection = .course(id) }
    }

    private func enterWebMode() {
        guard !webMode else { return }
        if pdfMode { pdf.deactivate() }
        ai.clearConversation()
        readingModeRaw = MacReadingMode.web.rawValue
        if !showsAssistant { showsAssistant = true }
        showsSidebar = true
        assistantTab = .ai
        web.refreshAnnotations()
    }

    private func exitWebMode() {
        guard webMode else { return }
        web.deactivate()
        ai.clearConversation()
        readingModeRaw = MacReadingMode.course.rawValue
        showsSidebar = true
        assistantTab = .ai
        if let id = model.library.selectedID { sidebarSelection = .course(id) }
    }

    private func toggleAssistantPanel() {
        if pdfMode || webMode {
            withAnimation(.easeInOut(duration: 0.18)) { showsAssistant.toggle() }
            return
        }
        if showsAssistant, assistantTab == .outline {
            outlineAutoOpened = false
            assistantTab = .ai
            return
        }
        if !showsAssistant {
            assistantTab = .ai
            withAnimation(.easeInOut(duration: 0.18)) { showsAssistant = true }
        } else if assistantTab == .notes {
            assistantTab = .ai
        } else {
            withAnimation(.easeInOut(duration: 0.18)) { showsAssistant = false }
        }
    }

    private func toggleOutlinePanel() {
        guard !pdfMode, !webMode, reader.state?.hasDocument == true else { return }
        outlineIssue = nil
        if showsAssistant && assistantTab == .outline {
            closeOutlinePanel()
        } else {
            let hidden = !showsAssistant
            outlineAutoOpened = hidden
            if hidden {
                tabBeforeOutline = .ai
                withAnimation(.easeInOut(duration: 0.18)) { showsAssistant = true }
            } else {
                tabBeforeOutline = assistantTab
            }
            assistantTab = .outline
        }
    }

    private func closeOutlinePanel() {
        outlineIssue = nil
        guard showsAssistant && assistantTab == .outline else { return }
        if outlineAutoOpened {
            outlineAutoOpened = false
            assistantTab = .ai
            withAnimation(.easeInOut(duration: 0.18)) { showsAssistant = false }
        } else {
            assistantTab = tabBeforeOutline == .outline ? .ai : tabBeforeOutline
        }
    }

    private func closeOutlineForMissingDocument() {
        outlineIssue = nil
        if showsAssistant && assistantTab == .outline {
            if outlineAutoOpened {
                outlineAutoOpened = false
                assistantTab = .ai
                withAnimation(.easeInOut(duration: 0.18)) { showsAssistant = false }
            } else {
                assistantTab = tabBeforeOutline == .outline ? .ai : tabBeforeOutline
            }
        }
        outlineAutoOpened = false
    }

    private func selectOutlineHeading(_ anchor: String) {
        guard let state = reader.state, let kind = DocumentKind(rawValue: state.documentKind ?? "") else { return }
        outlineIssue = nil
        reader.open(ReaderDocumentTarget(kind: kind, path: state.path, anchor: anchor)) { success in
            Task { @MainActor in
                outlineIssue = success ? nil : "未找到这个目录位置，仍停留在当前页。"
            }
        }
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
                        .buttonStyle(MacCompactPrimaryButtonStyle())
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(StudyAppearance.macPaper)
                } else if !reader.ready {
                    VStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.large)
                        Text("正在载入课程…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(StudyAppearance.macPaper)
                    .transition(.opacity)
                }
            }
            .overlay(alignment: .bottom) {
                MacReadingProgressOverlay(progress: reader.readingProgress,
                                          title: readerProgressTitle,
                                          hasDocument: reader.state?.hasDocument == true)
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
                        .buttonStyle(MacCompactPrimaryButtonStyle())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(StudyAppearance.macPaper)
                .navigationTitle(source.title)
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(model.status)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(StudyAppearance.macPaper)
                .navigationTitle(source.title)
            }
        } else {
            ContentUnavailableView {
                Label("开始阅读", systemImage: "books.vertical")
            } description: {
                Text("添加 GitHub 仓库、本地文件夹或 iCloud Drive 课程；也可以直接打开单文件 PDF 或阅读网页。")
            } actions: {
                Button("添加课程") { showsAddCourse = true }
                    .buttonStyle(MacCompactPrimaryButtonStyle())
                Button("打开单文件 PDF") { enterPDFMode() }
                    .buttonStyle(.link)
                Button("阅读网页") { enterWebMode() }
                    .buttonStyle(.link)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(StudyAppearance.macPaper)
        }
    }

    private var readerProgressTitle: String {
        let state = reader.state
        if let activeID = state?.activeOutlineID,
           let heading = state?.outlineItems?.first(where: { $0.id == activeID }),
           !heading.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return heading.title
        }
        return state?.title ?? ""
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

    private func loadTermCatalogs() {
        if let data = model.snapshot?.course.indices["glossary.json"],
           let catalog = try? CourseGlossary.decodeCatalog(data), !catalog.terms.isEmpty {
            glossaryCatalog = catalog
        } else {
            glossaryCatalog = nil
        }
        if let data = model.snapshot?.course.indices["vocabulary.json"],
           let catalog = try? JSONDecoder().decode(CourseVocabularyCatalog.self, from: data), !catalog.entries.isEmpty {
            vocabularyCatalog = catalog
        } else {
            vocabularyCatalog = nil
        }
    }

    private func openGlossary(_ selected: [String]) {
        guard let catalog = glossaryCatalog else {
            if !selected.isEmpty { model.issue = "当前课程没有术语库。" }
            else { toast.show("当前课程没有术语库", icon: "text.book.closed") }
            return
        }
        termPresentation = MacTermPresentation(kind: .glossary(catalog), selected: selected)
    }

    private func openVocabulary(_ selected: [String]) {
        guard let catalog = vocabularyCatalog,
              let first = selected.first(where: { id in catalog.entries.contains(where: { $0.id == id }) }) else { return }
        termPresentation = MacTermPresentation(kind: .vocabulary(catalog),
                                               selected: [first] + selected.filter { $0 != first })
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

    private func contextualizeSelection() {
        if pdfMode {
            guard let selection = pdf.textSelection else {
                toast.show("请先在 PDF 中选中文字", icon: "text.cursor")
                return
            }
            explainPDFSelection(selection, action: .contextual, lowReasoning: true)
        } else if webMode {
            guard let selection = web.textSelection else {
                toast.show("请先在网页中选中文字", icon: "text.cursor")
                return
            }
            explainWebSelection(selection, action: .contextual, lowReasoning: true)
        } else {
            explainCourseSelection(action: .contextual, lowReasoning: true)
        }
    }

    private func explainSelection() {
        explainCourseSelection(action: .explain, lowReasoning: false)
    }

    private func explainCourseSelection(action: AISelectionAction, lowReasoning: Bool) {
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
                                          source: source, chapter: AIMessage.Chapter(source: source, title: state.title),
                                          context: detail.context)
                let reasoning = lowReasoning ? AIQuickTasks.lowReasoning(for: ai.settings.profile(forImage: false)) : nil
                ai.explain(material, includeDocument: !document.isEmpty, action: action, reasoning: reasoning)
                assistantTab = .ai
                withAnimation(.easeInOut(duration: 0.18)) { showsAssistant = true }
            } catch {
                model.issue = error.localizedDescription
            }
        }
    }

    private func explainPDFSelection(_ selection: MacPDFTextSelection, action: AISelectionAction, lowReasoning: Bool) {
        guard !selection.text.isEmpty, let file = pdf.file else {
            toast.show("请先在 PDF 中选中文字", icon: "text.cursor")
            return
        }
        let document = ai.settings.includeDocumentByDefault
            ? (pdf.document?.page(at: selection.pageIndex)?.string ?? "")
            : ""
        let source = StudySource(courseID: "pdf:\(file.id.uuidString)", kind: "pdf", path: file.sourcePath,
                                 anchor: selection.anchor,
                                 fingerprint: StudySource.hash(document.isEmpty ? selection.text : document))
        let material = AIMaterial(title: file.displayName, text: selection.aiText, document: document,
                                  source: source, chapter: AIMessage.Chapter(source: source, title: file.displayName),
                                  context: selection.context)
        let reasoning = lowReasoning ? AIQuickTasks.lowReasoning(for: ai.settings.profile(forImage: false)) : nil
        ai.explain(material, includeDocument: !document.isEmpty, action: action, reasoning: reasoning)
        pdf.clearTextSelection()
        pdf.showSelectionAI()
        if !showsAssistant { withAnimation(.easeInOut(duration: 0.18)) { showsAssistant = true } }
    }

    private func explainWebSelection(_ selection: MacWebSelection, action: AISelectionAction, lowReasoning: Bool) {
        guard web.source != nil, !selection.text.isEmpty else {
            toast.show("请先在网页中选中文字", icon: "text.cursor")
            return
        }
        let title = web.displayTitle
        let document = ai.settings.includeDocumentByDefault ? web.pageText : ""
        let source = StudySource(courseID: "local-html", kind: "html", path: web.annotationPath,
                                 anchor: selection.anchor,
                                 fingerprint: StudySource.hash(document.isEmpty ? selection.text : document))
        let material = AIMaterial(title: title, text: selection.aiText, document: document,
                                  source: source, chapter: AIMessage.Chapter(source: source, title: title),
                                  context: selection.context)
        let reasoning = lowReasoning ? AIQuickTasks.lowReasoning(for: ai.settings.profile(forImage: false)) : nil
        ai.explain(material, includeDocument: !document.isEmpty, action: action, reasoning: reasoning)
        web.clearSelection()
        assistantTab = .ai
        if !showsAssistant { withAnimation(.easeInOut(duration: 0.18)) { showsAssistant = true } }
    }

    private func openWebNote(_ note: CourseAnnotation) {
        guard !web.annotationPath.isEmpty else {
            toast.show("请先打开一个网页", icon: "globe")
            return
        }
        guard WebAnnotationPath.normalized(note.source.path) == web.annotationPath else {
            toast.show("这条笔记属于另一个网页", icon: "globe")
            return
        }
        web.focusAnnotation(note) { found in
            Task { @MainActor in
                if !found { toast.show("当前页面中未能定位这条标记", icon: "text.magnifyingglass") }
            }
        }
    }

    private func askAboutWeb(_ question: String, hintLevel: AIHintTier? = nil,
                             reasoning: AIReasoning? = nil) -> Bool {
        guard web.source != nil else {
            toast.show("请先打开一个网页", icon: "globe")
            return false
        }
        let title = web.displayTitle.isEmpty ? "网页" : web.displayTitle
        let document = ai.settings.includeDocumentByDefault ? web.pageText : ""
        let source = StudySource(courseID: "local-html", kind: "html", path: web.annotationPath, anchor: "",
                                 fingerprint: StudySource.hash(document.isEmpty ? title : document))
        let ok = ai.ask(question, document: document, title: title, source: source,
                        hintLevel: hintLevel, reasoning: reasoning)
        assistantTab = .ai
        if !showsAssistant {
            withAnimation(.easeInOut(duration: 0.18)) { showsAssistant = true }
        }
        return ok
    }

    private func openWebCitation(_ citation: AICitationSource) {
        guard citation.kind == "html", citation.courseID == "local-html" else {
            toast.show("这条引用没有可定位的网页", icon: "text.magnifyingglass")
            return
        }
        guard WebAnnotationPath.normalized(citation.path) == web.annotationPath else {
            toast.show("这条引用来自另一个网页", icon: "globe")
            return
        }
        if let snippet = citation.snippet, !snippet.isEmpty {
            let compact = snippet.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            toast.show("引用位置：\(compact.prefix(36))", icon: "text.quote")
        } else {
            toast.show("这条引用就在当前网页中", icon: "globe")
        }
    }

    private func addWebAnnotation(_ selection: MacWebSelection, note: Bool) {
        guard !web.annotationPath.isEmpty else {
            toast.show("请先打开一个网页", icon: "globe")
            return
        }
        var item = CourseAnnotation(source: StudySource(courseID: "local-html", kind: "html",
                                                        path: web.annotationPath, anchor: selection.anchor),
                                    quote: selection.text)
        item.prefix = selection.prefix
        item.suffix = selection.suffix
        if note {
            pendingAnnotation = item
        } else if annotations.save(item) {
            toast.show("已高亮", icon: "highlighter")
            web.refreshAnnotations()
        }
        web.clearSelection()
    }

    private func refreshPageExcerpt() {
        guard ai.settings.includeDocumentByDefault else {
            pageExcerpt = ""
            return
        }
        let path = reader.state?.path
        Task { @MainActor in
            guard let text = try? await reader.articleText() else { return }
            guard reader.state?.path == path else { return }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if pageExcerpt != trimmed { pageExcerpt = trimmed }
        }
    }

    private func openCitation(_ citation: AICitationSource) {
        guard citation.canOpen, let kind = DocumentKind(rawValue: citation.kind ?? "") else {
            toast.show("这条引用没有可定位的原文", icon: "text.magnifyingglass")
            return
        }
        if let courseID = citation.courseID, let selectedID = model.library.selectedID, courseID != selectedID {
            toast.show("这条引用来自其他课程，请在对应课程中打开。", icon: "book.closed")
            return
        }
        let target = ReaderDocumentTarget(kind: kind, path: citation.path, anchor: citation.anchor)
        if reader.state?.path == target.path, reader.state?.documentKind == target.kind.rawValue, target.anchor.isEmpty {
            return
        }
        if reader.loadedSourceID == model.selected?.id, reader.loadedSnapshotID == model.snapshot?.id, reader.state != nil {
            reader.open(target) { success in
                Task { @MainActor in
                    if !success { toast.show("未找到引用位置，仍停留在当前页。", icon: "text.magnifyingglass") }
                }
            }
        } else if let source = model.selected {
            reader.pendingOpen = (source.id, target)
        }
    }

    private func askAboutCurrentPage(_ question: String, hintLevel: AIHintTier? = nil,
                                     reasoning: AIReasoning? = nil) -> Bool {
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
            _ = ai.ask(question, document: document, title: title, source: source,
                       hintLevel: hintLevel, reasoning: reasoning)
        }
        assistantTab = .ai
        if !showsAssistant {
            withAnimation(.easeInOut(duration: 0.18)) { showsAssistant = true }
        }
        return true
    }

    private func highlightSelection() {
        if pdfMode {
            guard pdf.textSelection != nil else {
                toast.show("请先在 PDF 中选中文字", icon: "text.cursor")
                return
            }
            _ = pdf.addTextAnnotation(style: .highlight)
            return
        }
        if webMode {
            guard let selection = web.textSelection else {
                toast.show("请先在网页中选中文字", icon: "text.cursor")
                return
            }
            addWebAnnotation(selection, note: false)
            return
        }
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
        if pdfMode {
            guard pdf.textSelection != nil else {
                toast.show("请先在 PDF 中选中文字", icon: "text.cursor")
                return
            }
            pdf.beginAnnotationEditorForSelection()
            return
        }
        if webMode {
            guard let selection = web.textSelection else {
                toast.show("请先在网页中选中文字", icon: "text.cursor")
                return
            }
            addWebAnnotation(selection, note: true)
            return
        }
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


private struct MacReadingProgressOverlay: View {
    @ObservedObject var progress: ReadingProgressStore
    let title: String
    let hasDocument: Bool
    @State private var hovering = false

    var body: some View {
        if hasDocument, let value = progress.progress {
            let clamped = min(1, max(0, value))
            let percent = Int((clamped * 100).rounded())
            let displayTitle = progressTitle
            ZStack(alignment: .bottom) {
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 24)
                    .contentShape(Rectangle())
                    .onHover { hovering = $0 }
                if hovering {
                    Text("\(displayTitle) · 已读 \(percent)%")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.regularMaterial, in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        }
                        .shadow(color: Color.black.opacity(0.12), radius: 8, y: 3)
                        .padding(.bottom, 18)
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.09))
                        Capsule()
                            .fill(StudyAppearance.primaryFill)
                            .frame(width: geometry.size.width * clamped)
                    }
                }
                .frame(height: hovering ? 6 : 2)
                .padding(.horizontal, 16)
                .padding(.bottom, 7)
                .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity, maxHeight: 24, alignment: .bottom)
            .animation(.easeOut(duration: 0.18), value: hovering)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("阅读进度")
            .accessibilityValue("\(displayTitle)，已读 \(percent)%")
        }
    }

    private var progressTitle: String {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "当前文档" }
        return clean.count > 22 ? String(clean.prefix(22)) + "…" : clean
    }
}

private struct MacTitlebarButton: View {
    let systemImage: String
    var title: String? = nil
    var active = false
    var disabled = false
    let help: String
    var accessibilityLabel: String? = nil
    var accessibilityValue: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        if let accessibilityValue {
            button.accessibilityValue(accessibilityValue)
        } else {
            button
        }
    }

    private var button: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .regular))
                if let title {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                }
            }
            .foregroundStyle(active ? StudyAppearance.accentText : StudyAppearance.appInk.opacity(disabled ? 0.35 : 0.72))
            .padding(.horizontal, title == nil ? 6 : 9)
            .frame(minWidth: 30, minHeight: 28)
            .background(active ? StudyAppearance.accentSurface : (hovering && !disabled ? Color.primary.opacity(0.06) : Color.clear),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(accessibilityLabel ?? title ?? help)
    }
}

private struct MacWindowDragView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}

/// 自绘 46pt 标题栏时，把系统红绿灯下移到标题栏垂直中线（23pt），与标题和工具按钮对齐。
private struct MacTrafficLightAligner: NSViewRepresentable {
    static let centerYFromTop: CGFloat = 23

    func makeNSView(context: Context) -> AlignerView { AlignerView() }
    func updateNSView(_ nsView: AlignerView, context: Context) { nsView.align() }

    final class AlignerView: NSView {
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            observers = []
            guard let window else { return }
            let center = NotificationCenter.default
            let names: [Notification.Name] = [
                NSWindow.didResizeNotification,
                NSWindow.didEndLiveResizeNotification,
                NSWindow.didBecomeKeyNotification,
                NSWindow.didBecomeMainNotification,
                NSWindow.didChangeScreenNotification,
                NSWindow.didExitFullScreenNotification
            ]
            for name in names {
                observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    DispatchQueue.main.async { self?.align() }
                })
            }
            DispatchQueue.main.async { [weak self] in self?.align() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.align() }
        }

        deinit {
            observers.forEach { NotificationCenter.default.removeObserver($0) }
        }

        func align() {
            guard let window, !window.styleMask.contains(.fullScreen) else { return }
            for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = window.standardWindowButton(kind),
                      let superview = button.superview else { continue }
                let height = button.frame.height
                let targetTop = MacTrafficLightAligner.centerYFromTop - height / 2
                let newY = superview.isFlipped ? targetTop : superview.bounds.height - targetTop - height
                if abs(button.frame.origin.y - newY) > 0.25 {
                    button.setFrameOrigin(NSPoint(x: button.frame.origin.x, y: newY))
                }
            }
        }
    }
}
