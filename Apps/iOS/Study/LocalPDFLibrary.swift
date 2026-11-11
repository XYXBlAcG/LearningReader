import SwiftUI
import Foundation

struct LocalPDF: Codable, Identifiable, Sendable {
    let id: UUID
    var name: String
    let filename: String
    var openedAt: Date
}

@MainActor
final class LocalPDFLibrary: ObservableObject {
    @Published private(set) var files: [LocalPDF] = []
    private let root: URL
    private let index: URL

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = support.appendingPathComponent("LearningReader/PDFs", isDirectory: true)
        index = root.appendingPathComponent("index.json")
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            if let data = try? Data(contentsOf: index) {
                files = try JSONDecoder().decode([LocalPDF].self, from: data)
            }
        } catch {
            files = []
        }
    }

    func importFile(_ url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let filename = UUID().uuidString + ".pdf"
        let destination = root.appendingPathComponent(filename)
        try FileManager.default.copyItem(at: url, to: destination)
        let file = LocalPDF(id: UUID(), name: url.deletingPathExtension().lastPathComponent, filename: filename, openedAt: Date())
        files.insert(file, at: 0)
        try save()
    }

    func remove(_ file: LocalPDF) throws {
        let url = fileURL(for: file)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        files.removeAll { $0.id == file.id }
        try save()
    }

    func markOpened(_ file: LocalPDF) {
        guard let position = files.firstIndex(where: { $0.id == file.id }) else { return }
        files[position].openedAt = Date()
        try? save()
    }

    func fileURL(for file: LocalPDF) -> URL {
        root.appendingPathComponent(file.filename)
    }

    private func save() throws {
        let data = try JSONEncoder().encode(files)
        try data.write(to: index, options: .atomic)
    }
}
