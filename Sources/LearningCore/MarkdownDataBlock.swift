import Foundation

enum MarkdownDataBlock {
    static func read(_ name: String, in markdown: String) throws -> Data? {
        guard markdown.contains(name), markdown.contains("```") || markdown.contains("~~~") else { return nil }
        var fence: (Character, Int, Bool)?
        var body: [Substring] = []
        var payload: Data?
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let current = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let indent = line.prefix(while: { $0 == " " }).count
            let marker = current.first
            let count = marker.map { character in current.prefix(while: { $0 == character }).count } ?? 0
            let markerLine = indent < 4 && !line.hasPrefix("\t") && count >= 3 && (marker == "`" || marker == "~")
            let suffix = markerLine ? current.dropFirst(count).trimmingCharacters(in: .whitespaces) : ""
            if let active = fence {
                if markerLine, marker == active.0, count >= active.1, suffix.isEmpty {
                    fence = nil
                    if active.2 {
                        guard payload == nil else { throw ReaderError.course("每个文档只能有一个 \(name) 题块。") }
                        payload = Data(body.joined(separator: "\n").utf8)
                        body.removeAll()
                    }
                } else if active.2 { body.append(line) }
            } else if markerLine, let marker {
                fence = (marker, count, suffix == name)
            }
        }
        guard fence?.2 != true else { throw ReaderError.course("\(name) 题块缺少结束围栏。") }
        return payload
    }
}
