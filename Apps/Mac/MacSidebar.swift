import SwiftUI
import LearningCore
#if canImport(AppKit)
import AppKit
#endif

enum MacSidebarSelection: Hashable, Sendable {
    case course(String)
    case document(kind: String, path: String)
}

struct MacTOCSection: Identifiable, Sendable {
    let id: String
    let title: String
    let nodes: [CourseNavigationNode]
}

struct MacSidebar: View {
    let sources: [CourseSource]
    let selectedCourseID: String?
    let syncing: Bool
    let status: String
    let lastSyncFailure: String?
    let isLoadingTOC: Bool
    let sections: [MacTOCSection]
    @Binding var selection: MacSidebarSelection?
    @State private var expansion = CourseTreeExpansion()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var relay: MacRelayService
    var onOpenTasks: () -> Void = {}
    var onAddCourse: () -> Void
    var onSelectCourse: (CourseSource) -> Void
    var onRefreshCourse: (CourseSource) -> Void = { _ in }
    var onRemoveCourse: (CourseSource) -> Void = { _ in }
    var onRetrySync: () -> Void = {}
    var onOpen: (ReaderDocumentTarget) -> Void
    var onOpenPDF: () -> Void = {}
    var onOpenWeb: () -> Void = {}

    private var disclosureAnimation: Animation? {
        reduceMotion ? nil : .smooth(duration: 0.2)
    }

