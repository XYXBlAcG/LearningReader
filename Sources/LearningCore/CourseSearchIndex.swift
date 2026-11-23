import Foundation

public struct CourseSearchIndex: Sendable {
    private struct Section: Decodable, Sendable {
        let kind: DocumentKind
        let path: String
        let documentLabel: String?
        let heading: String?
        let anchor: String?
        let text: String
    }

    private struct Payload: Decodable { let sections: [Section] }
    private struct Entry: Sendable {
        let section: Section
        let heading: String
        let title: String
        let body: String
        let quality: ContentQuality
    }

    private let entries: [Entry]

    private struct ContentQuality: Sendable {
        let lengthBonus: Int
        let navigation: Bool

        init(source: String?, path: String) {
            let lines = source?.split(whereSeparator: \.isNewline) ?? []
            let body = lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
            let prose = body.filter { !$0.contains("](") && !$0.contains("[[") }
            let characters = prose.reduce(0) { $0 + $1.count }
            let linked = body.count - prose.count
            let filename = (path as NSString).lastPathComponent
            let namedEntry = filename.contains("章节入口") || filename.contains("课程入口")
            navigation = characters < 160 && (namedEntry || (linked >= 2 && linked * 2 >= body.count))
            let bytes = source?.utf8.count ?? 0
            lengthBonus = min(160, characters / 35 + bytes / 300)
        }
    }

    public init(data: Data, documents: [CourseDocument] = []) throws {
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        let quality = Dictionary(documents.map { document in
            (document.kind.rawValue + ":" + document.path, ContentQuality(source: document.source, path: document.path))
        }, uniquingKeysWith: { first, _ in first })
        entries = payload.sections.map { section in
            let heading = Self.normalize(section.heading ?? "")
                .replacingOccurrences(of: #"^(?:\d+[.、_\-\s]+|[a-z]+-\w+-\d+\s+)"#, with: "", options: .regularExpression)
            let title = Self.normalize(section.documentLabel?.components(separatedBy: " · ").last ?? "")
            return Entry(section: section, heading: heading, title: title, body: Self.normalize(section.text), quality: quality[section.kind.rawValue + ":" + section.path] ?? ContentQuality(source: nil, path: section.path))
        }
    }

    public func results(for query: String, limit: Int = 60, excluding: (ReaderDocumentTarget) -> Bool = { _ in false }) -> [ReaderSearchResult] {
        let phrase = Self.normalize(query)
        let terms = phrase.split(whereSeparator: { $0.isWhitespace || "、，,；;？?".contains($0) }).map(String.init)
        guard !terms.isEmpty, limit > 0 else { return [] }
        var best: [String: (index: Int, score: Int)] = [:]
        for (index, entry) in entries.enumerated() {
            let section = entry.section
            let target = ReaderDocumentTarget(kind: section.kind, path: section.path, anchor: section.anchor ?? "")
            guard !excluding(target), terms.allSatisfy({ entry.heading.contains($0) || entry.title.contains($0) || entry.body.contains($0) }) else { continue }
            var score = 0
            if entry.heading == phrase { score += 1200 }
            else if entry.heading.hasPrefix(phrase) { score += 750 }
            else if entry.heading.contains(phrase) { score += 450 }
            if entry.title == phrase { score += 850 }
            else if entry.title.hasPrefix(phrase) { score += 420 }
            else if entry.title.contains(phrase) { score += 220 }
            if entry.body.contains(phrase) { score += 210 }
            for term in terms {
                if entry.heading.contains(term) { score += 64 }
                if entry.title.contains(term) { score += 36 }
                if entry.body.contains(term) { score += 12 }
            }
            if terms.count > 1, let start = entry.body.range(of: terms[0])?.lowerBound {
                let nearby = entry.body[start...].prefix(120)
                if terms.allSatisfy({ nearby.contains($0) }) { score += 90 }
            }
            score += entry.quality.lengthBonus
            if entry.quality.navigation, !phrase.contains("入口"), !phrase.contains("目录") { score -= 1600 }
            let key = section.kind.rawValue + ":" + section.path
            if score > (best[key]?.score ?? Int.min) { best[key] = (index, score) }
        }
        return best.values.sorted { $0.score == $1.score ? $0.index < $1.index : $0.score > $1.score }.prefix(limit).map { match in
            let section = entries[match.index].section
            let text = section.text
            let hits = ([query.trimmingCharacters(in: .whitespacesAndNewlines)] + terms).compactMap { text.range(of: $0, options: [.caseInsensitive, .widthInsensitive]) }
            let center = hits.first?.lowerBound ?? text.startIndex
            let start = text.index(center, offsetBy: -25, limitedBy: text.startIndex) ?? text.startIndex
            let end = text.index(start, offsetBy: 110, limitedBy: text.endIndex) ?? text.endIndex
            let snippet = (start == text.startIndex ? "" : "…") + text[start..<end] + (end == text.endIndex ? "" : "…")
            return ReaderSearchResult(kind: section.kind, path: section.path, anchor: section.anchor, heading: section.heading, documentLabel: section.documentLabel, snippet: snippet)
        }
    }

    private static func normalize(_ value: String) -> String {
        value.precomposedStringWithCompatibilityMapping.lowercased()
            .replacingOccurrences(of: "\\infty", with: "∞")
            .replacingOccurrences(of: "\\varepsilon", with: "ε")
            .replacingOccurrences(of: "\\epsilon", with: "ε")
            .replacingOccurrences(of: "\\delta", with: "δ")
            .replacingOccurrences(of: "\\to", with: "→")
            .replacingOccurrences(of: "$", with: "")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
