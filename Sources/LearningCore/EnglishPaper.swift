import Foundation

public struct EnglishPaper: Codable, Equatable, Sendable, Identifiable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        case practice, exam

        public var title: String { self == .practice ? "英语练习" : "英语试卷" }
    }

    public struct Exam: Codable, Equatable, Sendable {
        public enum Band: String, Codable, Sendable {
            case cet4, cet6, other
        }

        public let band: Band?
        public let year: Int?
        public let month: Int?
        public let set: String?

        public init(band: Band? = nil, year: Int? = nil, month: Int? = nil, set: String? = nil) {
            self.band = band
            self.year = year
            self.month = month
            self.set = set
        }
    }

    public struct AudioClip: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        public let title: String
        public let path: String?
        public let sha256: String?
        public let duration: Double?
        public let start: Double?
        public let end: Double?
        public let pauseAfter: Double?
        public let questionIDs: [String]?

        public init(id: String, title: String, path: String? = nil, sha256: String? = nil,
                    duration: Double? = nil, start: Double? = nil, end: Double? = nil,
                    pauseAfter: Double? = nil, questionIDs: [String]? = nil) {
            self.id = id
            self.title = title
            self.path = path
            self.sha256 = sha256
            self.duration = duration
            self.start = start
            self.end = end
            self.pauseAfter = pauseAfter
            self.questionIDs = questionIDs
        }

        public var begin: Double { max(0, start ?? 0) }
    }

    public struct Playback: Codable, Equatable, Sendable {
        public enum Limit: String, Codable, Sendable {
            case once, practice
        }

        public enum Transcript: String, Codable, Sendable {
            case afterSubmit, afterAudio, always, never
        }

        public let limit: Limit?
        public let allowPause: Bool?
        public let allowSeek: Bool?
        public let transcript: Transcript?
        public let graceSeconds: Double?

        public init(limit: Limit? = .once, allowPause: Bool? = nil, allowSeek: Bool? = nil,
                    transcript: Transcript? = .afterSubmit, graceSeconds: Double? = nil) {
            self.limit = limit
            self.allowPause = allowPause
            self.allowSeek = allowSeek
            self.transcript = transcript
            self.graceSeconds = graceSeconds
        }

        public var playLimit: Limit { limit ?? .once }
        public var allowsPause: Bool { allowPause ?? true }
        public var allowsSeek: Bool { allowSeek ?? false }
        public var transcriptPolicy: Transcript { transcript ?? .afterSubmit }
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
        public enum Kind: String, Codable, Sendable {
            case reading, listening
        }

        public let id: String
        public let title: String
        public let instructions: String?
        public let materialID: String?
        public let reuseChoices: Bool?
        public let choices: [Choice]?
        public let items: [Item]
        public let kind: Kind?
        public let audio: [AudioClip]?
        public let playback: Playback?
        public let transcript: String?

        public var isListening: Bool { kind == .listening || !(audio ?? []).isEmpty }
        public var audioClips: [AudioClip] { audio ?? [] }
        public var playbackPolicy: Playback { playback ?? Playback() }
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
    public let exam: Exam?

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

    public func part(containingSection sectionID: String) -> Part? {
        documentParts.first { $0.sectionIDs.contains(sectionID) }
    }

    public var audioClips: [(section: Section, clip: AudioClip)] {
        sections.flatMap { section in section.audioClips.map { (section, $0) } }
    }

    public func audioClips(for part: Part) -> [(section: Section, clip: AudioClip)] {
        sections.filter { part.sectionIDs.contains($0.id) }.flatMap { section in
            section.audioClips.map { (section, $0) }
        }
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
                    },
                    kind: section.kind, audio: section.audio, playback: section.playback, transcript: section.transcript)
        }
        return EnglishPaper(schemaVersion: schemaVersion, id: id, revision: revision, title: title, topicID: topicID,
                            instructions: instructions, source: source, materials: materials, sections: sections,
                            parts: parts, mode: mode, exam: exam)
    }

    public static func read(markdown: String,
                            loadMaterial: (String) throws -> String = { throw ReaderError.course("找不到阅读材料：\($0)") },
                            loadImage: (String) throws -> Data = { throw ReaderError.course("找不到配图：\($0)") }) throws -> EnglishPaper? {
        guard let payload = try MarkdownDataBlock.read("paper", in: markdown) else { return nil }
        let paper: EnglishPaper
        do { paper = try JSONDecoder().decode(Self.self, from: payload) }
        catch { throw ReaderError.course("英语试卷 JSON 无效：\(error)") }
        try paper.validate()
        let result = try paper.resolvedMaterials(loadMaterial: loadMaterial, loadImage: loadImage)
        try result.validate()
        return result
    }

    /// Imports a paper that may omit explanations, skill tags, rubrics, or revision metadata.
    /// Correct answers and materials are never invented; missing answers still fail validation.
    public static func readForImport(markdown: String,
                                     loadMaterial: (String) throws -> String = { throw ReaderError.course("找不到阅读材料：\($0)") },
                                     loadImage: (String) throws -> Data = { throw ReaderError.course("找不到配图：\($0)") }) throws -> EnglishPaper? {
        let payload: Data
        if let block = try MarkdownDataBlock.read("paper", in: markdown) {
            payload = block
        } else {
            let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{") else { return nil }
            payload = Data(trimmed.utf8)
        }
        guard var object = try JSONSerialization.jsonObject(with: payload) as? [String: Any] else {
            throw ReaderError.course("英语试卷 JSON 顶层必须是对象。")
        }
        if object["schemaVersion"] == nil { object["schemaVersion"] = 1 }
        if object["revision"] == nil { object["revision"] = 1 }
        if object["id"] == nil { object["id"] = "import-" + UUID().uuidString.lowercased() }
        if let sections = object["sections"] as? [[String: Any]] {
            object["sections"] = sections.map { section in
                var section = section
                if let items = section["items"] as? [[String: Any]] {
                    section["items"] = items.map { item in
                        var item = item
                        if item["skills"] == nil { item["skills"] = [] }
                        if item["points"] == nil { item["points"] = 1 }
                        return item
                    }
                }
                return section
            }
        }
        let data = try JSONSerialization.data(withJSONObject: object)
        let decoded: EnglishPaper
        do { decoded = try JSONDecoder().decode(Self.self, from: data) }
        catch { throw ReaderError.course("英语试卷 JSON 无效：\(error)") }
        let prepared = decoded.preparedForImport()
        try prepared.validate()
        let result = try prepared.resolvedMaterials(loadMaterial: loadMaterial, loadImage: loadImage)
        try result.validate()
        return result
    }

    public func preparedForImport() -> EnglishPaper {
        let preparedSections = sections.map { section -> Section in
            let looksLikeListening = section.kind == .listening || !(section.audio ?? []).isEmpty
                || section.title.localizedCaseInsensitiveContains("listening") || section.title.contains("听力")
            let kind = section.kind ?? (looksLikeListening ? .listening : nil)
            let choices = section.choices ?? section.items.first(where: {
                $0.kind == .bankChoice && ($0.choices?.isEmpty == false)
            })?.choices
            let items = section.items.map { item -> Item in
                let points = (1...100).contains(item.points) ? item.points : 1
                var skills = item.skills
                if skills.isEmpty { skills = [Self.importSkill(for: item.kind, listening: looksLikeListening)] }
                var explanation = item.explanation
                if !item.kind.extended, explanation?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                    explanation = "导入题目，解析待补充。"
                }
                var rubric = item.rubric
                if item.kind.extended, rubric?.isEmpty != false {
                    rubric = [Dimension(id: "overall", label: "整体", points: points, criteria: "按题目要求评分。")]
                }
                var minWords = item.minWords
                var maxWords = item.maxWords
                if item.kind.extended {
                    let minimum = max(1, minWords ?? 1)
                    minWords = minimum
                    maxWords = max(minimum, maxWords ?? (item.kind == .writing ? 300 : 200))
                } else {
                    minWords = nil
                    maxWords = nil
                }
                let printLines = item.printLines.map { (1...30).contains($0) ? $0 : 8 } ?? 8
                return Item(id: item.id, kind: item.kind, prompt: item.prompt, points: points, skills: skills,
                            choices: item.choices, correctChoiceID: item.correctChoiceID, accepted: item.accepted,
                            ignoreCase: item.ignoreCase, explanation: explanation, sample: item.sample,
                            rubric: rubric, minWords: minWords, maxWords: maxWords, printLines: printLines)
            }
            return Section(id: section.id, title: section.title, instructions: section.instructions,
                           materialID: section.materialID, reuseChoices: section.reuseChoices, choices: choices,
                           items: items, kind: kind, audio: section.audio, playback: section.playback,
                           transcript: section.transcript)
        }
        return EnglishPaper(schemaVersion: schemaVersion, id: id, revision: revision, title: title, topicID: topicID,
                            instructions: instructions, source: source, materials: materials, sections: preparedSections,
                            parts: parts, mode: mode, exam: exam)
    }

    private static func importSkill(for kind: Item.Kind, listening: Bool) -> String {
        switch kind {
        case .singleChoice, .bankChoice: return listening ? "listening" : "reading.detail"
        case .textEntry: return "language.vocabulary"
        case .translation: return "translation.meaning"
        case .writing: return "writing.task"
        case .readingResponse: return "reading.inference"
        }
    }

    private func resolvedMaterials(loadMaterial: (String) throws -> String,
                                   loadImage: (String) throws -> Data) throws -> EnglishPaper {
        let resolved = try materials?.map { source in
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
        return EnglishPaper(schemaVersion: schemaVersion, id: id, revision: revision, title: title,
                            topicID: topicID, instructions: instructions, source: source, materials: resolved,
                            sections: sections, parts: parts, mode: mode, exam: exam)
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
        let clips = sections.flatMap { $0.audio ?? [] }
        try require(identifiers(clips.map(\.id)), "听力片段 ID 格式错误或重复。")
        if let exam {
            if let year = exam.year { try require((2000...2100).contains(year), "试卷年份无效。") }
            if let month = exam.month { try require((1...12).contains(month), "试卷月份无效。") }
            if let set = exam.set { try require(populated(set), "试卷套数不能为空。") }
        }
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
            for clip in section.audio ?? [] {
                try require(populated(clip.title), "听力片段没有标题：\(clip.id)")
                if let path = clip.path {
                    let ext = (path as NSString).pathExtension.lowercased()
                    try require(CoursePath.valid(path) && ["mp3", "m4a", "aac", "wav", "caf", "aiff", "aif"].contains(ext),
                                "听力文件路径无效：\(clip.id)")
                }
                if let sha = clip.sha256 {
                    try require(sha.range(of: #"^[0-9a-fA-F]{64}$"#, options: .regularExpression) != nil,
                                "听力文件校验值无效：\(clip.id)")
                }
                if let duration = clip.duration { try require(duration > 0, "听力时长无效：\(clip.id)") }
                if let start = clip.start { try require(start >= 0, "听力起点无效：\(clip.id)") }
                if let end = clip.end { try require(end > (clip.start ?? 0), "听力终点无效：\(clip.id)") }
                if let pause = clip.pauseAfter { try require((0...120).contains(pause), "听力停顿时间无效：\(clip.id)") }
                if let ids = clip.questionIDs {
                    try require(identifiers(ids) && Set(ids).isSubset(of: Set(questions.map(\.id))),
                                "听力片段题目引用无效：\(clip.id)")
                }
            }
            if let grace = section.playback?.graceSeconds {
                try require((0...600).contains(grace), "听力暂停宽限时间无效：\(section.id)")
            }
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
