import Foundation
import Combine

@MainActor
final class CoursePinnedStore: ObservableObject {
    private struct CoursePins: Codable, Equatable {
        var keys: [String] = []
        var removedBeforeImport: [String] = []
        var imported = false
    }

    @Published private var courses: [String: CoursePins] = [:]
    private let url: URL
    private let loadError: Error?

    init(url: URL = URL.applicationSupportDirectory.appendingPathComponent("LearningReader/Reading/course-pins.json")) {
        self.url = url
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                courses = try JSONDecoder().decode([String: CoursePins].self, from: Data(contentsOf: url))
                loadError = nil
            } catch {
                loadError = error
            }
        } else {
            loadError = nil
        }
    }

    func keys(for courseID: String) -> [String] { courses[courseID]?.keys ?? [] }

    func toggle(_ key: String, courseID: String) throws {
        guard !courseID.isEmpty else { return }
        var value = courses[courseID] ?? CoursePins()
        if value.keys.contains(key) {
            value.keys.removeAll { $0 == key }
            if !value.imported, !value.removedBeforeImport.contains(key) { value.removedBeforeImport.append(key) }
        } else {
            value.keys.insert(key, at: 0)
            value.removedBeforeImport.removeAll { $0 == key }
        }
        try commit(value, courseID: courseID)
    }

    func importLegacy(_ keys: [String], courseID: String) throws {
        var value = courses[courseID] ?? CoursePins()
        guard !value.imported else { return }
        var seen = Set(value.keys + value.removedBeforeImport)
        value.keys.append(contentsOf: keys.filter {
            ($0.hasPrefix("note:") || $0.hasPrefix("exercise:")) && seen.insert($0).inserted
        })
        value.removedBeforeImport.removeAll()
        value.imported = true
        try commit(value, courseID: courseID)
    }

    func applyAliases(_ aliases: [String: [String: String]], courseID: String) throws {
        guard var value = courses[courseID], !aliases.isEmpty else { return }
        func canonical(_ key: String) -> String {
            guard let colon = key.firstIndex(of: ":") else { return key }
            let kind = String(key[..<colon]), path = String(key[key.index(after: colon)...])
            return kind + ":" + (aliases[kind]?[path] ?? path)
        }
        var seen = Set<String>()
        value.keys = value.keys.map(canonical).filter { seen.insert($0).inserted }
        seen.removeAll()
        value.removedBeforeImport = value.removedBeforeImport.map(canonical).filter { seen.insert($0).inserted }
        try commit(value, courseID: courseID)
    }

    private func commit(_ value: CoursePins, courseID: String) throws {
        if let loadError { throw loadError }
        guard courses[courseID] != value else { return }
        var next = courses
        next[courseID] = value
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(next).write(to: url, options: .atomic)
        courses = next
    }
}
