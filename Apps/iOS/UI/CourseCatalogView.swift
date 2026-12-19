import SwiftUI
import LearningCore
import AICore
import PracticeCore

struct CourseCatalogView: View {
    let snapshot: CourseSnapshot
    let courseID: String
    let courseKey: String
    @ObservedObject var reader: ReaderController
    @ObservedObject var classroom: ClassroomWorkspace
    @EnvironmentObject private var pins: CoursePinnedStore
    @EnvironmentObject private var ai: AIWorkspace
    @EnvironmentObject private var journal: LearningJournal
    @ObservedObject var visibility: CatalogVisibilityStore
    @ObservedObject var notes: HandwrittenNoteStore
    let onOpen: (ReaderDocumentTarget) -> Void
    var showsNotes = false
    var selectedNoteID: UUID?
    var onCreateNote: () -> Void = {}
    var onOpenNote: (HandwrittenNote) -> Void = { _ in }
    var onDeleteNote: (HandwrittenNote) -> Void = { _ in }
    var refreshing = false
    var onRefresh: () async -> Void = {}
    var onSettings: () -> Void = {}
    var onOpenSource: (StudySource) -> Void = { _ in }
    var onOpenWeeklyPaper: (WeeklyPracticeRun) -> Void = { _ in }
    var onReview: (UUID) -> Void = { _ in }
    var onOpenClassroom: () -> Void = {}
    var onOpenHomeChat: (UUID) -> Void = { _ in }
    @State private var index: CourseNavigationIndex?
    @State private var managing = false
    @State private var expansion = CourseTreeExpansion()
    @State private var collapsedSections = Set<String>()
    @State private var query = ""
    @State private var visibleResults: [ReaderSearchResult] = []
    @State private var issue: String?
    @State private var searchReady = false
    @State private var chapterPresentation: ChapterCatalogPresentation?
    @State private var revision = 0

    private var currentTarget: ReaderDocumentTarget? {
        guard let state = reader.state, let raw = state.documentKind, let kind = DocumentKind(rawValue: raw) else { return nil }
        return ReaderDocumentTarget(kind: kind, path: state.path)
    }
    private var searchRequest: CourseSearchRequest {
        .init(snapshotID: snapshot.id, query: query, visibility: visibility.visibility(for: courseID))
    }

