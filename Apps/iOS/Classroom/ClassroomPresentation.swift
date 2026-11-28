import Foundation
import ZIPFoundation

struct ClassroomPresentation: Sendable {
    struct Page: Identifiable, Sendable {
        let number: Int
        let text: String
        var id: Int { number }
    }

    let url: URL

    func pages(_ requested: [Int]? = nil) throws -> [Page] {
        let archive = try Archive(url: url, accessMode: .read)
        let paths = try orderedSlidePaths(in: archive)
        let selection = requested ?? Array(1...paths.count)
        guard selection.allSatisfy({ (1...paths.count).contains($0) }) else { throw CocoaError(.fileReadCorruptFile) }
        return try selection.map { number in
            let content = try xml(at: paths[number - 1], in: archive)
            return Page(number: number, text: content.paragraphs.joined(separator: "\n"))
        }
    }

    private func orderedSlidePaths(in archive: Archive) throws -> [String] {
        let presentation = try xml(at: "ppt/presentation.xml", in: archive)
        let relations = try xml(at: "ppt/_rels/presentation.xml.rels", in: archive)
        guard !presentation.slideIDs.isEmpty, presentation.slideIDs.count <= 500 else { throw CocoaError(.fileReadCorruptFile) }
        return try presentation.slideIDs.map { id in
            guard let target = relations.slides[id], !target.contains("\\"), !target.contains(":") else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let decoded = target.removingPercentEncoding ?? target
            let path = decoded.hasPrefix("/") ? decoded : "/ppt/" + decoded
            let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
            guard normalized.hasPrefix("/ppt/") else { throw CocoaError(.fileReadCorruptFile) }
            return String(normalized.dropFirst())
        }
    }

    private func xml(at path: String, in archive: Archive) throws -> PresentationXML {
        guard let entry = archive[path], entry.type == .file, entry.uncompressedSize <= 2 * 1024 * 1024 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var data = Data()
        _ = try archive.extract(entry) { data.append($0) }
        let delegate = PresentationXML()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else { throw parser.parserError ?? CocoaError(.fileReadCorruptFile) }
        return delegate
    }
}

private final class PresentationXML: NSObject, XMLParserDelegate {
    private(set) var slideIDs: [String] = []
    private(set) var slides: [String: String] = [:]
    private(set) var paragraphs: [String] = []
    private var paragraph = ""
    private var readingText = false

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes attributesByName: [String: String]) {
        switch name.split(separator: ":").last {
        case "sldId":
            if let relation = attributesByName.first(where: { $0.key.hasSuffix(":id") })?.value { slideIDs.append(relation) }
        case "Relationship":
            if attributesByName["TargetMode"] != "External", attributesByName["Type"]?.hasSuffix("/slide") == true,
               let id = attributesByName["Id"], let target = attributesByName["Target"] { slides[id] = target }
        case "p": paragraph = ""
        case "t": readingText = true
        case "br": paragraph += "\n"
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters text: String) {
        if readingText { paragraph += text }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch name.split(separator: ":").last {
        case "t": readingText = false
        case "p":
            let text = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { paragraphs.append(text) }
        default: break
        }
    }
}
