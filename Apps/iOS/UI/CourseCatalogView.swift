import SwiftUI
import UniformTypeIdentifiers
import LearningCore

struct CourseCatalogView: View {
    let snapshot: CourseSnapshot
    let courseID: String
    @ObservedObject var reader: ReaderController
    @ObservedObject var visibility: CatalogVisibilityStore
    @ObservedObject var html: WebWorkspaceModel
    @ObservedObject var pdf: LocalPDFLibrary
    @ObservedObject var notes: HandwrittenNoteStore
    let onOpenPDF: (LocalPDF) -> Void
    let onCourses: () -> Void
    var onStudies: (() -> Void)?
    var onAgent: (() -> Void)?
    var onGlossary:(()->Void)?
    var onLocalFiles:(()->Void)?
    var onToolbox:(()->Void)?
    let onOpen: (ReaderDocumentTarget) -> Void
    var showsNotes = false
    var selectedNoteID: UUID?
    var onCreateNote: () -> Void = {}
    var onOpenNote: (HandwrittenNote) -> Void = { _ in }
    var onDeleteNote: (HandwrittenNote) -> Void = { _ in }
    @State private var index: CourseNavigationIndex?
    @State private var managing = false
    @State private var expansion = CourseTreeExpansion()
    @State private var collapsedSections = Set<String>()
    @State private var query = ""
    @State private var searchSections: [CatalogSearchSection] = []
    @State private var issue: String?

