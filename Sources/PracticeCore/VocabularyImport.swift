import Foundation
import AICore

public struct VocabularyImport: Sendable {
    public static let sourceKind = "personal-vocabulary"
    public let name: String
    public let recalls: [RecallExercise]

    public init(name: String, text: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw InvalidList("请填写词库名称。") }
        guard text.utf8.count <= 2_000_000 else { throw InvalidList("词表不能超过 2 MB。") }
        let key = Self.sourceKind + ":" + StudySource.hash(name)
        var seen = Set<String>()
        var words: [RecallExercise] = []
        let normalizedText = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        for (index, raw) in normalizedText.components(separatedBy: "\n").enumerated() {
            let line = index == 0 && raw.hasPrefix("\u{FEFF}") ? String(raw.dropFirst()) : raw
            guard !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let fields = line.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count == 2, !fields[0].isEmpty, !fields[1].isEmpty else {
                throw InvalidList("第 \(index + 1) 行需要英文和中文释义两列，用制表符分隔。")
            }
            let term = fields[0]
            let meaning = fields[1]
            let id = StudySource.hash(term.lowercased().precomposedStringWithCanonicalMapping + "\n" + meaning.precomposedStringWithCanonicalMapping)
            guard seen.insert(id).inserted else { continue }
            let source = StudySource(courseID: key, kind: Self.sourceKind, path: name, anchor: id, courseKey: key)
            words.append(.init(title: term, question: term, answer: meaning, source: source))
        }
        guard !words.isEmpty else { throw InvalidList("请添加至少一个词。") }
        self.name = name
        recalls = words
    }

    private struct InvalidList: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}
