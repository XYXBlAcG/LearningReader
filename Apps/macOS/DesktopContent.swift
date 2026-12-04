import AppKit
import SwiftUI
import LearningCore

@MainActor
final class DesktopPresentation: ObservableObject {
    enum Panel: String, Identifiable {
        case courses, add, account, palette, ai
        var id: String { rawValue }
    }
    enum Area {
        case overview, reader, tasks
    }

    @Published var area: Area = .overview
    @Published var panel: Panel?
    @Published var taskID: UUID?
    @Published var showsSidebar = true
    @Published var showsInspector = false
    var paletteAction: (() -> Void)?
    var showTask: Bool { area == .tasks }
}

struct DesktopContent: View {
    @AppStorage("appearance") private var appearance = AppearancePreference.system
    @ObservedObject var model: ReaderModel
    @ObservedObject var reader: ReaderController
    @ObservedObject var presentation: DesktopPresentation
    @ObservedObject var agent: DesktopAgentWorkspace
    @State private var catalog: CourseNavigationIndex?
    @State private var search: CourseSearchIndex?
    @State private var indexedSnapshot: String?

    private var activeTask: DesktopAgentTask? { presentation.taskID.flatMap { agent.task($0) } }
    private var showInspector: Bool { presentation.showTask && presentation.showsInspector && activeTask != nil }

    var body: some View {
        GeometryReader { geometry in
            HSplitView {
                if presentation.showsSidebar && (!showInspector || geometry.size.width >= 940) {
                    sidebar.frame(minWidth: 202, idealWidth: 244, maxWidth: 320)
                }
                center.frame(minWidth: 370, maxWidth: .infinity, maxHeight: .infinity)
                if showInspector, let activeTask {
                    DesktopAgentInspector(item: activeTask, workspace: agent, model: model,
                                          onOpen: { target in open(target, courseID: activeTask.courseID) })
                        .frame(minWidth: 285, idealWidth: 330, maxWidth: 510)
                }
            }
        }
        .sheet(item: $presentation.panel, onDismiss: {
            let action = presentation.paletteAction
            presentation.paletteAction = nil
            action?()
        }) { panel in
            switch panel {
            case .courses: CourseLibraryView(model: model).frame(width: 600, height: 560)
            case .add: AddCourseView(model: model).frame(width: 600, height: 560)
            case .account: ConnectionView(model: model).frame(width: 600, height: 560)
            case .palette:
                DesktopCommandPalette(files: indexedSnapshot == model.snapshot?.id ? catalog?.items ?? [] : [],
                                      search: indexedSnapshot == model.snapshot?.id ? search : nil,
                                      commands: paletteCommands, onCommand: { presentation.paletteAction = $0.perform }) { target in
                    if let course = model.selected { open(target, courseID: course.id) }
                }
            case .ai:
                DesktopAgentSettings(workspace: agent)
            }
        }
        .alert("知序", isPresented: Binding(get: { model.issue != nil || agent.issue != nil }, set: { if !$0 { model.issue = nil; agent.issue = nil } })) {
            Button("知道了") { model.issue = nil; agent.issue = nil }
        } message: { Text(model.issue ?? agent.issue ?? "") }
        .task(id: model.snapshot?.id) {
            guard let snapshot = model.snapshot else { catalog = nil; search = nil; indexedSnapshot = nil; return }
            guard indexedSnapshot != snapshot.id else { return }
            do {
                let indexes = try await BackgroundWork.run {
                    guard let navigation = snapshot.course.indices["index.json"],
                          let searchData = snapshot.course.indices["search-index.json"] else { throw ReaderError.invalidIndex }
                    return (try CourseNavigationIndex(data: navigation), try CourseSearchIndex(data: searchData, documents: snapshot.course.documents))
                }
                try Task.checkCancellation()
                catalog = indexes.0
                search = indexes.1
                indexedSnapshot = snapshot.id
            } catch is CancellationError {
            } catch { model.issue = error.localizedDescription }
        }
        .preferredColorScheme(appearance.scheme)
        .onAppear {
            applyAppearance()
            if presentation.taskID == nil { presentation.taskID = agent.tasks.first?.id }
        }
        .onChange(of: appearance) { _ in applyAppearance() }
        .onChange(of: activeTask?.draft?.id) { _ in
            if presentation.showTask, activeTask?.draft?.applied == false { presentation.showsInspector = true }
        }
        .background(DesktopAppearance.canvas)
        .tint(StudyAppearance.accent)
    }