    private var currentTarget: ReaderDocumentTarget? {
        guard let state = reader.state, let raw = state.documentKind, let kind = DocumentKind(rawValue: raw) else { return nil }
        return ReaderDocumentTarget(kind: kind, path: state.path)
    }
    private var visibleResults: [ReaderSearchResult] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return [] }
        let hidden = visibility.visibility(for: courseID)
        return searchSections.compactMap { section in
            guard !hidden.hides(path: section.path, kind: section.kind.rawValue) else { return nil }
            let haystack = (section.heading ?? "") + "\n" + section.text
            guard haystack.localizedCaseInsensitiveContains(value) else { return nil }
            return ReaderSearchResult(kind: section.kind, path: section.path, anchor: section.anchor, heading: section.heading, documentLabel: section.documentLabel, snippet: snippet(section.text, query: value))
        }.prefix(60).map { $0 }
    }

    var body: some View {
        List {
            if query.isEmpty {
                if showsNotes {
                    CatalogNotesSection(store: notes, selectedNoteID: selectedNoteID, onCreate: onCreateNote, onOpen: onOpenNote, onDelete: onDeleteNote)
                }
                contentSections
                CatalogLocalFilesSection(html: html, pdf: pdf, onOpenPDF: onOpenPDF)
                toolsSection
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
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("管理显示内容", systemImage: "slider.horizontal.3") { managing = true }
            }
        }
        .sheet(isPresented: $managing) { CatalogVisibilityView(snapshot: snapshot, courseID: courseID, store: visibility) }
        .task(id: snapshot.id) {
            do {
                guard let data = snapshot.course.indices["index.json"] else { throw ReaderError.invalidIndex }
                index = try CourseNavigationIndex(data: data)
                if let search = snapshot.course.indices["search-index.json"] {
                    searchSections = (try? JSONDecoder().decode(CatalogSearchIndex.self, from: search).sections) ?? []
                }
                revealCurrent()
            } catch { issue = error.localizedDescription }
        }
        .onChange(of: currentTarget) { _, _ in revealCurrent() }
    }

    @ViewBuilder private var contentSections: some View {
        if let index {
            let hidden = visibility.visibility(for: courseID)
            let pinned = index.items.filter { (reader.state?.pinnedKeys ?? []).contains($0.id) && !hidden.hides(path: $0.target.path, kind: $0.target.kind.rawValue) }
            if !pinned.isEmpty {
                Section("置顶") {
                    ForEach(pinned) { item in
                        CatalogDocumentRow(item: item, reader: reader, visibility: visibility, courseID: courseID, onOpen: onOpen)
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
                                CourseDirectoryRows(nodes: nodes, expansion: $expansion, reader: reader, visibility: visibility, courseID: courseID, sectionKind: section.kind, sectionRoot: section.path, onOpen: onOpen)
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

    @ViewBuilder private var toolsSection: some View {
        Section("工具") {
            if let onAgent {
                Button("知序 Agent", systemImage: "sparkles", action: onAgent)
            }
            if let onGlossary {
                Button("课程术语库", systemImage: "text.book.closed", action: onGlossary)
            }
            if let onToolbox{Button("解题工具箱",systemImage:"rectangle.stack",action:onToolbox)}
            if let onLocalFiles{Button("本地文件与提交",systemImage:"folder.badge.gearshape",action:onLocalFiles)}
            Button("课程仓库", systemImage: "books.vertical", action: onCourses)
            if let onStudies {
                Button("本地讲解", systemImage: "tray.full", action: onStudies)
            }
        }
    }

    @ViewBuilder private var searchSection: some View {
        Section("搜索结果") {
            if let issue {
                Text(issue).font(.caption).foregroundStyle(.secondary)
            } else if visibleResults.isEmpty {
                Text("没有匹配的内容").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(visibleResults) { result in
                    Button {
                        onOpen(result.target)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(result.title).lineLimit(2)
                            if let snippet = result.snippet {
                                Text(snippet).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    }
                }
            }
        }
    }

    private func revealCurrent() {
        guard let index, let target = currentTarget else { return }
        for section in snapshot.course.manifest.sections {
            expansion.reveal(target, in: index.tree(kind: section.kind, sectionRoot: section.path))
        }
    }
}

struct CourseCatalogEmptyView: View {
    @ObservedObject var html: WebWorkspaceModel
    @ObservedObject var pdf: LocalPDFLibrary
    @ObservedObject var notes: HandwrittenNoteStore
    let onOpenPDF: (LocalPDF) -> Void
    let onCourses: () -> Void
    let onStudies: () -> Void
    var onAgent: (() -> Void)?
    var onLocalFiles:(()->Void)?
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
            CatalogLocalFilesSection(html: html, pdf: pdf, onOpenPDF: onOpenPDF)
            Section("工具") {
                if let onAgent {
                    Button("知序 Agent", systemImage: "sparkles", action: onAgent)
                }
                Button("课程仓库", systemImage: "books.vertical", action: onCourses)
                Button("本地讲解", systemImage: "tray.full", action: onStudies)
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

struct CatalogLocalFilesSection: View {
    @ObservedObject var html: WebWorkspaceModel
    @ObservedObject var pdf: LocalPDFLibrary
    let onOpenPDF: (LocalPDF) -> Void
    @State private var importingPDF = false
    @State private var issue: String?

    var body: some View {
        Section("本地文件") {
            Button("导入 HTML", systemImage: "doc.text") { html.picker = .file }
            Button("导入 PDF", systemImage: "doc.richtext") { importingPDF = true }
            ForEach(html.documents) { document in
                Button { html.open(document) } label: {
                    Label(document.name, systemImage: "safari").lineLimit(2)
                }
                .contextMenu { Button("移除导入副本", role: .destructive) { html.remove(document) } }
            }
            ForEach(pdf.files) { file in
                Button { onOpenPDF(file) } label: {
                    Label(file.name, systemImage: "doc.richtext").lineLimit(2)
                }
                .contextMenu { Button("移除 PDF", role: .destructive) { try? pdf.remove(file) } }
            }
        }
        .fileImporter(isPresented: $importingPDF, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            for url in urls {
                do { try pdf.importFile(url) } catch { issue = error.localizedDescription }
            }
        }
        .alert("导入 PDF", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("知道了") { issue = nil }
        } message: {
            Text(issue ?? "")
        }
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
                onOpen: onOpen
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
    private var isSectionRoot: Bool { !sectionRoot.isEmpty && sectionRoot != "." && node.path == sectionRoot }

    var body: some View {
        if let item = node.item {
            CatalogDocumentRow(item: item, reader: reader, visibility: visibility, courseID: courseID, onOpen: onOpen)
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

struct CatalogDocumentRow: View {
    let item: CourseNavigationItem
    @ObservedObject var reader: ReaderController
    @ObservedObject var visibility: CatalogVisibilityStore
    let courseID: String
    let onOpen: (ReaderDocumentTarget) -> Void
    private var selected: Bool { reader.state?.path == item.target.path && reader.state?.documentKind == item.target.kind.rawValue }

    var body: some View {
        Button { onOpen(item.target) } label: {
            HStack(spacing: 8) {
                Label(item.label, systemImage: item.target.kind == .note ? "doc.text" : "pencil.and.list.clipboard")
                    .lineLimit(2)
                    .foregroundStyle(selected ? AppTheme.accent : Color.primary)
                Spacer(minLength: 8)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button((reader.state?.pinnedKeys ?? []).contains(item.id) ? "取消置顶" : "置顶", systemImage: "pin") {
                reader.send("pinDocument", payload: ["kind": item.target.kind.rawValue, "path": item.target.path])
            }
            Button("不显示此内容", systemImage: "eye.slash") {
                visibility.setDocument(kind: item.target.kind.rawValue, path: item.target.path, hidden: true, courseID: courseID)
            }
        }
    }
}

private struct CatalogSearchIndex: Decodable {
    let version: Int
    let sections: [CatalogSearchSection]
}

private struct CatalogSearchSection: Decodable {
    let kind: DocumentKind
    let path: String
    let documentLabel: String?
    let heading: String?
    let anchor: String?
    let text: String
}

private func snippet(_ text: String, query: String) -> String {
    guard let range = text.range(of: query, options: .caseInsensitive) else { return String(text.prefix(120)) }
    let start = text.index(range.lowerBound, offsetBy: -36, limitedBy: text.startIndex) ?? text.startIndex
    let end = text.index(range.upperBound, offsetBy: 72, limitedBy: text.endIndex) ?? text.endIndex
    return String(text[start..<end])
}