    @ViewBuilder private var syncFooter: some View {
        if syncing {
            let row = HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
            row
        } else if let failure = lastSyncFailure {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(StudyAppearance.warningText)
                Text("同步失败")
                    .font(.caption)
                    .lineLimit(1)
                    .help(failure)
                Spacer(minLength: 0)
                Button("重试", action: onRetrySync)
                    .font(.caption)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
        } else {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(StudyAppearance.appAccent)
                Text(status.isEmpty ? "已同步" : status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(status)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            List(selection: $selection) {
                Section {
                    Button {
                        onOpenPDF()
                    } label: {
                        HStack(spacing: 6) {
                            Label("单文件 PDF", systemImage: "doc.richtext")
                            Spacer(minLength: 0)
                            Text("不建仓库")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("打开本地单文件 PDF，框选截图问 AI 并记住阅读位置")
                    Button {
                        onOpenWeb()
                    } label: {
                        HStack(spacing: 6) {
                            Label("网页阅读", systemImage: "globe")
                            Spacer(minLength: 0)
                            Text("标注提问")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("阅读网址或本地 HTML，支持高亮、下划线、笔记和选中文字提问")
                    Button {
                        onOpenTasks()
                    } label: {
                        HStack(spacing: 6) {
                            Label("任务与接力", systemImage: "terminal")
                            Spacer(minLength: 0)
                            if relay.activeCount > 0 {
                                Text("\(relay.activeCount)")
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(StudyAppearance.primaryForeground)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(StudyAppearance.primaryFill, in: Capsule())
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("任务中心（本机课程任务与来自 iPhone 的接力）")
                }

                Section("课程") {
                    ForEach(sources) { source in
                        courseRow(source)
                            .tag(MacSidebarSelection.course(source.id))
                            .id("course:\(source.id)")
                    }
                    Button {
                        onAddCourse()
                    } label: {
                        Label("添加课程…", systemImage: "plus")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                ForEach(sections) { section in
                    Section(section.title) {
                        ForEach(expansion.rows(section.nodes)) { row in
                            tocRow(row)
                        }
                    }
                }

                if isLoadingTOC, sections.isEmpty {
                    Section {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("正在载入目录…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .background {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    StudyAppearance.macSidebar
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if syncing || lastSyncFailure != nil || (selectedCourseID != nil && !isLoadingTOC && !status.isEmpty) {
                    syncFooter
                }
            }
            .onChange(of: selection) { _, value in
                guard let value else { return }
                switch value {
                case .course(let id):
                    guard let source = sources.first(where: { $0.id == id }),
                          selectedCourseID != id else { return }
                    onSelectCourse(source)
                case .document(let kind, let path):
                    guard let targetKind = DocumentKind(rawValue: kind) else { return }
                    let target = ReaderDocumentTarget(kind: targetKind, path: path, anchor: "")
                    reveal(target)
                    scrollToSelectionSoon(proxy)
                    onOpen(target)
                }
            }
            .onChange(of: selectedCourseID) { _, _ in
                expansion = CourseTreeExpansion()
            }
            .onChange(of: sections.map(\.id)) { _, _ in
                if case .document(let kind, let path) = selection, let targetKind = DocumentKind(rawValue: kind) {
                    reveal(ReaderDocumentTarget(kind: targetKind, path: path, anchor: ""))
                    scrollToSelectionSoon(proxy)
                }
            }
            .onChange(of: expansion.expandedIDs) { _, _ in
                scrollToSelectionSoon(proxy)
            }
            .onAppear {
                scrollToSelectionSoon(proxy)
            }
        }
        .overlay(alignment: .trailing) {
            Rectangle().fill(StudyAppearance.macHair).frame(width: 1)
        }
    }

    @ViewBuilder private func tocRow(_ row: CourseTreeRow) -> some View {
        let node = row.node
        if let children = node.children, !children.isEmpty {
            HStack(spacing: 4) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expansion.expandedIDs.contains(node.id) ? 90 : 0))
                    .frame(width: 12, height: 16)
                Text(node.label)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.leading, CGFloat(row.depth) * 12)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(disclosureAnimation) { expansion.toggle(node.id) }
            }
            .selectionDisabled(true)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(node.label)
            .accessibilityHint(expansion.expandedIDs.contains(node.id) ? "折叠" : "展开")
            .accessibilityAction {
                withAnimation(disclosureAnimation) { expansion.toggle(node.id) }
            }
        } else if let item = node.item {
            HStack(spacing: 4) {
                Color.clear.frame(width: 12, height: 1)
                Text(node.label)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.leading, CGFloat(row.depth) * 12)
            .tag(MacSidebarSelection.document(kind: item.target.kind.rawValue,
                                              path: item.target.path))
            .id(node.id)
            .help(node.path)
        }
    }

    private func reveal(_ target: ReaderDocumentTarget) {
        var next = expansion
        for section in sections {
            next.reveal(target, in: section.nodes)
        }
        guard next.expandedIDs != expansion.expandedIDs else { return }
        withAnimation(disclosureAnimation) { expansion = next }
    }

    private func scrollToSelection(_ proxy: ScrollViewProxy) {
        guard case .document(let kind, let path) = selection else { return }
        withAnimation(disclosureAnimation) {
            proxy.scrollTo("\(kind):\(path)", anchor: .center)
        }
    }

    private func scrollToSelectionSoon(_ proxy: ScrollViewProxy, attempt: Int = 0) {
        Task { @MainActor in
            if attempt == 0 {
                await Task.yield()
            } else {
                try? await Task.sleep(for: .milliseconds(attempt == 1 ? 80 : 240))
            }
            guard !Task.isCancelled else { return }
            scrollToSelection(proxy)
            if attempt < 2 { scrollToSelectionSoon(proxy, attempt: attempt + 1) }
        }
    }

    private func courseSubtitle(_ source: CourseSource) -> String {
        if source.repository != nil { return "GitHub 课程" }
        if let path = source.localPath {
            return path.contains("Mobile Documents/com~apple~CloudDocs") ? "iCloud 课程" : "本地课程"
        }
        return "课程"
    }

    private func courseRow(_ source: CourseSource) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(source.title)
                    .lineLimit(1)
                Text(courseSubtitle(source))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        } icon: {
            Image(systemName: "book.closed")
        }
        .help(source.repository?.fullName ?? source.localPath ?? source.title)
        .contextMenu {
            if selectedCourseID == source.id {
                Button("刷新课程") { onRefreshCourse(source) }
                    .disabled(syncing)
            }
            if let path = source.localPath {
                Button("在访达中显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
            }
            if let repository = source.repository,
               let url = URL(string: "https://github.com/" + repository.fullName) {
                Button("在 GitHub 打开") { NSWorkspace.shared.open(url) }
            }
            Divider()
            Button("移除课程…", role: .destructive) { onRemoveCourse(source) }
                .disabled(syncing)
        }
    }
}
