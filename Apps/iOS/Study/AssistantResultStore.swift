import Foundation
import AICore

struct AssistantStudyItems: Codable {
    let items: [AIStudyItemDraft]
    let source: StudySource?
}

actor AssistantTextBuffer {
    private let snapshotID: UUID?
    private let prefix: String
    private var lastSnapshot = Date.distantPast
    private(set) var text = ""

    init(snapshotID: UUID? = nil, prefix: String = "") {
        self.snapshotID = snapshotID
        self.prefix = prefix
    }

    func set(_ text: String) {
        self.text = text
        if let snapshotID, !text.isEmpty, Date().timeIntervalSince(lastSnapshot) >= 0.65 {
            lastSnapshot = .now
            try? AssistantResultStore.shared.save(prefix + text, id: snapshotID)
        }
    }
}

struct AssistantResultStore {
    static let shared = Self(directory: URL.applicationSupportDirectory.appendingPathComponent("LearningReader/AssistantResults"))
    let directory: URL

    func save<Value: Encodable>(_ value: Value, id: UUID) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: file(id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func load<Value: Decodable>(_ type: Value.Type, id: UUID) throws -> Value {
        try JSONDecoder().decode(type, from: Data(contentsOf: file(id)))
    }

    private func file(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("json")
    }
}
