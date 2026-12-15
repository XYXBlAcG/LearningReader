import Foundation
import AICore

struct AIConversationDraft: Codable {
    let profileID: UUID
    var record: StudyRecord
}

struct HomeChatStore {
    struct Entry: Codable, Identifiable {
        let id: UUID
        let title: String
        let updatedAt: Date
        let source: StudySource?
    }

    struct Index: Codable {
        var selected: UUID?
        var entries: [Entry] = []
    }

    let root: URL
    private var indexURL: URL { root.appendingPathComponent("home-chats.json") }
    private var legacyURL: URL { root.appendingPathComponent("home-conversation.json") }

    func loadIndex() throws -> Index {
        if FileManager.default.fileExists(atPath: indexURL.path) {
            return try JSONDecoder().decode(Index.self, from: Data(contentsOf: indexURL))
        }
        guard FileManager.default.fileExists(atPath: legacyURL.path) else { return Index() }
        let draft = try JSONDecoder().decode(AIConversationDraft.self, from: Data(contentsOf: legacyURL))
        var index = Index(selected: draft.record.id)
        try save(draft, in: &index)
        try select(index)
        return index
    }

    func load(_ id: UUID) throws -> AIConversationDraft {
        try JSONDecoder().decode(AIConversationDraft.self, from: Data(contentsOf: url(id)))
    }

    func save(_ draft: AIConversationDraft, in index: inout Index) throws {
        try write(draft, to: url(draft.record.id))
        index.entries.removeAll { $0.id == draft.record.id }
        index.entries.append(.init(id: draft.record.id, title: draft.record.title,
                                   updatedAt: draft.record.updatedAt, source: draft.record.source))
        index.entries.sort { $0.updatedAt > $1.updatedAt }
    }

    func delete(_ id: UUID, from index: inout Index) throws {
        index.entries.removeAll { $0.id == id }
        if index.selected == id { index.selected = nil }
        try select(index)
        try? FileManager.default.removeItem(at: url(id))
    }

    func select(_ index: Index) throws {
        try write(index, to: indexURL)
    }

    private func url(_ id: UUID) -> URL {
        root.appendingPathComponent("HomeChats/\(id.uuidString).json")
    }

    private func write<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
