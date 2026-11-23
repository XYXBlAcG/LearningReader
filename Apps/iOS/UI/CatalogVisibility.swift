import SwiftUI
import LearningCore

struct CatalogVisibility: Codable, Hashable, Sendable {
    var hiddenSections: Set<String> = []
    var hiddenPaths: Set<String> = []
    var hiddenDocuments: Set<String> = []

    init() {}

    private enum CodingKeys: String, CodingKey {
        case hiddenSections, hiddenPaths, hiddenDocuments
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hiddenSections = try container.decodeIfPresent(Set<String>.self, forKey: .hiddenSections) ?? []
        hiddenPaths = try container.decodeIfPresent(Set<String>.self, forKey: .hiddenPaths) ?? []
        hiddenDocuments = try container.decodeIfPresent(Set<String>.self, forKey: .hiddenDocuments) ?? []
    }

    func hides(path: String, kind: String) -> Bool {
        hiddenDocuments.contains(kind + ":" + path) || hidesByContainer(path: path, kind: kind)
    }

    func hidesBySection(path: String, kind: String) -> Bool {
        for key in hiddenSections {
            let parts = key.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, String(parts[0]) == kind else { continue }
            let root = String(parts[1])
            if root == "." || root.isEmpty || path == root || path.hasPrefix(root + "/") { return true }
        }
        return false
    }

    func hidesByContainer(path: String, kind: String) -> Bool {
        hidesBySection(path: path, kind: kind) || hiddenPaths.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    func filter(_ nodes: [CourseNavigationNode], kind: DocumentKind) -> [CourseNavigationNode] {
        nodes.compactMap { node in
            if hides(path: node.path, kind: node.item?.target.kind.rawValue ?? kind.rawValue) { return nil }
            if let children = node.children {
                let kept = filter(children, kind: kind)
                if kept.isEmpty && node.item == nil { return nil }
                return CourseNavigationNode(id: node.id, label: node.label, path: node.path, item: node.item, children: kept)
            }
            return node
        }
    }
}

@MainActor
final class CatalogVisibilityStore: ObservableObject {
    @Published private var values: [String: CatalogVisibility] = [:]
    private let key = "catalogVisibility"

    init() {
        if let data = UserDefaults.standard.data(forKey: key), let decoded = try? JSONDecoder().decode([String: CatalogVisibility].self, from: data) {
            values = decoded
        }
    }

    func visibility(for courseID: String) -> CatalogVisibility { values[courseID] ?? CatalogVisibility() }

    func setSection(_ section: CourseSection, hidden: Bool, courseID: String) {
        setSection(kind: section.kind, path: section.path, hidden: hidden, courseID: courseID)
    }

    func setSection(kind: DocumentKind, path: String, hidden: Bool, courseID: String) {
        var value = visibility(for: courseID)
        let key = kind.rawValue + ":" + path
        if hidden {
            value.hiddenSections.insert(key)
        } else {
            value.hiddenSections.remove(key)
            if path != "." && !path.isEmpty { value.hiddenPaths.remove(path) }
        }
        values[courseID] = value
        save()
    }

    func setPath(_ path: String, hidden: Bool, courseID: String) {
        var value = visibility(for: courseID)
        if hidden { value.hiddenPaths.insert(path) } else { value.hiddenPaths.remove(path) }
        values[courseID] = value
        save()
    }

    func setDocument(kind: String, path: String, hidden: Bool, courseID: String) {
        var value = visibility(for: courseID)
        let key = kind + ":" + path
        if hidden { value.hiddenDocuments.insert(key) } else { value.hiddenDocuments.remove(key) }
        values[courseID] = value
        save()
    }

    func reset(courseID: String) {
        values[courseID] = CatalogVisibility()
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(values) { UserDefaults.standard.set(data, forKey: key) }
    }
}

struct CatalogVisibilityView: View {
    let snapshot: CourseSnapshot
    let courseID: String
    @ObservedObject var store: CatalogVisibilityStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var index: CourseNavigationIndex? {
        guard let data = snapshot.course.indices["index.json"] else { return nil }
        return try? CourseNavigationIndex(data: data)
    }

    private struct SectionRow: Identifiable {
        let id: String
        let kind: DocumentKind
        let path: String
        let title: String
    }

    private struct FolderRow: Identifiable {
        let path: String
        let title: String
        let kind: DocumentKind
        var id: String { path }
    }

    private struct DocumentRow: Identifiable {
        let id: String
        let title: String
        let kind: DocumentKind
        let path: String
    }

    private var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var allSections: [SectionRow] {
        snapshot.course.manifest.sections.map {
            SectionRow(id: $0.kind.rawValue + ":" + $0.path, kind: $0.kind, path: $0.path, title: $0.title)
        }
    }

