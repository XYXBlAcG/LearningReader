import Foundation

enum ClassroomCitation {
    static let host = "classroom-source.zhixu.invalid"

    struct Target: Identifiable {
        let attachment: ClassroomAttachment
        let page: Int?
        var id: String { attachment.id.uuidString + ":" + String(page ?? 0) }
    }

    static func markdown(_ text: String, sources: [ClassroomAttachment], pages: [UUID: [Int]]?) -> String {
        guard let expression = try? NSRegularExpression(pattern: #"(?<!\[)\[S([1-9][0-9]*)(?:\s+p([1-9][0-9]*))?\](?!\()"#) else { return text }
        var result = text
        for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let label = Range(match.range, in: text),
                  let number = Range(match.range(at: 1), in: text),
                  let index = Int(text[number]) else { continue }
            let page = Range(match.range(at: 2), in: text).flatMap { Int(text[$0]) }
            guard let _ = target(index, page: page, sources: sources, pages: pages),
                  let replace = Range(match.range, in: result) else { continue }
            let path = "/" + String(index) + (page.map { "/" + String($0) } ?? "")
            result.replaceSubrange(replace, with: String(text[label]) + "(https://" + host + path + ")")
        }
        return result
    }

    static func resolve(_ url: URL, sources: [ClassroomAttachment], pages: [UUID: [Int]]?) -> Target? {
        let parts = url.path.split(separator: "/")
        guard url.scheme == "https", url.host == host, url.query == nil, url.fragment == nil,
              (1...2).contains(parts.count), let index = Int(parts[0]) else { return nil }
        let page = parts.count == 2 ? Int(parts[1]) : nil
        guard parts.count == 1 || page != nil else { return nil }
        return target(index, page: page, sources: sources, pages: pages)
    }

    private static func target(_ index: Int, page: Int?, sources: [ClassroomAttachment], pages: [UUID: [Int]]?) -> Target? {
        guard index > 0, index <= sources.count else { return nil }
        let item = sources[index - 1]
        if let page {
            guard page > 0 else { return nil }
            if let pages {
                guard pages[item.id]?.contains(page) == true else { return nil }
            } else if item.kind == .image {
                guard page == 1 else { return nil }
            } else {
                guard item.kind.supportsPages(name: item.name), item.selectedPages?.contains(page) ?? (page <= 20) else { return nil }
            }
        }
        return Target(attachment: item, page: page)
    }
}
