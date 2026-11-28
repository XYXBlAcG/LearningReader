import Foundation
import UniformTypeIdentifiers

struct EnglishQuizShareInbox: Sendable {
    struct Entry: Codable, Identifiable, Equatable, Sendable {
        let id: UUID
        let name: String
        let receivedAt: Date
    }

    static let markdownIdentifier = "net.daringfireball.markdown"
    static let markdownType = UTType(markdownIdentifier) ?? UTType(filenameExtension: "md") ?? .plainText
    static let maximumBytes = 2 * 1024 * 1024
    let root: URL

    private struct Packet: Codable {
        let entry: Entry
        let data: Data
    }

    static func matches(_ data: Data) -> Bool {
        guard data.count <= maximumBytes, let markdown = String(data: data, encoding: .utf8) else { return false }
        return markdown.split(whereSeparator: \.isNewline).contains {
            let line = $0.trimmingCharacters(in: .whitespaces)
            guard let marker = line.first, marker == "`" || marker == "~" else { return false }
            let size = line.prefix { $0 == marker }.count
            return size >= 3 && line.dropFirst(size).trimmingCharacters(in: .whitespaces) == "quiz-review"
        }
    }

    static func readFile(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw CocoaError(.fileReadUnknown) }
        guard (values.fileSize ?? .max) <= maximumBytes else { throw CocoaError(.fileReadTooLarge) }
        return try Data(contentsOf: url)
    }

    @discardableResult
    func enqueue(_ data: Data, name: String) throws -> Entry {
        guard Self.matches(data) else { throw CocoaError(.fileReadCorruptFile) }
        let entry = Entry(id: UUID(), name: String(name.prefix(180)), receivedAt: .now)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(Packet(entry: entry, data: data)).write(to: file(entry.id), options: .atomic)
        return entry
    }

    func pending() throws -> [Entry] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        return urls.compactMap { url -> Entry? in
            guard url.pathExtension == "quiz", let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return nil }
            return try? packet(id).entry
        }.sorted { $0.receivedAt < $1.receivedAt }
    }

    func load(_ entry: Entry) throws -> Data { try packet(entry.id).data }

    func remove(_ entry: Entry) throws { try FileManager.default.removeItem(at: file(entry.id)) }

    private var directory: URL { root.appendingPathComponent("EnglishQuizShare", isDirectory: true) }

    private func file(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString).appendingPathExtension("quiz") }

    private func packet(_ id: UUID) throws -> Packet {
        let url = file(id)
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              (values.fileSize ?? .max) <= 3 * Self.maximumBytes / 2 else { throw CocoaError(.fileReadCorruptFile) }
        let packet = try JSONDecoder().decode(Packet.self, from: Data(contentsOf: url))
        guard packet.entry.id == id, Self.matches(packet.data) else { throw CocoaError(.fileReadCorruptFile) }
        return packet
    }
}
