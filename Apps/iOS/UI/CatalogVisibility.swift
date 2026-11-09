import SwiftUI
import LearningCore

struct CatalogVisibility: Codable {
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
        var value = visibility(for: courseID)
        let key = section.kind.rawValue + ":" + section.path
        if hidden {
            value.hiddenSections.insert(key)
        } else {
            value.hiddenSections.remove(key)
            if section.path != "." && !section.path.isEmpty { value.hiddenPaths.remove(section.path) }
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

    private struct FolderRow: Identifiable {
        let path: String
        let title: String
        var id: String { path }
    }

    private struct DocumentRow: Identifiable {
        let id: String
        let title: String
        let kind: DocumentKind
        let path: String
    }

    private var folders: [FolderRow] {
        guard let index else { return [] }
        let value = store.visibility(for: courseID)
        var seen = Set<String>()
        var result: [FolderRow] = []
        for section in snapshot.course.manifest.sections {
            for node in index.tree(kind: section.kind, sectionRoot: section.path) where node.item == nil {
                if seen.insert(node.path).inserted, !value.hidesBySection(path: node.path, kind: section.kind.rawValue) {
                    result.append(FolderRow(path: node.path, title: node.label))
                }
            }
        }
        return result
    }

    private var documents: [DocumentRow] {
        let value = store.visibility(for: courseID)
        let rows: [DocumentRow]
        if let index {
            rows = index.items.map { DocumentRow(id: $0.id, title: $0.label, kind: $0.target.kind, path: $0.target.path) }
        } else {
            rows = snapshot.course.documents.map {
                DocumentRow(id: $0.kind.rawValue + ":" + $0.path, title: URL(fileURLWithPath: $0.path).deletingPathExtension().lastPathComponent, kind: $0.kind, path: $0.path)
            }
        }
        return rows.filter { !value.hidesByContainer(path: $0.path, kind: $0.kind.rawValue) }
    }

    private var filteredSections: [CourseSection] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return snapshot.course.manifest.sections }
        return snapshot.course.manifest.sections.filter { $0.title.localizedCaseInsensitiveContains(value) || $0.path.localizedCaseInsensitiveContains(value) }
    }

    private var filteredFolders: [FolderRow] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return folders }
        return folders.filter { $0.title.localizedCaseInsensitiveContains(value) || $0.path.localizedCaseInsensitiveContains(value) }
    }

    private var filteredDocuments: [DocumentRow] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return documents }
        return documents.filter { $0.title.localizedCaseInsensitiveContains(value) || $0.path.localizedCaseInsensitiveContains(value) }
    }

    var body: some View {
        NavigationStack {
            List {
                if !filteredSections.isEmpty {
                    Section("章节") {
                        ForEach(filteredSections, id: \.path) { section in
                            Toggle(section.title, isOn: Binding(
                                get: { !store.visibility(for: courseID).hiddenSections.contains(section.kind.rawValue + ":" + section.path) },
                                set: { store.setSection(section, hidden: !$0, courseID: courseID) }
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
                Section {
                    Button("全部显示") { store.reset(courseID: courseID) }
                }
            }
            .searchable(text: $query, prompt: "搜索章节、文件夹或文档")
            .navigationTitle("管理显示内容")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}