    private var allFolders: [FolderRow] {
        guard let index else { return [] }
        var result: [FolderRow] = []
        var seen = Set<String>()
        for section in snapshot.course.manifest.sections {
            collectFolders(index.tree(kind: section.kind, sectionRoot: section.path), kind: section.kind, result: &result, seen: &seen)
        }
        let sectionRoots = Set(snapshot.course.manifest.sections.map(\.path).filter { $0 != "." && !$0.isEmpty })
        return result.filter { !sectionRoots.contains($0.path) }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private var allDocuments: [DocumentRow] {
        if let index {
            return index.items.map { DocumentRow(id: $0.id, title: $0.label, kind: $0.target.kind, path: $0.target.path) }
        }
        return snapshot.course.documents.map {
            DocumentRow(id: $0.kind.rawValue + ":" + $0.path, title: URL(fileURLWithPath: $0.path).deletingPathExtension().lastPathComponent, kind: $0.kind, path: $0.path)
        }
    }

    private var hiddenSections: [SectionRow] {
        let value = store.visibility(for: courseID)
        return allSections.filter { value.hiddenSections.contains($0.id) }
    }

    private var hiddenFolders: [FolderRow] {
        let value = store.visibility(for: courseID)
        var rows = allFolders.filter { value.hiddenPaths.contains($0.path) }
        let known = Set(rows.map(\.path))
        for path in value.hiddenPaths where !known.contains(path) {
            rows.append(FolderRow(path: path, title: path, kind: .note))
        }
        return rows.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private var hiddenDocuments: [DocumentRow] {
        let value = store.visibility(for: courseID)
        var rows = allDocuments.filter { value.hiddenDocuments.contains($0.id) }
        let known = Set(rows.map(\.id))
        for key in value.hiddenDocuments where !known.contains(key) {
            let parts = key.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, let kind = DocumentKind(rawValue: String(parts[0])) else { continue }
            let path = String(parts[1])
            rows.append(DocumentRow(id: key, title: URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent, kind: kind, path: path))
        }
        return rows.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private var filteredSections: [SectionRow] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return allSections }
        return allSections.filter { $0.title.localizedCaseInsensitiveContains(value) || $0.path.localizedCaseInsensitiveContains(value) }
    }

    private var filteredFolders: [FolderRow] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return allFolders }
        let hidden = store.visibility(for: courseID)
        return allFolders.filter {
            !hidden.hidesBySection(path: $0.path, kind: $0.kind.rawValue) &&
            ($0.title.localizedCaseInsensitiveContains(value) || $0.path.localizedCaseInsensitiveContains(value))
        }
    }

    private var filteredDocuments: [DocumentRow] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return allDocuments }
        let hidden = store.visibility(for: courseID)
        return allDocuments.filter {
            !hidden.hidesByContainer(path: $0.path, kind: $0.kind.rawValue) &&
            ($0.title.localizedCaseInsensitiveContains(value) || $0.path.localizedCaseInsensitiveContains(value))
        }
    }

    private var hasHidden: Bool {
        let value = store.visibility(for: courseID)
        return !value.hiddenSections.isEmpty || !value.hiddenPaths.isEmpty || !value.hiddenDocuments.isEmpty
    }

    var body: some View {
        NavigationStack {
            List {
                if isSearching {
                    if !filteredSections.isEmpty {
                        Section("章节") {
                            ForEach(filteredSections) { section in
                                Toggle(section.title, isOn: Binding(
                                    get: { !store.visibility(for: courseID).hiddenSections.contains(section.id) },
                                    set: { store.setSection(CourseSection(kind: section.kind, path: section.path, title: section.title), hidden: !$0, courseID: courseID) }
                                ))
                            }
                        }
                    }
                    if !filteredFolders.isEmpty {
                        Section("文件夹") {
                            ForEach(filteredFolders) { folder in
                                Toggle(folder.title, isOn: Binding(
                                    get: { !store.visibility(for: courseID).hiddenPaths.contains(folder.path) },
                                    set: { store.setPath(folder.path, hidden: !$0, courseID: courseID) }
                                ))
                            }
                        }
                    }
                    if !filteredDocuments.isEmpty {
                        Section("文档") {
                            ForEach(filteredDocuments) { document in
                                Toggle(document.title, isOn: Binding(
                                    get: { !store.visibility(for: courseID).hiddenDocuments.contains(document.id) },
                                    set: { store.setDocument(kind: document.kind.rawValue, path: document.path, hidden: !$0, courseID: courseID) }
                                ))
                            }
                        }
                    }
                    if filteredSections.isEmpty && filteredFolders.isEmpty && filteredDocuments.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                } else if !hasHidden {
                    ContentUnavailableView("没有隐藏的内容", systemImage: "eye.slash")
                } else {
                    if !hiddenSections.isEmpty {
                        Section("已隐藏的章节") {
                            ForEach(hiddenSections) { section in
                                restoreRow(section.title) { store.setSection(CourseSection(kind: section.kind, path: section.path, title: section.title), hidden: false, courseID: courseID) }
                            }
                        }
                    }
                    if !hiddenFolders.isEmpty {
                        Section("已隐藏的文件夹") {
                            ForEach(hiddenFolders) { folder in
                                restoreRow(folder.title) { store.setPath(folder.path, hidden: false, courseID: courseID) }
                            }
                        }
                    }
                    if !hiddenDocuments.isEmpty {
                        Section("已隐藏的文档") {
                            ForEach(hiddenDocuments) { document in
                                restoreRow(document.title) { store.setDocument(kind: document.kind.rawValue, path: document.path, hidden: false, courseID: courseID) }
                            }
                        }
                    }
                    Section {
                        Button("全部显示") { store.reset(courseID: courseID) }
                    }
                }
            }
            .searchable(text: $query, prompt: "搜索章节、文件夹或文档")
            .navigationTitle("管理显示内容")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }

    private func restoreRow(_ title: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text(title).lineLimit(2)
            Spacer(minLength: 0)
            Button("恢复", systemImage: "arrow.uturn.backward", action: action)
                .buttonStyle(.borderless)
        }
    }

    private func collectFolders(_ nodes: [CourseNavigationNode], kind: DocumentKind, result: inout [FolderRow], seen: inout Set<String>) {
        for node in nodes where node.item == nil {
            if seen.insert(node.path).inserted { result.append(FolderRow(path: node.path, title: node.label, kind: kind)) }
            collectFolders(node.children ?? [], kind: kind, result: &result, seen: &seen)
        }
    }
}
