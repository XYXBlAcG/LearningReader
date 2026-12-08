import Foundation

public struct EnglishPaper: Codable, Equatable, Sendable, Identifiable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        case practice, exam

        public var title: String { self == .practice ? "英语练习" : "英语试卷" }
    }

    public struct Material: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        public var markdown: String?
        public var markdownPath: String?
        public var imagePath: String?
        public var imageAlt: String?
        public var image: Illustration?
    }

    public struct Illustration: Codable, Equatable, Sendable {
        public let data: Data
        public let mimeType: String

        init(data: Data, path: String) throws {
            guard data.count <= 2_000_000 else { throw ReaderError.course("英语试卷配图超过 2 MB：\(path)") }
            if data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { mimeType = "image/png" }
            else if data.starts(with: [0xFF, 0xD8, 0xFF]) { mimeType = "image/jpeg" }
            else { throw ReaderError.course("英语试卷配图必须是 PNG 或 JPEG：\(path)") }
            self.data = data
        }
    }

    public struct Choice: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        public let label: String
        public let text: String?
    }

    public struct Dimension: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        public let label: String
        public let points: Int
        public let criteria: String
    }

    public struct Item: Codable, Equatable, Sendable, Identifiable {
        public enum Kind: String, Codable, CaseIterable, Sendable {
            case singleChoice, bankChoice, textEntry, translation, writing, readingResponse
            public var extended: Bool { self == .writing || self == .translation || self == .readingResponse }
            public var title: String {
                switch self {
                case .singleChoice: "单选"
                case .bankChoice: "匹配与选词"
                case .textEntry: "填空"
                case .translation: "翻译"
                case .writing: "写作"
                case .readingResponse: "阅读开放题"
                }
            }
        }

        public let id: String
        public let kind: Kind
        public let prompt: String
        public let points: Int
        public let skills: [String]
        public let choices: [Choice]?
        public let correctChoiceID: String?
        public let accepted: [String]?
        public let ignoreCase: Bool?
        public let explanation: String?
        public let sample: String?
        public let rubric: [Dimension]?
        public let minWords: Int?
        public let maxWords: Int?
        public let printLines: Int?

        public func normalize(_ response: String) -> String {
            let value = response.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return ignoreCase == true ? value.lowercased(with: Locale(identifier: "en_US_POSIX")) : value
        }
    }

    public struct Section: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        public let title: String
        public let instructions: String?
        public let materialID: String?
        public let reuseChoices: Bool?
        public let choices: [Choice]?
        public let items: [Item]
    }

    public struct Part: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        public let title: String
        public let sectionIDs: [String]
        public let minutes: Int?
        var questionIDs: [String]? = nil
    }

    public struct Question: Identifiable, Sendable {
        public let section: Section
        public let item: Item
        public let number: Int
        public var id: String { item.id }
        public var choices: [Choice] { (item.kind == .bankChoice ? section.choices : item.choices) ?? [] }
        public func choiceTitle(_ id: String) -> String? {
            choices.first(where: { $0.id == id }).map { [$0.label, $0.text].compactMap { $0 }.joined(separator: ". ") }
        }

        public var reference: String? {
            if let id = item.correctChoiceID { return choiceTitle(id) }
            if let accepted = item.accepted { return accepted.joined(separator: " / ") }
            return item.sample
        }
    }

    public let schemaVersion: Int
    public let id: String
    public let revision: Int
    public let title: String
    public var topicID: String?
    public let instructions: String?
    public let source: String?
    public let materials: [Material]?
    public let sections: [Section]
    public let parts: [Part]?
    public let mode: Mode?

    public var contentMode: Mode { mode ?? .exam }

    public var documentParts: [Part] {
        if contentMode == .exam, let parts { return parts }
        return [.init(id: "paper", title: title, sectionIDs: sections.map(\.id), minutes: nil)]
    }

    public var submissionParts: [Part] {
        guard contentMode == .practice else { return documentParts }
        return sections.flatMap { section in
            let bank = section.items.filter { $0.kind == .bankChoice }.map(\.id)
            let individual = section.items.filter { $0.kind != .bankChoice }.map {
                Part(id: "question:" + $0.id, title: section.title, sectionIDs: [section.id], minutes: nil, questionIDs: [$0.id])
            }
            return bank.isEmpty ? individual : [.init(id: "bank:" + section.id, title: section.title,
                sectionIDs: [section.id], minutes: nil, questionIDs: bank)] + individual
        }
    }

    public var questions: [Question] {
        sections.flatMap { section in section.items.map { (section, $0) } }.enumerated().map {
            .init(section: $0.element.0, item: $0.element.1, number: $0.offset + 1)
        }
    }

    public func part(for question: Question) -> Part? {
        if contentMode == .practice {
            return submissionParts.first { $0.questionIDs?.contains(question.id) == true }
        }
        return documentParts.first { $0.sectionIDs.contains(question.section.id) }
    }

    public func material(for section: Section, blanks: [String: String] = [:]) -> String? {
        guard let id = section.materialID, let material = materials?.first(where: { $0.id == id }) else { return nil }
        let aliases = blanks.merging(Dictionary(uniqueKeysWithValues: questions.map { ($0.id, "(\($0.number)) ____") })) { first, _ in first }
        let text = [material.markdown, material.imageAlt].compactMap { $0 }.joined(separator: "\n\n")
        return aliases.reduce(text) { $0.replacingOccurrences(of: "{{" + $1.key + "}}", with: $1.value) }
    }

    public func illustration(for section: Section) -> (image: Illustration, alt: String)? {
        guard let material = materials?.first(where: { $0.id == section.materialID }),
              let image = material.image, let alt = material.imageAlt else { return nil }
        return (image, alt)
    }

    public func balancingChoiceOrder(seed: String) -> EnglishPaper {
        var random = ChoiceOrderGenerator(seed: seed + "\n" + id)
        let sections = sections.map { section in
            Section(id: section.id, title: section.title, instructions: section.instructions,
                    materialID: section.materialID, reuseChoices: section.reuseChoices,
                    choices: section.choices.map { random.reletter($0) },
                    items: section.items.map { item in
                        guard let choices = item.choices, choices.count > 1 else { return item }
                        return Item(id: item.id, kind: item.kind, prompt: item.prompt, points: item.points,
                                    skills: item.skills, choices: random.reletter(choices),
                                    correctChoiceID: item.correctChoiceID, accepted: item.accepted,
                                    ignoreCase: item.ignoreCase, explanation: item.explanation, sample: item.sample,
                                    rubric: item.rubric, minWords: item.minWords, maxWords: item.maxWords,
                                    printLines: item.printLines)
                    })
        }
        return EnglishPaper(schemaVersion: schemaVersion, id: id, revision: revision, title: title, topicID: topicID,
                            instructions: instructions, source: source, materials: materials, sections: sections,
                            parts: parts, mode: mode)
    }

    public static func read(markdown: String,
                            loadMaterial: (String) throws -> String = { throw ReaderError.course("找不到阅读材料：\($0)") },
                            loadImage: (String) throws -> Data = { throw ReaderError.course("找不到配图：\($0)") }) throws -> EnglishPaper? {
        guard let payload = try MarkdownDataBlock.read("paper", in: markdown) else { return nil }
        let paper: EnglishPaper
        do { paper = try JSONDecoder().decode(Self.self, from: payload) }
        catch { throw ReaderError.course("英语试卷 JSON 无效：\(error)") }
        try paper.validate()
        let resolved = try paper.materials?.map { source in
            var material = source
            if let path = source.markdownPath {
                let content = try loadMaterial(path)
                guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw ReaderError.course("阅读材料为空：\(path)")
                }
                material.markdown = content
                material.markdownPath = nil
            }
            if let path = source.imagePath {
                guard CoursePath.valid(path) else { throw ReaderError.invalidPath }
                material.image = try Illustration(data: loadImage(path), path: path)
                material.imagePath = nil
            }
            return material
        }
        let result = EnglishPaper(schemaVersion: paper.schemaVersion, id: paper.id, revision: paper.revision, title: paper.title,
                                  topicID: paper.topicID, instructions: paper.instructions, source: paper.source, materials: resolved, sections: paper.sections, parts: paper.parts, mode: paper.mode)
        try result.validate()
        return result
    }

    public static func catalog(_ documents: [CourseDocument], root: URL? = nil) throws -> [String: EnglishPaper] {
        let sources = Dictionary(uniqueKeysWithValues: documents.map { ($0.path, $0.source) })
        var result: [String: EnglishPaper] = [:]
        var ids = Set<String>()
        for document in documents {
            do {
                let folder = (document.path as NSString).deletingLastPathComponent
                let candidate = try read(markdown: document.source, loadMaterial: { path in
                    guard CoursePath.valid(path), path.lowercased().hasSuffix(".md"),
                          let value = sources[folder.isEmpty ? path : folder + "/" + path] else {
                        throw ReaderError.course("找不到阅读材料：\(path)")
                    }
                    return value
                }, loadImage: { path in
                    guard let root else { throw ReaderError.course("找不到配图：\(path)") }
                    let url = try CoursePath.file(folder.isEmpty ? path : folder + "/" + path, in: root)
                    let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard attributes.isRegularFile == true, (attributes.fileSize ?? .max) <= 2_000_000 else {
                        throw ReaderError.course("试卷配图不可读取或超过 2 MB：\(path)")
                    }
                    return try Data(contentsOf: url)
                })
                if let candidate {
                    guard ids.insert(candidate.id).inserted else { throw ReaderError.course("试卷 ID 重复：\(candidate.id)") }
                    result[document.path] = candidate
                }
            } catch { throw ReaderError.course(document.path + " · " + error.localizedDescription) }
        }
        return result
    }

    public static func catalog(in course: IndexedCourse) throws -> [String: EnglishPaper] {
        if let data = course.indices["english-papers.json"] {
            return try JSONDecoder().decode([String: EnglishPaper].self, from: data)
        }
        return try catalog(course.documents, root: course.root)
    }

    public var searchMarkdown: String {
        let header = ["# " + title, instructions ?? ""]
        let body = sections.flatMap { section -> [String] in
            let sectionHeader = ["## " + section.title, section.instructions ?? "", material(for: section) ?? ""]
            return sectionHeader + section.items.map(\.prompt)
        }
        return (header + body).joined(separator: "\n\n")
    }

    func validate() throws {
        func require(_ ok: Bool, _ message: String) throws {
            guard ok else { throw ReaderError.course(message) }
        }
        func populated(_ value: String?) -> Bool { value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }
        func identifiers(_ values: [String]) -> Bool {
            Set(values).count == values.count && values.allSatisfy { $0.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$"#, options: .regularExpression) != nil }
        }
        func validateChoices(_ choices: [Choice], _ owner: String) throws {
            try require(choices.count >= 2, "选项无效：\(owner)，需提供至少两个选项")
            try require(identifiers(choices.map(\.id)), "选项无效：\(owner)，选项 id 格式错误或重复")
            try require(choices.allSatisfy { populated($0.label) }, "选项无效：\(owner)，每个选项需要有 label")
        }
        let materials = materials ?? []
        let questions = questions
        try require(schemaVersion == 1 && revision > 0 && identifiers([id]) && populated(title), "试卷版本、ID 或标题无效。")
        try require(topicID.map { identifiers([$0]) } ?? true, "试卷主题 ID 无效。")
        try require(!sections.isEmpty && identifiers(sections.map(\.id)) && identifiers(questions.map(\.id)), "题组或题目 ID 无效或重复。")
        try require(identifiers(materials.map(\.id)) && materials.allSatisfy { material in
            let hasImage = populated(material.imagePath) || material.image != nil
            let hasText = populated(material.markdown) || populated(material.markdownPath)
            return !(populated(material.markdown) && populated(material.markdownPath)) &&
                (hasText || hasImage) && (!hasImage || populated(material.imageAlt))
        }, "材料 ID 必须唯一；正文和路径不能同时填写；配图应附图像描述。")
        let parts = documentParts
        let covered = parts.flatMap(\.sectionIDs)
        try require(identifiers(parts.map(\.id)) && covered.sorted() == sections.map(\.id).sorted()
                    && parts.allSatisfy { !$0.sectionIDs.isEmpty && populated($0.title) && ($0.minutes ?? 1) > 0 }, "每个题组必须归入一个交卷部分。")
        for section in sections {
            try require(populated(section.title) && !section.items.isEmpty, "题组没有标题或题目：\(section.id)")
            if let materialID = section.materialID {
                guard let material = materials.first(where: { $0.id == materialID }) else { throw ReaderError.course("材料引用不存在：\(materialID)") }
                if let markdown = material.markdown {
                    let expression = try NSRegularExpression(pattern: #"\{\{([A-Za-z0-9._-]+)\}\}"#)
                    let matches = expression.matches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown)).compactMap {
                        Range($0.range(at: 1), in: markdown).map { String(markdown[$0]) }
                    }
                    try require(identifiers(matches) && Set(matches).isSubset(of: Set(section.items.map(\.id))), "材料中的空位无效：\(materialID)")
                }
            }
            if let choices = section.choices { try validateChoices(choices, section.id) }
            let bankKeys = section.items.filter { $0.kind == .bankChoice }.compactMap(\.correctChoiceID)
            if section.reuseChoices == false {
                try require(Set(bankKeys).count == bankKeys.count, "此词库限制复用，但答案重复：\(section.id)")
            }
        }
        for question in questions {
            let item = question.item
            try require(populated(item.prompt) && (1...100).contains(item.points) && !item.skills.isEmpty && identifiers(item.skills), "题干、分值或能力标签无效：\(item.id)")
            if item.kind.extended {
                if item.kind == .readingResponse {
                    let passage = materials.first { $0.id == question.section.materialID }
                    try require(populated(passage?.markdown) || populated(passage?.markdownPath), "阅读开放题需要文章正文：\(item.id)")
                    try require(item.choices == nil && item.correctChoiceID == nil && item.accepted == nil,
                                "阅读开放题使用评分量表：\(item.id)")
                }
                let rubric = item.rubric ?? []
                try require(!rubric.isEmpty && identifiers(rubric.map(\.id)) &&
                            rubric.allSatisfy { (1...100).contains($0.points) && populated($0.label) && populated($0.criteria) } &&
                            rubric.reduce(0, { $0 + $1.points }) == item.points, "评分量表无效：\(item.id)")
                try require((item.minWords ?? 1) > 0 && (item.maxWords ?? Int.max) >= (item.minWords ?? 1)
                            && (1...30).contains(item.printLines ?? 8), "字数或答题行数无效：\(item.id)")
            } else {
                try require(populated(item.explanation), "请为客观题填写解析：\(item.id)")
                if item.kind == .textEntry {
                    let keys = (item.accepted ?? []).map(item.normalize)
                    try require(!keys.isEmpty && keys.allSatisfy { !$0.isEmpty } && Set(keys).count == keys.count, "填空题答案无效：\(item.id)")
                } else {
                    try validateChoices(question.choices, item.id)
                    try require(question.choices.contains { $0.id == item.correctChoiceID }, "正确选项不存在：\(item.id)")
                }
            }
        }
    }
}

private struct ChoiceOrderGenerator {
    private var state: UInt64

    init(seed: String) {
        state = UInt64(truncatingIfNeeded: seed.utf8.reduce(1469598103934665603) { ($0 ^ UInt64($1)) &* 1099511628211 })
    }

    mutating func next(_ bound: Int) -> Int {
        state &+= 0x9E3779B97F4A7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        value ^= value >> 31
        return Int(value % UInt64(max(1, bound)))
    }

    mutating func reletter(_ choices: [EnglishPaper.Choice]) -> [EnglishPaper.Choice] {
        guard choices.count > 1 else { return choices }
        var order = Array(choices.indices)
        for index in stride(from: order.count - 1, through: 1, by: -1) {
            order.swapAt(index, next(index + 1))
        }
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        return order.enumerated().map { position, source in
            let choice = choices[source]
            let label = position < letters.count ? String(letters[position]) : String(position + 1)
            return EnglishPaper.Choice(id: choice.id, label: label, text: choice.text)
        }
    }
}
