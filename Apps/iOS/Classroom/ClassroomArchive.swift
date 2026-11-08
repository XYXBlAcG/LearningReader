import Foundation
import ZIPFoundation

enum ClassroomArchive {
    static func package(lesson: ClassroomLesson, draft: ClassroomDraft, file: (ClassroomAttachment) throws -> URL) throws -> Data {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("知序课堂")
        let sources = folder.appendingPathComponent("sources")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        var note = "# " + lesson.title + "\n\n"
        note += "- 日期：" + lesson.date.formatted(date: .abbreviated, time: .shortened) + "\n"
        if let source = lesson.source { note += "- 章节：" + source.title + "（" + source.path + "）\n" }
        if !lesson.keywords.isEmpty { note += "- 关键词：" + lesson.keywords + "\n" }
        note += "\n" + draft.text + "\n"
        try Data(note.utf8).write(to: folder.appendingPathComponent("notes.md"))
        var manifest: [String: Any] = ["title": lesson.title, "date": ISO8601DateFormatter().string(from: lesson.date), "keywords": lesson.keywords, "model": draft.model, "confirmed": draft.confirmed, "sources": []]
        var entries: [[String: Any]] = []
        for (index, item) in draft.sources.enumerated() {
            let source = try file(item)
            let name = "S\(index + 1)-" + item.name.replacingOccurrences(of: "/", with: "-")
            let destination = sources.appendingPathComponent(name)
            try FileManager.default.copyItem(at: source, to: destination)
            var entry: [String: Any] = ["label": "S\(index + 1)", "name": item.name, "file": "sources/" + name, "kind": item.kind.rawValue]
            if let pages = item.selectedPages { entry["pages"] = pages }
            entries.append(entry)
        }
        manifest["sources"] = entries
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("manifest.json"))
        let zip = root.appendingPathComponent("Classroom.zip")
        try FileManager.default.zipItem(at: folder, to: zip, compressionMethod: .deflate)
        return try Data(contentsOf: zip)
    }
}