    var body: some View {
        List {
            if query.isEmpty {
                if showsNotes {
                    CatalogNotesSection(store: notes, selectedNoteID: selectedNoteID, onCreate: onCreateNote, onOpen: onOpenNote, onDelete: onDeleteNote)
                }
                contentSections
            } else {
                searchSection
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AppTheme.pageBackground)
        .navigationTitle(snapshot.course.manifest.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索课程正文")
        .refreshable { await onRefresh() }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task { await onRefresh() }
                } label: {
                    if refreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(refreshing)
                .accessibilityLabel("刷新课程")
                Menu {
                    Button("设置", systemImage: "gearshape") { onSettings() }
                    Button("管理显示内容", systemImage: "slider.horizontal.3") { managing = true }
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("目录设置")
            }
        }
        .sheet(isPresented: $managing) { CatalogVisibilityView(snapshot: snapshot, courseID: courseID, store: visibility) }
        .sheet(item: $chapterPresentation) { presentation in
            ChapterDetailView(courseID: courseID, courseKey: courseKey, snapshot: snapshot,
                              scope: presentation.scope, focus: presentation.focus, readerTarget: currentTarget,
                              study: ai.study, annotations: ai.annotations, practice: ai.practice,
                              assessments: ai.assessments, weekly: ai.weeklyPapers,
                              journal: journal, classroom: classroom, homeChats: ai.homeHistory,
                              onOpenDocument: onOpen,
                              onOpenSource: onOpenSource,
                              onOpenWeeklyPaper: onOpenWeeklyPaper,
                              onReview: onReview,
                              onOpenClassroom: onOpenClassroom,
                              onOpenHomeChat: onOpenHomeChat)
        }
        .onReceive(ai.assessments.$archive) { _ in revision += 1 }
        .onReceive(ai.annotations.$items) { _ in revision += 1 }
        .onReceive(ai.practice.$items) { _ in revision += 1 }
        .onReceive(ai.weeklyPapers.$runs) { _ in revision += 1 }
        .onReceive(journal.$archive) { _ in revision += 1 }
        .onReceive(classroom.$lessons) { _ in revision += 1 }
        .onReceive(ai.study.$records) { _ in revision += 1 }
        .onReceive(ai.$homeHistory) { _ in revision += 1 }
        .task(id: snapshot.id) {
            if let cached = CatalogIndexCache.shared.cachedIndex(for: snapshot) {
                index = cached
                revealCurrent()
                return
            }
            do {
                index = try await CatalogIndexCache.shared.index(for: snapshot)
                revealCurrent()
            } catch { issue = error.localizedDescription }
        }
        .task(id: searchRequest) {
            let request = searchRequest
            searchReady = false
            visibleResults = []
            guard !request.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            do {
                visibleResults = try await request.results(in: snapshot, limit: 60)
                searchReady = true
            } catch is CancellationError {} catch {
                issue = error.localizedDescription
                searchReady = true
            }
        }
        .onChange(of: currentTarget) { _, _ in revealCurrent() }
    }

    @ViewBuilder private var contentSections: some View {
        if let index {
            let hidden = visibility.visibility(for: courseID)
            let byID = Dictionary(index.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let statuses = makeStatusSnapshot()
            let pinned = pins.keys(for: courseID).compactMap { byID[$0] }
                .filter { !hidden.hides(path: $0.target.path, kind: $0.target.kind.rawValue) }
            if !pinned.isEmpty {
                Section("置顶") {
                    ForEach(pinned) { item in
                        CatalogDocumentRow(item: item, reader: reader, visibility: visibility, courseID: courseID, onOpen: onOpen,
                                           chapterStatus: chapterStatus(for: item.target, snapshot: statuses),
                                           onShowChapter: { showChapter(for: item.target, focus: $0) })
                    }
                }
            }
            Section("课程内容") {
                ForEach(snapshot.course.manifest.sections.indices, id: \.self) { position in
                    let section = snapshot.course.manifest.sections[position]
                    if !hidden.hides(path: section.path, kind: section.kind.rawValue) {
                        let nodes = hidden.filter(index.tree(kind: section.kind, sectionRoot: section.path), kind: section.kind)
                        if !nodes.isEmpty {
                            let key = section.kind.rawValue + ":" + section.path
                            let total = index.items.filter { item in
                                !hidden.hides(path: item.target.path, kind: item.target.kind.rawValue) &&
                                (section.path == "." || item.target.path.hasPrefix(section.path + "/"))
                            }.count
                            DisclosureGroup(isExpanded: Binding(
                                get: { !collapsedSections.contains(key) },
                                set: { expanded in
                                    if expanded { collapsedSections.remove(key) } else { collapsedSections.insert(key) }
                                }
                            )) {
                                CourseDirectoryRows(nodes: nodes, expansion: $expansion, reader: reader, visibility: visibility,
                                                    courseID: courseID, sectionKind: section.kind, sectionRoot: section.path, onOpen: onOpen,
                                                    chapterStatus: { chapterStatus(for: $0, snapshot: statuses) },
                                                    onShowChapter: { target, focus in showChapter(for: target, focus: focus) })
                            } label: {
                                Label {
                                    HStack(spacing: 6) {
                                        Text(section.title)
                                        Text("\(total)").font(.caption).foregroundStyle(.secondary)
                                    }
                                } icon: {
                                    Image(systemName: section.kind == .note ? "book.closed" : "pencil.and.list.clipboard")
                                }
                            }
                        }
                    }
                }
                if index.items.allSatisfy({ hidden.hides(path: $0.target.path, kind: $0.target.kind.rawValue) }) {
                    Text("在管理显示内容中恢复章节或文档。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } else if let issue {
            Section("课程内容") {
                Text(issue).font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Section("课程内容") {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("加载课程目录").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var searchSection: some View {
        Section("搜索结果") {
            if let issue {
                Text(issue).font(.caption).foregroundStyle(.secondary)
            } else if !searchReady {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在搜索课程正文").font(.caption).foregroundStyle(.secondary)
                }
            } else if visibleResults.isEmpty {
                Text("没有匹配的内容").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(visibleResults) { result in
                    Button {
                        onOpen(result.target)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(result.title).lineLimit(2)
                            if let snippet = result.subtitle {
                                Text(snippet).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    }
                }
            }
        }
    }

    private struct StatusSnapshot {
        var read = Set<String>()
        var doubts: [String: Set<String>] = [:]
        var weak: [String: Set<String>] = [:]
    }

    private func makeStatusSnapshot() -> StatusSnapshot {
        _ = revision
        var snapshot = StatusSnapshot()
        func matches(_ id: String, _ key: String) -> Bool {
            id == courseID || id == courseKey || (!key.isEmpty && (key == courseKey || key == courseID))
        }
        func pathKey(_ kind: String, _ path: String) -> String { kind + ":" + path }
        for event in journal.archive.events where event.kind == .opened || event.kind == .chapterReviewed {
            let source = event.source
            guard matches(source.courseID, source.courseKey) else { continue }
            snapshot.read.insert(pathKey(source.kind, source.path))
        }
        var latest: [String: QuestionAssessment] = [:]
        for record in ai.assessments.archive.records where matches(record.reference.source.courseID, record.reference.source.courseKey) {
            let key = ChapterRecordIdentity.questionKey(for: record)
            if let current = latest[key] {
                if record.date > current.date || (record.date == current.date && record.updatedAt > current.updatedAt) { latest[key] = record }
            } else { latest[key] = record }
        }
        for (key, record) in latest where record.mastery != .independent {
            let source = record.reference.source
            let path = record.reference.basis?.path ?? source.path
            let identity = ChapterRecordIdentity.identity(kind: source.kind, path: path,
                                                          anchor: source.anchor, fallback: key)
            snapshot.weak[path, default: []].insert(identity)
        }
        for annotation in ai.annotations.items where matches(annotation.source.courseID, annotation.source.courseKey) {
            let note = annotation.note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !note.isEmpty, PersonalReportBuilder.isQuestionNote(note) else { continue }
            snapshot.doubts[annotation.source.path, default: []].insert("annotation:" + annotation.id.uuidString)
        }
        for run in ai.weeklyPapers.runs where run.state == .ready && (run.courseID == courseID || matches(run.courseID, "")) {
            for item in run.visibleQuestions {
                guard run.questionedQuestionIDs?.contains(item.id) == true,
                      let reference = run.assessmentReference(for: item) else { continue }
                let path = reference.basis?.path ?? reference.source.path
                snapshot.doubts[path, default: []].insert("weekly:\(run.id.uuidString):\(item.id.uuidString)")
            }
        }
        for item in ai.practice.items where !item.isRemoved && item.subject == .general {
            guard let source = item.source, matches(source.courseID, source.courseKey),
                  ChapterRecordIdentity.isWeak(item) else { continue }
            let identity = ChapterRecordIdentity.identity(kind: source.kind, path: source.path,
                                                          anchor: source.anchor,
                                                          fallback: "practice:" + item.id.uuidString)
            snapshot.weak[source.path, default: []].insert(identity)
        }
        return snapshot
    }

    private func chapterStatus(for target: ReaderDocumentTarget, snapshot statuses: StatusSnapshot) -> CatalogChapterStatus {
        let key = target.kind.rawValue + ":" + target.path
        let state: ChapterLearningMap.ReadingState
        if currentTarget == target { state = .reading }
        else if statuses.read.contains(key) { state = .read }
        else { state = .unread }
        let scope = index.flatMap { CourseChapterScope(manifest: self.snapshot.course.manifest, items: $0.items, target: target) }
        let paths = scope?.documents.map(\.path) ?? [target.path]
        let doubts = Set(paths.flatMap { statuses.doubts[$0] ?? [] })
        let weak = Set(paths.flatMap { statuses.weak[$0] ?? [] })
        return .init(state: state, doubtCount: doubts.count, weakCount: weak.count)
    }

    private func showChapter(for target: ReaderDocumentTarget, focus: ChapterDetailFocus = .all) {
        guard let index,
              let scope = CourseChapterScope(manifest: snapshot.course.manifest, items: index.items, target: target) else { return }
        chapterPresentation = .init(scope: scope, focus: focus)
    }

    private func revealCurrent() {
        guard let index, let target = currentTarget else { return }
        for section in snapshot.course.manifest.sections {
            expansion.reveal(target, in: index.tree(kind: section.kind, sectionRoot: section.path))
        }
    }
}

private struct ChapterCatalogPresentation: Identifiable {
    let id = UUID()
    let scope: CourseChapterScope
    let focus: ChapterDetailFocus
}

struct CourseCatalogEmptyView: View {
    @ObservedObject var notes: HandwrittenNoteStore
    let onCourses: () -> Void
    var showsNotes = false
    var selectedNoteID: UUID?
    var onCreateNote: () -> Void = {}
    var onOpenNote: (HandwrittenNote) -> Void = { _ in }
    var onDeleteNote: (HandwrittenNote) -> Void = { _ in }

    var body: some View {
        List {
            if showsNotes {
                CatalogNotesSection(store: notes, selectedNoteID: selectedNoteID, onCreate: onCreateNote, onOpen: onOpenNote, onDelete: onDeleteNote)
            }
            Section {
                ContentUnavailableView {
                    Label("添加课程", systemImage: "books.vertical")
                } description: {
                    Text("添加课程后，章节、笔记和练习会显示在这里。")
                } actions: {
                    Button("课程仓库", action: onCourses)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AppTheme.pageBackground)
        .navigationTitle("课程目录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

struct CourseDirectoryRows: View {
    let nodes: [CourseNavigationNode]
    @Binding var expansion: CourseTreeExpansion
    @ObservedObject var reader: ReaderController
    @ObservedObject var visibility: CatalogVisibilityStore
    let courseID: String
    let sectionKind: DocumentKind
    let sectionRoot: String
    let onOpen: (ReaderDocumentTarget) -> Void
    var chapterStatus: (ReaderDocumentTarget) -> CatalogChapterStatus = { _ in .init(state: .unread, doubtCount: 0, weakCount: 0) }
    var onShowChapter: (ReaderDocumentTarget, ChapterDetailFocus) -> Void = { _, _ in }

    var body: some View {
        ForEach(expansion.rows(nodes)) { row in
            CourseDirectoryEntry(
                node: row.node,
                expanded: expansion.expandedIDs.contains(row.id),
                reader: reader,
                visibility: visibility,
                courseID: courseID,
                sectionKind: sectionKind,
                sectionRoot: sectionRoot,
                onToggle: { expansion.toggle(row.id) },
                onOpen: onOpen,
                chapterStatus: chapterStatus,
                onShowChapter: onShowChapter
            )
            .padding(.leading, CGFloat(row.depth) * 16)
        }
    }
}

struct CourseDirectoryEntry: View {
    let node: CourseNavigationNode
    let expanded: Bool
    @ObservedObject var reader: ReaderController
    @ObservedObject var visibility: CatalogVisibilityStore
    let courseID: String
    let sectionKind: DocumentKind
    let sectionRoot: String
    let onToggle: () -> Void
    let onOpen: (ReaderDocumentTarget) -> Void
    var chapterStatus: (ReaderDocumentTarget) -> CatalogChapterStatus = { _ in .init(state: .unread, doubtCount: 0, weakCount: 0) }
    var onShowChapter: (ReaderDocumentTarget, ChapterDetailFocus) -> Void = { _, _ in }
    private var isSectionRoot: Bool { !sectionRoot.isEmpty && sectionRoot != "." && node.path == sectionRoot }

    var body: some View {
        if let item = node.item {
            CatalogDocumentRow(item: item, reader: reader, visibility: visibility, courseID: courseID, onOpen: onOpen,
                               chapterStatus: chapterStatus(item.target),
                               onShowChapter: { onShowChapter(item.target, $0) })
        } else {
            Button {
                withAnimation(.snappy(duration: 0.25)) { onToggle() }
            } label: {
                HStack(spacing: 8) {
                    Label(node.label, systemImage: expanded ? "folder.fill" : "folder")
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "已展开" : "已收起")
            .contextMenu {
                Button(isSectionRoot ? "不显示此章节" : "不显示此文件夹", systemImage: "eye.slash") {
                    if isSectionRoot { visibility.setSection(kind: sectionKind, path: sectionRoot, hidden: true, courseID: courseID) }
                    else { visibility.setPath(node.path, hidden: true, courseID: courseID) }
                }
            }
        }
    }
}

struct CatalogChapterStatus {
    let state: ChapterLearningMap.ReadingState
    let doubtCount: Int
    let weakCount: Int
}

struct CatalogDocumentRow: View {
    let item: CourseNavigationItem
    @ObservedObject var reader: ReaderController
    @EnvironmentObject private var pins: CoursePinnedStore
    @EnvironmentObject private var toast: ToastCenter
    @ObservedObject var visibility: CatalogVisibilityStore
    let courseID: String
    let onOpen: (ReaderDocumentTarget) -> Void
    var chapterStatus: CatalogChapterStatus? = nil
    var onShowChapter: ((ChapterDetailFocus) -> Void)? = nil
    private var selected: Bool { reader.state?.path == item.target.path && reader.state?.documentKind == item.target.kind.rawValue }
    private var hasStats: Bool {
        (chapterStatus?.doubtCount ?? 0) > 0 || (chapterStatus?.weakCount ?? 0) > 0
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 8) {
                titleButton
                if hasStats { statsButtons }
            }
            VStack(alignment: .leading, spacing: 5) {
                titleButton
                if hasStats { statsButtons.padding(.leading, 26) }
            }
        }
        .contextMenu {
            if let onShowChapter {
                Button("查看本章关联", systemImage: "info.circle") { onShowChapter(.all) }
            }
            Button(pins.keys(for: courseID).contains(item.id) ? "取消置顶" : "置顶", systemImage: "pin") {
                do { try pins.toggle(item.id, courseID: courseID) }
                catch { toast.show("置顶保存失败：" + error.localizedDescription) }
            }
            Button("不显示此内容", systemImage: "eye.slash") {
                visibility.setDocument(kind: item.target.kind.rawValue, path: item.target.path, hidden: true, courseID: courseID)
            }
        }
    }

    private var titleButton: some View {
        Button { onOpen(item.target) } label: {
            HStack(spacing: 8) {
                Label(item.label, systemImage: item.target.kind == .note ? "doc.text" : "pencil.and.list.clipboard")
                    .lineLimit(2)
                    .foregroundStyle(selected ? AppTheme.accentText : Color.primary)
                Spacer(minLength: 8)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentText)
                        .accessibilityLabel("当前文档")
                } else if chapterStatus?.state == .reading {
                    Image(systemName: "book.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("在读")
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.label)
    }

    @ViewBuilder private var statsButtons: some View {
        HStack(spacing: 6) {
            if let doubt = chapterStatus?.doubtCount, doubt > 0 {
                statButton("疑问 \(doubt) 题", focus: .doubt,
                           accessibility: "疑问 \(doubt) 题，查看疑问记录")
            }
            if let weak = chapterStatus?.weakCount, weak > 0 {
                statButton("待巩固 \(weak) 题", focus: .weak,
                           accessibility: "待巩固 \(weak) 题，查看待巩固记录")
            }
        }
    }

    @ViewBuilder private func statButton(_ title: String, focus: ChapterDetailFocus, accessibility: String) -> some View {
        let label = Text(title)
            .font(.caption2.weight(.medium))
            .foregroundStyle(focus == .weak ? AppTheme.warningText : Color.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(focus == .weak ? AppTheme.warningSurface : Color.primary.opacity(0.05), in: Capsule())
            .fixedSize(horizontal: true, vertical: false)
        if let onShowChapter {
            Button { onShowChapter(focus) } label: { label }
                .buttonStyle(.plain)
                .accessibilityLabel(accessibility)
        } else {
            label
        }
    }
}
