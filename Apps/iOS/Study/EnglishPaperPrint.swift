import Foundation
import LearningCore

struct PrintBlock: Encodable {
    var heading = ""
    let markdown: String
    var lines = 0
    var keepTogether = false
    var isQuestion = false
    var isMaterial = false
    var imageURL: String?
    var imageAlt: String?
    var note: String?
}

enum EnglishPaperPrint {
    static func displayPrompt(_ question: EnglishPaper.Question) -> String {
        let prompt = question.item.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard question.item.kind == .singleChoice, !question.choices.isEmpty,
              prompt.range(of: #"^\s*(?:\d{1,3}\s*[.．、]\s*)?[A-D]\s*[)）.．、]"#, options: .regularExpression) != nil
        else { return prompt }
        if question.section.isListening { return "听录音，选择正确答案。" }
        return question.section.materialID == nil ? "选择正确答案。" : "根据材料选择正确答案。"
    }

    static func blocks(_ paper: EnglishPaper, answerSpace: Bool, selected: Set<String>? = nil,
                       includeMaterials: Bool = true, showMeta: Bool = false) -> [PrintBlock] {
        let all = paper.questions
        let included = selected.map { ids in all.filter { ids.contains($0.id) } } ?? all
        guard !included.isEmpty else { return [] }
        var blocks: [PrintBlock] = []
        if included.count == all.count, let instructions = paper.instructions,
           !instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            blocks.append(.init(markdown: instructions))
        }
        let parts = paper.documentParts
        for part in parts {
            let partQuestions = included.filter { part.sectionIDs.contains($0.section.id) }
            guard !partQuestions.isEmpty else { continue }
            if parts.count > 1 {
                let complete = partQuestions.count == all.filter { part.sectionIDs.contains($0.section.id) }.count
                let minutes = complete ? part.minutes : nil
                blocks.append(.init(heading: part.title, markdown: minutes.map { "建议用时 \($0) 分钟。" } ?? ""))
            }
            var printedMaterials = Set<String>()
            for section in paper.sections where part.sectionIDs.contains(section.id) {
                let sectionQuestions = partQuestions.filter { $0.section.id == section.id }
                guard !sectionQuestions.isEmpty else { continue }
                blocks.append(.init(heading: section.title, markdown: section.instructions ?? ""))
                if includeMaterials, let id = section.materialID, printedMaterials.insert(id).inserted,
                   let material = paper.material(for: section) {
                    if let (illustration, alt) = paper.illustration(for: section) {
                        let url = "data:" + illustration.mimeType + ";base64," + illustration.data.base64EncodedString()
                        blocks.append(.init(markdown: material, isMaterial: true, imageURL: url, imageAlt: alt))
                    } else {
                        blocks.append(.init(markdown: material, isMaterial: true))
                    }
                }
                if let choices = section.choices, sectionQuestions.contains(where: { $0.item.kind == .bankChoice }) {
                    blocks.append(.init(markdown: choices.map { [$0.label, $0.text].compactMap { $0 }.joined(separator: ". ") }.joined(separator: "；")))
                }
                for question in sectionQuestions {
                    var lines = [displayPrompt(question)]
                    if question.item.kind == .singleChoice {
                        lines += question.choices.map { "**" + $0.label + ".** " + ($0.text ?? "") }
                    }
                    if let min = question.item.minWords, let max = question.item.maxWords {
                        lines.append("Word limit: \(min)-\(max).")
                    }
                    let count = answerSpace ? (question.item.kind.extended ? question.item.printLines ?? 8 : 1) : 0
                    blocks.append(.init(heading: "\(question.number).", markdown: lines.joined(separator: "\n\n"),
                                        lines: count, keepTogether: !question.item.kind.extended, isQuestion: true,
                                        note: showMeta ? "\(question.item.kind.title)（\(question.item.points) 分）" : nil))
                }
            }
        }
        return blocks
    }

    static func solutions(_ paper: EnglishPaper, selected: Set<String>? = nil) -> [PrintBlock] {
        let questions = selected.map { ids in paper.questions.filter { ids.contains($0.id) } } ?? paper.questions
        guard !questions.isEmpty else { return [] }
        return [.init(heading: "答案与解析", markdown: "")] + questions.map { question in
            var lines = [question.reference, question.item.explanation].compactMap { $0 }
            if let rubric = question.item.rubric {
                lines += rubric.map { "- \($0.label)（\($0.points) 分）\($0.criteria)" }
            }
            return .init(heading: "\(question.number).", markdown: lines.joined(separator: "\n\n"), keepTogether: true, isQuestion: true)
        }
    }

    static func answerCard(_ paper: EnglishPaper, selected: Set<String>? = nil) -> [AnswerCardEntry] {
        let questions = selected.map { ids in paper.questions.filter { ids.contains($0.id) } } ?? paper.questions
        return questions.compactMap { question in
            let section = question.section.title
            switch question.item.kind {
            case .singleChoice, .bankChoice:
                let options = question.choices.map(\.label)
                guard !options.isEmpty else { return nil }
                return .init(label: String(question.number), options: options, kind: "choice",
                             points: question.item.points, section: section)
            case .textEntry:
                return .init(label: String(question.number), options: [], kind: "text", lines: 1,
                             points: question.item.points, section: section)
            case .translation, .writing, .readingResponse:
                let lines = max(1, question.item.printLines ?? 8)
                return .init(label: String(question.number), options: [], kind: "written", lines: lines,
                             points: question.item.points, section: section,
                             hint: "\(question.item.kind.title)（\(question.item.points) 分）")
            }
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
