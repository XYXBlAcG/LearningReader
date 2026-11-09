import SwiftUI
import LearningCore

struct CatalogVisibility: Codable {
    var hiddenSections: Set<String> = []
    var hiddenPaths: Set<String> = []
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
            if section.path != "." && !section.path.isEmpty { value.hiddenPaths.insert(section.path) }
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

    func reset(courseID: String) {
        values[courseID] = CatalogVisibility()
        save()
    }

    func isHidden(_ path: String, kind: String, courseID: String) -> Bool {
        let value = visibility(for: courseID)
        if value.hiddenSections.contains(kind + ":" + path) { return true }
        return value.hiddenPaths.contains { path == $0 || path.hasPrefix($0 + "/") }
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
        let id: String
        let title: String
    }

    private var folders: [FolderRow] {
        guard let index else { return [] }
        var seen = Set<String>()
        var result: [FolderRow] = []
        for section in snapshot.course.manifest.sections {
            for node in index.tree(kind: section.kind, sectionRoot: section.path) where node.item == nil {
                if seen.insert(node.path).inserted { result.append(FolderRow(id: node.path, title: node.label)) }
            }
        }
        return result
    }

    private var filteredSections: [CourseSection] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return snapshot.course.manifest.sections }
        return snapshot.course.manifest.sections.filter { $0.title.localizedCaseInsensitiveContains(value) || $0.path.localizedCaseInsensitiveContains(value) }
    }

    private var filteredFolders: [FolderRow] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return folders }
        return folders.filter { $0.title.localizedCaseInsensitiveContains(value) || $0.id.localizedCaseInsensitiveContains(value) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("章节") {
                    ForEach(filteredSections, id: \.path) { section in
                        Toggle(section.title, isOn: Binding(
                            get: { !store.visibility(for: courseID).hiddenSections.contains(section.kind.rawValue + ":" + section.path) },
                            set: { store.setSection(section, hidden: !$0, courseID: courseID) }
                        ))
                    }
                }
                if !filteredFolders.isEmpty {
                    Section("文件夹") {
                        ForEach(filteredFolders) { folder in
                            Toggle(folder.title, isOn: Binding(
                                get: { !store.visibility(for: courseID).hiddenPaths.contains(folder.id) },
                                set: { store.setPath(folder.id, hidden: !$0, courseID: courseID) }
                            ))
                        }
                    }
                }
                Section {
                    Button("全部显示") { store.reset(courseID: courseID) }
                }
            }
            .searchable(text: $query, prompt: "搜索章节或文件夹")
            .navigationTitle("管理显示内容")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}
