import Foundation
import LearningCore

struct PrintBlock: Encodable {
    var heading = ""
    let markdown: String
    var lines = 0
    var keepTogether = false
    var isQuestion = false
    var imageURL: String?
    var imageAlt: String?
}

enum EnglishPaperPrint {
    static func blocks(_ paper: EnglishPaper, answerSpace: Bool) -> [PrintBlock] {
        var blocks: [PrintBlock] = []
        if let instructions = paper.instructions { blocks.append(.init(markdown: instructions)) }
        for part in paper.documentParts {
            if paper.documentParts.count > 1 {
                blocks.append(.init(heading: part.title, markdown: part.minutes.map { "建议用时 \($0) 分钟。" } ?? ""))
            }
            var printedMaterials = Set<String>()
            for section in paper.sections where part.sectionIDs.contains(section.id) {
                blocks.append(.init(heading: section.title, markdown: section.instructions ?? ""))
                if let id = section.materialID, printedMaterials.insert(id).inserted, let material = paper.material(for: section) {
                    if let (illustration, alt) = paper.illustration(for: section) {
                        let url = "data:" + illustration.mimeType + ";base64," + illustration.data.base64EncodedString()
                        blocks.append(.init(markdown: material, imageURL: url, imageAlt: alt))
                    } else {
                        blocks.append(.init(markdown: material))
                    }
                }
                if let choices = section.choices {
                    blocks.append(.init(markdown: choices.map { [$0.label, $0.text].compactMap { $0 }.joined(separator: ". ") }.joined(separator: " · ")))
                }
                for question in paper.questions where question.section.id == section.id {
                    var lines = [question.item.prompt]
                    if question.item.kind == .singleChoice {
                        lines += question.choices.map { "**" + $0.label + ".** " + ($0.text ?? "") }
                    }
                    if let min = question.item.minWords, let max = question.item.maxWords { lines.append("Word limit: \(min)-\(max).") }
                    let count = answerSpace ? (question.item.kind.extended ? question.item.printLines ?? 8 : 1) : 0
                    blocks.append(.init(heading: "\(question.number).", markdown: lines.joined(separator: "\n\n"),
                                        lines: count, keepTogether: !question.item.kind.extended, isQuestion: true))
                }
            }
        }
        return blocks
    }

    static func solutions(_ paper: EnglishPaper) -> [PrintBlock] {
        [.init(heading: "答案与解析", markdown: "")] + paper.questions.map { question in
            var lines = [question.reference, question.item.explanation].compactMap { $0 }
            if let rubric = question.item.rubric {
                lines += rubric.map { "- \($0.label)（\($0.points) 分）\($0.criteria)" }
            }
            return .init(heading: "\(question.number).", markdown: lines.joined(separator: "\n\n"), keepTogether: true, isQuestion: true)
        }
    }

    static func file(_ data: Data, title: String, ext: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = String(title.replacingOccurrences(of: "/", with: "-").prefix(80))
        let url = folder.appendingPathComponent(name).appendingPathExtension(ext)
        try data.write(to: url, options: .atomic)
        return url
    }
}