    private var center: some View {
        ZStack {
            courseReader
                .opacity(presentation.area == .reader ? 1 : 0)
                .allowsHitTesting(presentation.area == .reader)
                .accessibilityHidden(presentation.area != .reader)
            if presentation.area == .overview {
                overview
            } else if presentation.showTask {
                if let activeTask {
                    DesktopAgentTimeline(item: activeTask, workspace: agent, model: model,
                                         showsInspector: $presentation.showsInspector,
                                         onConfigure: { presentation.panel = .ai })
                        .id(activeTask.id)
                } else {
                    VStack(spacing: 14) {
                        DesktopIconTile(icon: "sparkles", tint: StudyAppearance.assistant)
                        Text("开始一个课程任务").font(.title2.weight(.semibold))
                        Text("让知序查阅课程、找出处或起草练习。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Button("新建任务", action: newTask)
                            .buttonStyle(.borderedProminent)
                            .disabled(model.selected == nil)
                    }
                    .padding(.horizontal, 36)
                    .padding(.vertical, 28)
                    .background(StudyAppearance.assistant.opacity(0.06), in: RoundedRectangle(cornerRadius: 20))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(DesktopAppearance.canvas)
                }
            }
        }
    }

    private var overview: some View {
        let course = model.selected
        let hasIndex = indexedSnapshot != nil && indexedSnapshot == model.snapshot?.id
        let visits = reader.loadedSourceID == course?.id ? reader.state?.history ?? [] : []
        return DesktopOverview(course: course, ready: hasIndex, status: model.status, loading: model.syncing,
                               items: hasIndex ? catalog?.items ?? [] : [], visits: visits,
                               taskCount: agent.tasks.filter { $0.courseID == course?.id }.count,
                               onContinue: { presentation.area = .reader },
                               onBrowse: {
                                   presentation.showsSidebar = true
                                   presentation.area = .reader
                               },
                               onCourses: { presentation.panel = .courses }, onNewTask: newTask) { target in
            if let course { open(target, courseID: course.id) }
        }
    }

    @ViewBuilder private var courseReader: some View {
        if let snapshot = model.snapshot, let source = model.selected {
            ReaderSurface(snapshot: snapshot, sourceID: source.id, legacy: model.legacyReadingState, legacyState: model.legacyState,
                          controller: reader, onError: { model.issue = $0 })
                .id(source.id + snapshot.id)
        } else {
            VStack(spacing: 15) {
                Image(systemName: "books.vertical").font(.system(size: 38)).foregroundStyle(.secondary)
                Text(model.selected?.title ?? "知序").font(.title2)
                Text(model.status).foregroundStyle(.secondary)
                Button("打开课程仓库") { presentation.panel = .courses }
                Button("添加课程") { presentation.panel = .add }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("知序")
                    .font(.system(size: 17, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
                    .accessibilityAddTraits(.isHeader)
                DesktopSidebarLink(title: "学习概览", icon: "square.grid.2x2", selected: presentation.area == .overview) {
                    presentation.area = .overview
                }
                DesktopSidebarLink(title: "课程阅读", icon: "book.closed", selected: presentation.area == .reader) {
                    presentation.area = .reader
                }
                DesktopSidebarLink(title: "课程任务", icon: "sparkles", selected: presentation.showTask,
                                   tint: StudyAppearance.assistant) {
                    presentation.area = .tasks
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 15)
            .padding(.bottom, 14)
            VStack(alignment: .leading, spacing: 5) {
                Text(presentation.showTask ? "会话" : "课程仓库")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 10)
                    .accessibilityAddTraits(.isHeader)
                if presentation.showTask, !agent.tasks.isEmpty {
                    DesktopSidebarLink(title: "新建任务", icon: "plus", action: newTask)
                        .disabled(model.selected == nil)
                } else if !presentation.showTask {
                    DesktopSidebarLink(title: model.selected?.title ?? "添加课程", icon: "books.vertical",
                                       trailingIcon: "chevron.up.chevron.down") { presentation.panel = .courses }
                }
            }
            .padding(.horizontal, 10)
            sidebarList
            if model.workflowRunning || (model.syncing && model.snapshot != nil) {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text(model.status).lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
        }
        .background {
            DesktopAppearance.sidebar
                .overlay(StudyAppearance.accent.opacity(0.027))
        }
    }

    private var sidebarList: some View {
        List {
            if presentation.showTask {
                ForEach(agent.tasks) { item in
                    Button {
                        presentation.taskID = item.id
                        presentation.showsInspector = item.draft?.applied == false
                    } label: {
                        Label(item.title, systemImage: agent.runningID == item.id ? "arrow.triangle.2.circlepath" : "text.bubble")
                            .lineLimit(1)
                            .foregroundStyle(activeTask?.id == item.id ? StudyAppearance.assistant : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .help(item.courseName)
                }
            } else if presentation.area == .reader, indexedSnapshot == model.snapshot?.id,
                      let catalog, let snapshot = model.snapshot,
                      let source = model.selected {
                ForEach(Array(snapshot.course.manifest.sections.enumerated()), id: \.offset) { _, section in
                    Section(section.title) {
                        OutlineGroup(catalog.tree(kind: section.kind, sectionRoot: section.path), children: \.children) { node in
                            if let item = node.item {
                                Button { open(item.target, courseID: source.id) } label: {
                                    Label(node.label, systemImage: "doc.text")
                                        .foregroundStyle(reader.state?.path == node.path ? StudyAppearance.accent : Color.primary)
                                        .lineLimit(1)
                                }
                                .buttonStyle(.plain)
                                .help(node.path)
                            } else {
                                Label(node.label, systemImage: "folder").lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
    }

    private var paletteCommands: [DesktopPaletteCommand] {
        [
            .init(title: "学习概览", symbol: "square.grid.2x2") { presentation.area = .overview },
            .init(title: "打开课程仓库", symbol: "books.vertical") { presentation.panel = .courses },
            .init(title: "新建课程任务", symbol: "sparkles", enabled: model.selected != nil, perform: newTask),
            .init(title: "刷新当前课程", symbol: "arrow.clockwise", enabled: model.selected != nil) { model.sync() },
            .init(title: "配置文字模型", symbol: "gearshape") { presentation.panel = .ai }
        ]
    }

    private func newTask() {
        guard let course = model.selected else { return }
        Task { @MainActor in
            let context = try? await reader.selectionContext()
            let target: ReaderDocumentTarget?
            if reader.loadedSourceID == course.id, let state = reader.state, state.hasDocument,
               let kind = state.documentKind.flatMap(DocumentKind.init(rawValue:)) {
                target = .init(kind: kind, path: state.path, anchor: context?.anchor ?? "")
            } else {
                target = nil
            }
            if let id = agent.create(source: course, target: target, selection: target == nil ? "" : context?.text ?? "") {
                presentation.taskID = id
                presentation.area = .tasks
                presentation.showsInspector = false
            }
        }
    }

    private func open(_ target: ReaderDocumentTarget, courseID: String) {
        guard let source = model.library.sources.first(where: { $0.id == courseID }) else {
            model.issue = "请先重新添加该课程。"
            return
        }
        presentation.area = .reader
        if reader.loadedSourceID == source.id, reader.loadedSnapshotID == model.snapshot?.id, reader.state != nil,
           model.selected?.id == source.id {
            reader.open(target)
        } else {
            reader.pendingOpen = (source.id, target)
            if model.selected?.id != source.id { Task { await model.select(source) } }
        }
    }

    private func applyAppearance() {
        NSApp.appearance = appearance == .system ? nil : NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)
    }
}
