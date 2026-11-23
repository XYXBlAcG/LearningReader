import Foundation
import LearningCore

@MainActor
final class CatalogIndexCache {
    static let shared = CatalogIndexCache()
    private var indexes: [String: CourseNavigationIndex] = [:]
    private var searches: [String: CourseSearchIndex] = [:]
    private var indexTasks: [String: Task<CourseNavigationIndex, Error>] = [:]
    private var searchTasks: [String: Task<CourseSearchIndex, Error>] = [:]

    func cachedIndex(for snapshot: CourseSnapshot) -> CourseNavigationIndex? { indexes[snapshot.id] }

    func index(for snapshot: CourseSnapshot) async throws -> CourseNavigationIndex {
        if let value = indexes[snapshot.id] { return value }
        if let task = indexTasks[snapshot.id] { return try await task.value }
        guard let data = snapshot.course.indices["index.json"] else { throw ReaderError.invalidIndex }
        let task = Task.detached(priority: .userInitiated) { try CourseNavigationIndex(data: data) }
        indexTasks[snapshot.id] = task
        do {
            let value = try await task.value
            indexTasks[snapshot.id] = nil
            indexes[snapshot.id] = value
            evict(&indexes, keeping: snapshot.id)
            return value
        } catch {
            indexTasks[snapshot.id] = nil
            throw error
        }
    }

    func search(for snapshot: CourseSnapshot) async throws -> CourseSearchIndex {
        if let value = searches[snapshot.id] { return value }
        if let task = searchTasks[snapshot.id] { return try await task.value }
        guard let data = snapshot.course.indices["search-index.json"] else { throw ReaderError.invalidIndex }
        let documents = snapshot.course.documents
        let task = Task.detached(priority: .utility) { try CourseSearchIndex(data: data, documents: documents) }
        searchTasks[snapshot.id] = task
        do {
            let value = try await task.value
            searchTasks[snapshot.id] = nil
            searches[snapshot.id] = value
            evict(&searches, keeping: snapshot.id)
            return value
        } catch {
            searchTasks[snapshot.id] = nil
            throw error
        }
    }

    func results(for snapshot: CourseSnapshot, query: String, limit: Int, excluding: @escaping @Sendable (ReaderDocumentTarget) -> Bool = { _ in false }) async throws -> [ReaderSearchResult] {
        let index = try await search(for: snapshot)
        return try await BackgroundWork.run { index.results(for: query, limit: limit, excluding: excluding) }
    }

    func prewarm(_ snapshot: CourseSnapshot) {
        guard indexes[snapshot.id] == nil, indexTasks[snapshot.id] == nil else { return }
        Task { _ = try? await index(for: snapshot) }
    }

    private func evict<Value>(_ values: inout [String: Value], keeping id: String) {
        if values.count > 4 { values = values.filter { $0.key == id } }
    }
}

struct CourseSearchRequest: Hashable {
    let snapshotID: String?
    let query: String
    let visibility: CatalogVisibility

    @MainActor func results(in snapshot: CourseSnapshot, limit: Int) async throws -> [ReaderSearchResult] {
        try await Task.sleep(for: .milliseconds(150))
        let hidden = visibility
        let results = try await CatalogIndexCache.shared.results(for: snapshot, query: query, limit: limit) {
            hidden.hides(path: $0.path, kind: $0.kind.rawValue)
        }
        try Task.checkCancellation()
        return results
    }
}
