import Foundation

public enum CETPaperParserError: LocalizedError, Sendable {
    case emptyPaper
    case missingAnswers([Int])
    case invalidPaper(String)

    public var errorDescription: String? {
        switch self {
        case .emptyPaper:
            return "没有从 PDF 中识别出试卷结构。"
        case .missingAnswers(let numbers):
            return "答案页缺少第 \(numbers.map(String.init).joined(separator: "、")) 题，暂时无法生成完整试卷。"
        case .invalidPaper(let message):
            return "试卷结构校验失败：\(message)"
        }
    }
}

/// Converts a CET paper PDF plus its answer PDF into the app's `EnglishPaper`
/// schema. The parser is deterministic: it never invents questions, options or
/// answers. If the answer book cannot be read, it reports the missing numbers.
public struct CETPaperParser {
    public struct Input: Sendable {
        public let paperPDF: URL
        public let answerPDF: URL?
        public let audioURL: URL?
        public let band: EnglishPaper.Exam.Band
        public let year: Int
        public let month: Int
        public let set: String
        public let id: String

        public init(paperPDF: URL, answerPDF: URL? = nil, audioURL: URL? = nil,
                    band: EnglishPaper.Exam.Band, year: Int, month: Int,
                    set: String, id: String) {
            self.paperPDF = paperPDF
            self.answerPDF = answerPDF
            self.audioURL = audioURL
            self.band = band
            self.year = year
            self.month = month
            self.set = set
            self.id = id
        }
    }

    public struct Output: Sendable {
        public let paper: EnglishPaper
        public let audioURL: URL?
        public let warnings: [String]
        public let answerCount: Int

        public init(paper: EnglishPaper, audioURL: URL?, warnings: [String], answerCount: Int) {
            self.paper = paper
            self.audioURL = audioURL
            self.warnings = warnings
            self.answerCount = answerCount
        }
    }

    public static func parse(_ input: Input,
                             progress: ((Double, String) -> Void)? = nil) throws -> Output {
        progress?(0.02, "读取试卷 PDF")
        let paperText = normalize(try CETTextExtractor.text(from: input.paperPDF, progress: progress, layout: .rows))

        var answerKey: CETAnswerKey?
        if let answerPDF = input.answerPDF {
            progress?(0.55, "读取答案 PDF")
            let legacy = isLegacyFormat(paperText)
            let expected = legacy ? Set(1...25).union(36...65) : Set(1...55)
            var key = CETAnswerKey.parse(try CETTextExtractor.text(from: answerPDF, progress: { value, message in
                progress?(0.55 + value * 0.35, message)
            }, layout: .rows), expected: expected, legacy: legacy)
            if key.answers.count < expected.count / 2 {
                progress?(0.75, "答案 PDF 是扫描件，正在 OCR")
                let ocr = try CETTextExtractor.text(from: answerPDF, layout: .rows, forceOCR: true)
                let ocrKey = CETAnswerKey.parse(ocr, expected: expected, legacy: legacy)
                if ocrKey.answers.count > key.answers.count { key = ocrKey }
            }
            if duplicateReadingA(key.answers, legacy: legacy) {
                progress?(0.8, "答案为双栏排版，重新读取")
                let columns = try CETTextExtractor.text(from: answerPDF, layout: .columns)
                let alternate = CETAnswerKey.parse(columns, expected: expected, legacy: legacy)
                if !duplicateReadingA(alternate.answers, legacy: legacy) {
                    // The column layout usually fixes the word bank but can
                    // lose a few listening answers; keep those from the row pass.
                    var merged = alternate.answers
                    for (number, letter) in key.answers where merged[number] == nil {
                        merged[number] = letter
                    }
                    let mergedMissing = expected.sorted().filter { merged[$0] == nil }
                    key = CETAnswerKey(
                        answers: merged,
                        missing: mergedMissing,
                        warnings: mergedMissing.isEmpty
                            ? alternate.warnings.filter {
                                !$0.contains("缺少第") && !$0.contains("答案顺序识别到")
                            }
                            : alternate.warnings
                    )
                }
            }
            answerKey = key
        }

        var warnings = answerKey?.warnings ?? []
        if input.answerPDF == nil { warnings.append("未提供答案 PDF，无法生成正确答案。") }
        if input.audioURL == nil { warnings.append("这个考次没有公开听力音频，导入后可手动绑定。") }
        let answers = answerKey?.answers ?? [:]

        let legacy = isLegacyFormat(paperText)
        let writing = parseWriting(in: paperText, warnings: &warnings)
        let listening = parseListening(in: paperText, input: input, answers: answers, legacy: legacy, warnings: &warnings)
        let reading = parseReading(in: paperText, answers: answers, legacy: legacy, warnings: &warnings)
        let translation = parseTranslation(in: paperText, warnings: &warnings)

        var sections: [[String: Any]] = []
        var materials: [[String: Any]] = []

        if let writing {
            sections.append(writing)
        }
        if !listening.sections.isEmpty {
            sections.append(contentsOf: listening.sections)
            materials.append(contentsOf: listening.materials)
        }
        if !reading.sections.isEmpty {
            sections.append(contentsOf: reading.sections)
            materials.append(contentsOf: reading.materials)
        }
        if let translation {
            sections.append(translation)
        }

        // Old text layers sometimes drop options that are visible on the scan
        // (for example 2021 Q25 C/D). OCR the paper and fill only what is
        // missing, keeping the cleaner text-layer prompts and choices.
        let objectiveNumbers = legacy ? Array(1...25) + Array(36...65) : Array(1...55)
        let present = Set(sections.flatMap { section -> [Int] in
            let items = section["items"] as? [[String: Any]] ?? []
            return items.compactMap { item -> Int? in
                guard let id = item["id"] as? String, id.hasPrefix("q") else { return nil }
                return Int(id.dropFirst())
            }
        })
        if objectiveNumbers.contains(where: { !present.contains($0) }) {
            progress?(0.45, "文本层缺少部分选项，正在 OCR 补充")
            var supplementWarnings: [String] = []
            let ocrText = normalize(try CETTextExtractor.text(from: input.paperPDF,
                                                              layout: .rows, forceOCR: true))
            let ocrListening = parseListening(in: ocrText, input: input, answers: answers,
                                              legacy: legacy, warnings: &supplementWarnings)
            let ocrReading = parseReading(in: ocrText, answers: answers, legacy: legacy,
                                          warnings: &supplementWarnings)
            mergeSections(ocrListening.sections + ocrReading.sections, into: &sections)
            mergeMaterials(ocrListening.materials + ocrReading.materials, into: &materials)
            let merged = Set(sections.flatMap { section -> [Int] in
                let items = section["items"] as? [[String: Any]] ?? []
                return items.compactMap { item -> Int? in
                    guard let id = item["id"] as? String, id.hasPrefix("q") else { return nil }
                    return Int(id.dropFirst())
                }
            })
            warnings.removeAll { warning in
                guard let match = warning.firstMatch(#"第\s*(\d+)\s*题"#),
                      let number = match.integer(1) else { return false }
                return merged.contains(number)
            }
            let hasCompleteBank = sections.contains { section in
                guard section["id"] as? String == "reading-a",
                      let choices = section["choices"] as? [[String: Any]] else { return false }
                return choices.count >= 10
            }
            if hasCompleteBank {
                warnings.removeAll { $0.contains("选词填空词库") }
            }
        }

        var parts: [[String: Any]] = []
        let sectionIDs = sections.compactMap { $0["id"] as? String }
        let writingIDs = sectionIDs.filter { $0 == "writing" }
        if !writingIDs.isEmpty {
            parts.append(["id": "writing", "title": "写作", "sectionIDs": writingIDs, "minutes": 30])
        }
        let listeningIDs = sectionIDs.filter { $0.hasPrefix("listening") }
        if !listeningIDs.isEmpty {
            parts.append(["id": "listening", "title": "听力", "sectionIDs": listeningIDs,
                          "minutes": input.band == .cet6 ? 30 : 25])
        }
        let readingIDs = sectionIDs.filter { $0.hasPrefix("reading") }
        if !readingIDs.isEmpty {
            parts.append(["id": "reading", "title": "阅读", "sectionIDs": readingIDs, "minutes": 40])
        }
        let translationIDs = sectionIDs.filter { $0 == "translation" }
        if !translationIDs.isEmpty {
            parts.append(["id": "translation", "title": "翻译", "sectionIDs": translationIDs, "minutes": 30])
        }

        guard !sections.isEmpty else { throw CETPaperParserError.emptyPaper }
        if let missing = answerKey?.missing, !missing.isEmpty {
            throw CETPaperParserError.missingAnswers(missing)
        }
        let expectedAnswers = sections.flatMap { section -> [Int] in
            guard let items = section["items"] as? [[String: Any]] else { return [] }
            return items.compactMap { item in
                guard let id = item["id"] as? String, id.hasPrefix("q") else { return nil }
                return Int(id.dropFirst())
            }
        }
        let missing = expectedAnswers.filter { answers[$0] == nil }.sorted()
        if !missing.isEmpty { throw CETPaperParserError.missingAnswers(missing) }

        let title = paperTitle(input)
        let object: [String: Any] = [
            "schemaVersion": 1,
            "id": input.id,
            "revision": 1,
            "title": title,
            "mode": "exam",
            "instructions": "\(title)。听力音频只播放一次；请按考试流程作答。",
            "exam": [
                "band": input.band.rawValue,
                "year": input.year,
                "month": input.month,
                "set": input.set
            ],
            "materials": materials,
            "sections": sections,
            "parts": parts
        ]
        let data = try JSONSerialization.data(withJSONObject: object,
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        let json = String(decoding: data, as: UTF8.self)
        let paper: EnglishPaper
        do {
            guard let parsed = try EnglishPaper.readForImport(markdown: json) else {
                throw CETPaperParserError.invalidPaper("无法解析生成的 JSON。")
            }
            paper = parsed
        } catch let error as CETPaperParserError {
            throw error
        } catch {
            throw CETPaperParserError.invalidPaper(error.localizedDescription)
        }
        progress?(1, "解析完成")
        return Output(paper: paper, audioURL: input.audioURL, warnings: warnings,
                      answerCount: answers.count)
    }

    static func duplicateReadingA(_ answers: [Int: String], legacy: Bool) -> Bool {
        let numbers = legacy ? 36...45 : 26...35
        let letters = numbers.compactMap { answers[$0] }
        return letters.count >= 8 && Set(letters).count < letters.count
    }

    static func mergeSections(_ supplement: [[String: Any]], into sections: inout [[String: Any]]) {
        for section in supplement {
            guard let id = section["id"] as? String,
                  let items = section["items"] as? [[String: Any]], !items.isEmpty else { continue }
            guard let index = sections.firstIndex(where: { $0["id"] as? String == id }) else {
                sections.append(section)
                continue
            }
            var target = sections[index]
            var targetItems = target["items"] as? [[String: Any]] ?? []
            for item in items {
                guard let itemID = item["id"] as? String else { continue }
                if let itemIndex = targetItems.firstIndex(where: { $0["id"] as? String == itemID }) {
                    let existing = targetItems[itemIndex]["choices"] as? [[String: Any]] ?? []
                    let incoming = item["choices"] as? [[String: Any]] ?? []
                    if incoming.count > existing.count {
                        targetItems[itemIndex]["choices"] = incoming
                    }
                } else if item["kind"] as? String == "singleChoice" {
                    targetItems.append(item)
                }
            }
            targetItems.sort { questionNumber($0) < questionNumber($1) }
            target["items"] = targetItems
            sections[index] = target
        }
    }

    static func mergeMaterials(_ supplement: [[String: Any]], into materials: inout [[String: Any]]) {
        for material in supplement {
            guard let id = material["id"] as? String,
                  !materials.contains(where: { $0["id"] as? String == id }) else { continue }
            materials.append(material)
        }
    }

    static func questionNumber(_ item: [String: Any]) -> Int {
        guard let id = item["id"] as? String, id.hasPrefix("q") else { return .max }
        return Int(id.dropFirst()) ?? .max
    }

    static func paperTitle(_ input: Input) -> String {        let band = input.band == .cet6 ? "大学英语六级考试" : "大学英语四级考试"
        return "\(band) \(input.year) 年 \(input.month) 月真题（\(input.set)）"
    }

    /// Papers from 2013–2015 number reading C as 56–65 and use a 35-question
    /// listening section. Newer papers end the objective questions at 55.
    public static func isLegacyFormat(_ text: String) -> Bool {
        let matches = text.matches(#"(?m)^[\s\-–—]*(\d{2})\s*[.．、]\s*"#)
        let numbers = Set(matches.compactMap { $0.integer(1) })
        return numbers.contains(65) && !numbers.contains(36)
    }

    // MARK: - Normalization

    public static func normalize(_ text: String) -> String {
        var value = text.replacingOccurrences(of: "\r", with: "\n")
        value = value.replacingOccurrences(of: "\u{00A0}", with: " ")
        value = String(value.map { fullWidth[$0] ?? $0 })
        value = value.replacingOccurrences(of: "（", with: "(")
        value = value.replacingOccurrences(of: "）", with: ")")
        value = value.replacingOccurrences(of: "．", with: ".")
        value = value.replacingOccurrences(of: "，", with: ",")
        value = value.replacingOccurrences(of: "：", with: ":")
        value = value.replacingOccurrences(of: "；", with: ";")
        value = value.replacingOccurrences(of: "！", with: "!")
        value = value.replacingOccurrences(of: "？", with: "?")
        value = value.replacingOccurrences(of: #"(?m)^\s*=== PAGE \d+ ===\s*$"#, with: "", options: .regularExpression)
        value = value.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
        value = value.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func cleanup(_ text: String) -> String {
        var value = text
        value = value.replacingOccurrences(of: #"(?m)^\s*=== PAGE \d+ ===\s*$"#, with: "", options: .regularExpression)
        value = value.replacingOccurrences(of: #"(?m)^\s*(?:四级|六级)\s*\d{4}\s*年\s*\d{1,2}\s*月[^\n]{0,30}$"#, with: "", options: .regularExpression)
        value = value.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
        value = value.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func compact(_ text: String) -> String {
        cleanup(text).replacingOccurrences(of: #"\s*\n\s*"#, with: " ", options: .regularExpression)
    }

    // MARK: - Part boundaries

    static func writingRange(in text: String) -> Range<String.Index>? {
        earliest(in: text, patterns: [
            #"(?im)^\s*Part\s*(?:I|1|l|Ⅰ)\s*[·.．•]?\s*Writing\b"#,
            #"(?im)^\s*Writing\s*\(\s*30\s*minutes\s*\)"#
        ])
    }

    static func listeningRange(in text: String) -> Range<String.Index>? {
        earliest(in: text, patterns: [
            #"(?im)^\s*Part\s*(?:II|2|11|ll|Ⅱ)\s*[·.．•]?\s*Listening(?:\s+Comprehension)?"#,
            #"(?im)^\s*Listening\s+Comprehension\b"#
        ])
    }

    static func readingRange(in text: String) -> Range<String.Index>? {
        earliest(in: text, patterns: [
            #"(?im)^\s*Part\s*(?:III|3|111|lll|Ⅲ)\s*[·.．•]?\s*Reading(?:\s+Comprehension)?"#,
            #"(?im)^\s*Reading\s+Comprehension\b"#
        ])
    }

    static func translationRange(in text: String) -> Range<String.Index>? {
        earliest(in: text, patterns: [
            #"(?im)^\s*Part\s*(?:IV|4|1V|Ⅳ)\s*[·.．•]?\s*Translation\b"#,
            #"(?im)^\s*Translation\s*\(\s*30\s*minutes\s*\)"#
        ])
    }

    static func earliest(in text: String, patterns: [String]) -> Range<String.Index>? {
        var best: Range<String.Index>?
        for pattern in patterns {
            guard let expression = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            guard let match = expression.firstMatch(in: text, options: [], range: range),
                  let value = Range(match.range, in: text) else { continue }
            if best == nil || value.lowerBound < best!.lowerBound { best = value }
        }
        return best
    }

    static func slice(_ text: String, from start: String.Index?, to end: String.Index?) -> String {
        let lower = start ?? text.startIndex
        let upper = end ?? text.endIndex
        guard lower < upper else { return "" }
        return String(text[lower..<upper])
    }

    static func sectionRange(_ letter: String, in text: String) -> Range<String.Index>? {
        let matches = text.matches(#"(?im)^\s*Section\s*([ABC])"#)
        for match in matches where match.letter(1) == letter.uppercased() {
            if let range = Range(match.range, in: text) { return range }
        }
        return nil
    }

    // MARK: - Writing and translation

    static func parseWriting(in text: String, warnings: inout [String]) -> [String: Any]? {
        let heading = writingRange(in: text)
        let end = listeningRange(in: text)?.lowerBound
        var body = slice(text, from: heading?.upperBound, to: end)
        guard !body.isEmpty else { return nil }
        if let range = body.range(of: "Directions:", options: .caseInsensitive) {
            body = String(body[range.upperBound...])
        }
        body = compact(body)
        body = body.replacingOccurrences(of: #"(?is)\s*You should write at least.*$"#, with: "", options: .regularExpression)
        body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard body.count > 20 else {
            warnings.append("写作题干没有识别完整。")
            return nil
        }
        let item: [String: Any] = [
            "id": "writing-1",
            "kind": "writing",
            "prompt": body,
            "points": 15,
            "skills": ["writing.task"],
            "rubric": [
                ["id": "content", "label": "内容", "points": 5, "criteria": "切题、完整回应任务。"],
                ["id": "organization", "label": "结构", "points": 5, "criteria": "段落与衔接清晰。"],
                ["id": "language", "label": "语言", "points": 5, "criteria": "语法、词汇与表达准确。"]
            ],
            "minWords": 120,
            "maxWords": 180,
            "printLines": 12
        ]
        return ["id": "writing", "title": "Part I Writing", "instructions": "30 minutes",
                "kind": "reading", "items": [item]]
    }

    static func parseTranslation(in text: String, warnings: inout [String]) -> [String: Any]? {
        let heading = translationRange(in: text)
        var body = slice(text, from: heading?.upperBound, to: text.endIndex)
        guard !body.isEmpty else { return nil }
        if let range = body.range(of: "Answer Sheet 2", options: .caseInsensitive) {
            body = String(body[range.upperBound...])
            if let period = body.firstIndex(where: { $0 == "." || $0 == "。" }) {
                body = String(body[body.index(after: period)...])
            }
        } else if let range = body.range(of: "Directions:", options: .caseInsensitive) {
            body = String(body[range.upperBound...])
        }
        if let cjk = body.firstIndex(where: { $0.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } }) {
            body = String(body[cjk...])
        }
        body = compact(body)
        guard body.count > 10 else {
            warnings.append("翻译题干没有识别完整。")
            return nil
        }
        let item: [String: Any] = [
            "id": "translation-1",
            "kind": "translation",
            "prompt": body,
            "points": 15,
            "skills": ["translation.meaning"],
            "rubric": [
                ["id": "meaning", "label": "语义完整", "points": 5, "criteria": "信息点完整准确。"],
                ["id": "grammar", "label": "语法", "points": 5, "criteria": "句法与搭配正确。"],
                ["id": "expression", "label": "表达", "points": 5, "criteria": "英文自然、连贯。"]
            ],
            "minWords": 1,
            "maxWords": 500,
            "printLines": 10
        ]
        return ["id": "translation", "title": "Part IV Translation", "instructions": "30 minutes",
                "kind": "reading", "items": [item]]
    }

    // MARK: - Listening

    static func parseListening(in text: String, input: Input, answers: [Int: String],
                               legacy: Bool, warnings: inout [String]) -> (sections: [[String: Any]], materials: [[String: Any]]) {
        let heading = listeningRange(in: text)
        let end = readingRange(in: text)?.lowerBound
        let body = slice(text, from: heading?.upperBound, to: end)
        guard !body.isEmpty else { return ([], []) }

        let ranges: [(String, ClosedRange<Int>)] = legacy
            ? [("A", 1...15), ("B", 16...25)]
            : (input.band == .cet6 ? [("A", 1...8), ("B", 9...15), ("C", 16...25)]
                                   : [("A", 1...7), ("B", 8...15), ("C", 16...25)])
        if legacy { warnings.append("旧题型听写（第 26–35 题）暂未导入，其余部分可正常作答。") }
        var sections: [[String: Any]] = []
        var allIDs: [String] = []
        for (letter, numbers) in ranges {
            var items: [[String: Any]] = []
            for block in choiceQuestions(in: body, numbers: numbers) {
                guard block.choices.count >= 2 else { continue }
                let id = String(format: "q%02d", block.number)
                guard let answer = answers[block.number]?.uppercased(),
                      block.choices.contains(where: { $0["id"] as? String == answer.lowercased() }) else {
                    warnings.append("听力第 \(block.number) 题缺少可用的正确答案。")
                    continue
                }
                allIDs.append(id)
                items.append([
                    "id": id,
                    "kind": "singleChoice",
                    "prompt": block.prompt,
                    "points": 1,
                    "skills": ["listening"],
                    "choices": block.choices,
                    "correctChoiceID": answer.lowercased(),
                    "explanation": "答案：\(answer)"
                ])
            }
            guard !items.isEmpty else { continue }
            sections.append([
                "id": "listening-\(letter.lowercased())",
                "title": "Part II Listening · Section \(letter)",
                "instructions": listeningInstructions(letter, band: input.band),
                "kind": "listening",
                "items": items
            ])
        }
        if !sections.isEmpty {
            sections[0]["audio"] = [[
                "id": "\(input.id)-listening",
                "title": "听力音频",
                "questionIDs": allIDs
            ]]
            sections[0]["playback"] = [
                "limit": "once",
                "allowPause": true,
                "allowSeek": false,
                "transcript": "afterSubmit"
            ]
        }
        return (sections, [])
    }

    static func listeningInstructions(_ letter: String, band: EnglishPaper.Exam.Band) -> String {
        switch (band, letter) {
        case (.cet6, "A"):
            return "Directions: In this section, you will hear two long conversations. At the end of each conversation, you will hear four questions."
        case (.cet6, "B"):
            return "Directions: In this section, you will hear two passages. At the end of each passage, you will hear three or four questions."
        case (.cet6, _):
            return "Directions: In this section, you will hear three lectures or talks. At the end of each lecture or talk, you will hear three or four questions."
        case (_, "A"):
            return "Directions: In this section, you will hear three news reports. At the end of each news report, you will hear two or three questions."
        case (_, "B"):
            return "Directions: In this section, you will hear two long conversations. At the end of each conversation, you will hear four questions."
        default:
            return "Directions: In this section, you will hear three passages. At the end of each passage, you will hear three or four questions."
        }
    }

    // MARK: - Reading

    static func parseReading(in text: String, answers: [Int: String],
                             legacy: Bool, warnings: inout [String]) -> (sections: [[String: Any]], materials: [[String: Any]]) {
        let heading = readingRange(in: text)
        let end = translationRange(in: text)?.lowerBound
        let body = slice(text, from: heading?.upperBound, to: end)
        guard !body.isEmpty else { return ([], []) }

        let aNumbers = legacy ? 36...45 : 26...35
        let bNumbers = legacy ? 46...55 : 36...45
        let cNumbers = legacy ? 56...65 : 46...55
        let aRange = sectionRange("A", in: body)
        let bRange = sectionRange("B", in: body)
        let cRange = sectionRange("C", in: body)
        let aText = slice(body, from: aRange?.upperBound, to: bRange?.lowerBound)
        let bText = slice(body, from: bRange?.upperBound ?? aRange?.upperBound, to: cRange?.lowerBound)
        let cText = slice(body, from: cRange?.upperBound, to: body.endIndex)

        var sections: [[String: Any]] = []
        var materials: [[String: Any]] = []

        if let section = parseReadingA(aText, numbers: aNumbers, answers: answers, warnings: &warnings) {
            sections.append(section.section)
            materials.append(section.material)
        }
        if let section = parseReadingB(bText, numbers: bNumbers, answers: answers, warnings: &warnings) {
            sections.append(section.section)
            materials.append(section.material)
        }
        let cSections = parseReadingC(cText, numbers: cNumbers, answers: answers, warnings: &warnings)
        sections.append(contentsOf: cSections.sections)
        materials.append(contentsOf: cSections.materials)
        return (sections, materials)
    }

    static func parseReadingA(_ text: String, numbers: ClosedRange<Int>, answers: [Int: String],
                              warnings: inout [String]) -> (section: [String: Any], material: [String: Any])? {
        guard !text.isEmpty else { return nil }
        let bankRange = wordBankRange(in: text)
        var passage = bankRange.map { String(text[..<$0.lowerBound]) } ?? text
        let bankText = bankRange.map { String(text[$0.lowerBound...]) } ?? ""
        let choices = wordBankChoices(in: bankText)
        guard choices.count >= 10 else {
            warnings.append("选词填空词库没有识别完整。")
            return nil
        }
        passage = stripDirections(passage, marker: "more than once")
        passage = replaceBlanks(passage, numbers: numbers)
        passage = compact(passage)
        guard passage.count > 40 else { return nil }
        var items: [[String: Any]] = []
        for number in numbers {
            guard let answer = answers[number]?.uppercased(),
                  choices.contains(where: { $0["id"] as? String == answer.lowercased() }) else {
                warnings.append("选词填空第 \(number) 题缺少可用的正确答案。")
                continue
            }
            items.append([
                "id": "q\(number)",
                "kind": "bankChoice",
                "prompt": "第 \(number) 空",
                "points": 1,
                "skills": ["reading.context"],
                "correctChoiceID": answer.lowercased(),
                "explanation": "答案：\(answer)"
            ])
        }
        guard !items.isEmpty else { return nil }
        let itemNumbers = Set(items.compactMap { item -> Int? in
            guard let id = item["id"] as? String else { return nil }
            return Int(id.dropFirst())
        })
        for number in numbers where !itemNumbers.contains(number) {
            passage = passage.replacingOccurrences(of: "{{q\(number)}}", with: "______")
        }
        return (
            ["id": "reading-a", "title": "Part III Reading · Section A",
             "instructions": "选词填空。", "materialID": "reading-a-material",
             "reuseChoices": false, "choices": choices, "items": items],
            ["id": "reading-a-material", "markdown": passage]
        )
    }

    static func parseReadingB(_ text: String, numbers: ClosedRange<Int>, answers: [Int: String],
                              warnings: inout [String]) -> (section: [String: Any], material: [String: Any])? {
        guard !text.isEmpty else { return nil }
        let statementStart = text.firstMatch(#"(?m)^[\s\-–—]*\#(numbers.lowerBound)\s*[.．、]\s*"#).flatMap {
            Range($0.range, in: text)?.lowerBound
        }
        guard let statementStart else {
            warnings.append("段落匹配题没有找到第 \(numbers.lowerBound) 题。")
            return nil
        }
        var passage = String(text[..<statementStart])
        let statements = String(text[statementStart...])
        var choices = paragraphChoices(in: passage)
        if choices.count < 2 {
            choices = "ABCDEFGHIJKL".map { letter in
                ["id": String(letter).lowercased(), "label": String(letter), "text": "段落 \(letter)"]
            }
        }
        passage = stripDirections(passage, marker: "Answer Sheet 2")
        if passage.count < 40 { passage = stripDirections(passage, marker: "more than once") }
        passage = compact(passage)
        guard passage.count > 40 else { return nil }
        var items: [[String: Any]] = []
        for block in questionBlocks(in: statements, numbers: numbers) {
            guard let answer = answers[block.number]?.uppercased(),
                  choices.contains(where: { $0["id"] as? String == answer.lowercased() }) else {
                warnings.append("段落匹配第 \(block.number) 题缺少可用的正确答案。")
                continue
            }
            items.append([
                "id": "q\(block.number)",
                "kind": "bankChoice",
                "prompt": cleanPrompt(block.text, number: block.number),
                "points": 1,
                "skills": ["reading.detail"],
                "correctChoiceID": answer.lowercased(),
                "explanation": "答案：\(answer)"
            ])
        }
        guard !items.isEmpty else { return nil }
        return (
            ["id": "reading-b", "title": "Part III Reading · Section B",
             "instructions": "段落匹配。", "materialID": "reading-b-material",
             "reuseChoices": true, "choices": choices, "items": items],
            ["id": "reading-b-material", "markdown": passage]
        )
    }

    static func parseReadingC(_ text: String, numbers: ClosedRange<Int>, answers: [Int: String],
                              warnings: inout [String]) -> (sections: [[String: Any]], materials: [[String: Any]]) {
        guard !text.isEmpty else { return ([], []) }
        let segments = passageSegments(in: text, numbers: numbers)
        var sections: [[String: Any]] = []
        var materials: [[String: Any]] = []
        for (index, segment) in segments.enumerated() {
            let base = numbers.lowerBound
            let upper = numbers.upperBound
            let current = index == 0 ? base...(base + 4) : (base + 5)...upper
            let label = index == 0 ? "One" : "Two"
            let id = "reading-c\(index + 1)"
            let materialID = "\(id)-material"
            let blocks = choiceQuestions(in: segment.text, numbers: current)
            guard !blocks.isEmpty else { continue }
            let firstStart = blocks[0].start
            var material = String(segment.text[..<firstStart])
            if let range = material.range(of: "following passage", options: .caseInsensitive) {
                let after = material[range.upperBound...]
                if let period = after.firstIndex(where: { $0 == "." || $0 == "。" }) {
                    material = String(after[after.index(after: period)...])
                } else { material = String(after) }
            } else {
                material = stripDirections(material, marker: "Directions:")
            }
            material = material.replacingOccurrences(of: #"(?im)^\s*Passage\s*(One|Two|1|2)\s*$"#,
                                                     with: "", options: .regularExpression)
            material = compact(material)
            if material.count < 40 { material = "Passage \(label)" }
            var items: [[String: Any]] = []
            for block in blocks {
                guard block.choices.count >= 2 else { continue }
                guard let answer = answers[block.number]?.uppercased(),
                      block.choices.contains(where: { $0["id"] as? String == answer.lowercased() }) else {
                    warnings.append("仔细阅读第 \(block.number) 题缺少可用的正确答案。")
                    continue
                }
                items.append([
                    "id": "q\(block.number)",
                    "kind": "singleChoice",
                    "prompt": block.prompt,
                    "points": 1,
                    "skills": ["reading.detail"],
                    "choices": block.choices,
                    "correctChoiceID": answer.lowercased(),
                    "explanation": "答案：\(answer)"
                ])
            }
            guard !items.isEmpty else { continue }
            sections.append([
                "id": id,
                "title": "Part III Reading · Passage \(label)",
                "instructions": "仔细阅读。",
                "materialID": materialID,
                "items": items
            ])
            materials.append(["id": materialID, "markdown": material])
        }
        return (sections, materials)
    }

    // MARK: - Question blocks and options

    struct QuestionBlock {
        let number: Int
        let start: String.Index
        let text: String
    }

    static func questionBlocks(in text: String, numbers: ClosedRange<Int>) -> [QuestionBlock] {
        let matches = text.matches(#"(?m)^[\s\-–—]*(\d{1,2})\s*[.．、]\s*"#)
        var values: [Int: QuestionBlock] = [:]
        for (index, match) in matches.enumerated() {
            guard let number = match.integer(1), numbers.contains(number),
                  let start = Range(match.range, in: text)?.lowerBound else { continue }
            let end = index + 1 < matches.count
                ? (Range(matches[index + 1].range, in: text)?.lowerBound ?? text.endIndex)
                : text.endIndex
            let value = String(text[start..<end].prefix(8_000))
            let block = QuestionBlock(number: number, start: start, text: value)
            if let existing = values[number] {
                let oldScore = existing.text.matches(#"[A-D]\s*[)）.．]"#).count
                let newScore = value.matches(#"[A-D]\s*[)）.．]"#).count
                if newScore > oldScore || (newScore == oldScore && value.count > existing.text.count) {
                    values[number] = block
                }
            } else {
                values[number] = block
            }
        }
        return values.values.sorted { $0.number < $1.number }
    }

    /// Rebuilds choice questions from question-number and option events in
    /// reading order. Two-column CET pages put A/C in the left column and B/D
    /// in the right, so a question's options are often separated by the next
    /// question's stem. Assigning each option to the earliest question that
    /// still lacks that letter reconstructs all four options without relying
    /// on coordinates.
    static func choiceQuestions(in text: String, numbers: ClosedRange<Int>) -> [ChoiceQuestion] {
        enum Kind {
            case question(Int)
            case option(String)
        }
        struct Event {
            let location: Int
            let end: Int
            let kind: Kind
        }

        let ns = text as NSString
        var events: [Event] = []
        var questionLocations = Set<Int>()

        func addQuestions(_ pattern: String) {
            for match in text.matches(pattern) {
                guard let number = match.integer(1), numbers.contains(number),
                      questionLocations.insert(match.range.location).inserted else { continue }
                events.append(Event(location: match.range.location, end: match.range.upperBound,
                                    kind: .question(number)))
            }
        }
        addQuestions(#"(?m)^[\s\-–—]*(\d{1,2})\s*[.．、]\s*"#)
        addQuestions(#"(?<=\s)(\d{1,2})\s*[.．、]\s*(?=[A-D]\s*[）).、])"#)
        if numbers.lowerBound >= 46 {
            addQuestions(#"(?<=\s)(4[6-9]|5[0-5])\s*[.．、]\s*(?=[A-Z])"#)
        }
        for match in text.matches(#"(?<![A-Za-z])([A-D])\s*[）).、]\s*"#) {
            guard let letter = match.letter(1) else { continue }
            events.append(Event(location: match.range.location, end: match.range.upperBound,
                                kind: .option(letter)))
        }
        // OCR sometimes drops the delimiter: `C They consume plenty of cereal.`
        for match in text.matches(#"(?m)^\s*([A-D])\s+(?=[A-Z])"#, options: []) {
            guard let letter = match.letter(1),
                  !events.contains(where: { $0.location == match.range.location }) else { continue }
            events.append(Event(location: match.range.location, end: match.range.upperBound,
                                kind: .option(letter)))
        }
        events.sort { $0.location < $1.location }

        var order: [Int] = []
        var starts: [Int: String.Index] = [:]
        var promptStarts: [Int: Int] = [:]
        var prompts: [Int: String] = [:]
        var choices: [Int: [String: String]] = [:]
        var lastQuestion: Int?

        func capturePrompt(_ number: Int, upTo location: Int) {
            guard prompts[number] == nil, let start = promptStarts[number], location > start else { return }
            prompts[number] = cleanStem(ns.substring(with: NSRange(location: start, length: location - start)))
        }

        func startQuestion(_ number: Int, event: Event) {
            guard choices[number] == nil else { return }
            order.append(number)
            promptStarts[number] = event.end
            choices[number] = [:]
            if let range = Range(NSRange(location: event.location, length: event.end - event.location),
                                 in: text) {
                starts[number] = range.lowerBound
            }
        }

        for (index, event) in events.enumerated() {
            switch event.kind {
            case .question(let number):
                if let lastQuestion { capturePrompt(lastQuestion, upTo: event.location) }
                startQuestion(number, event: event)
                lastQuestion = number
            case .option(let letter):
                // An option printed just above its question number (OCR puts
                // it on the previous row) belongs to that upcoming question.
                var target = order.first(where: { choices[$0]?[letter] == nil })
                if target == nil, index + 1 < events.count,
                   case .question(let upcoming) = events[index + 1].kind,
                   events[index + 1].location - event.end < 240 {
                    startQuestion(upcoming, event: events[index + 1])
                    target = upcoming
                }
                guard let target = target ?? lastQuestion,
                      choices[target]?[letter] == nil else { continue }
                capturePrompt(target, upTo: event.location)
                let next = index + 1 < events.count ? events[index + 1].location : ns.length
                guard next > event.end else { continue }
                let value = cleanOption(ns.substring(with: NSRange(location: event.end, length: next - event.end)))
                if !value.isEmpty { choices[target]?[letter] = value }
            }
        }

        return order.compactMap { number in
            guard let map = choices[number], !map.isEmpty, let start = starts[number] else { return nil }
            let values = "ABCD".compactMap { letter -> [String: Any]? in
                guard let text = map[String(letter)] else { return nil }
                return ["id": String(letter).lowercased(), "label": String(letter), "text": text]
            }
            let prompt = prompts[number].flatMap { $0.isEmpty ? nil : $0 } ?? "第 \(number) 题"
            return ChoiceQuestion(number: number, start: start, prompt: prompt, choices: values)
        }
    }

    struct ChoiceQuestion {
        let number: Int
        let start: String.Index
        let prompt: String
        let choices: [[String: Any]]
    }

    static func cleanStem(_ text: String) -> String {
        var value = compact(text)
        value = value.replacingOccurrences(of: #"(?im)^\s*Questions?\s+\d+\s+(?:and|to)\s+\d+.*$"#,
                                           with: "", options: .regularExpression)
        value = value.replacingOccurrences(of: #"\s+(?:Part|Section)\s+[A-Z]{1,3}\s*$"#,
                                           with: "", options: .regularExpression)
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func cleanOption(_ text: String) -> String {
        var value = compact(text)
        value = value.replacingOccurrences(of: #"(?m)^\s*=== PAGE \d+ ===\s*$"#, with: "", options: .regularExpression)
        value = value.replacingOccurrences(of: #"(?m)^\s*(?:四级|六级)\s*\d{4}\s*年\s*\d{1,2}\s*月[^\n]{0,30}$"#, with: "", options: .regularExpression)
        value = value.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        return value
    }

    static func cleanPrompt(_ block: String, number: Int) -> String {
        var value = block
        if let range = value.range(of: #"^\s*\d{1,2}\s*[.．、]\s*"#, options: .regularExpression) {
            value.removeSubrange(range)
        }
        if let match = value.firstMatch(#"[A-D]\s*[)）.．]\s*"#),
           let range = Range(match.range, in: value) {
            value = String(value[..<range.lowerBound])
        }
        value = compact(value)
        value = value.replacingOccurrences(of: #"(?im)^\s*Questions?\s+\d+\s+(?:and|to)\s+\d+.*$"#,
                                           with: "", options: .regularExpression)
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? "第 \(number) 题" : value
    }

    // MARK: - Reading helpers

    static func wordBankRange(in text: String) -> Range<String.Index>? {
        let matches = text.matches(#"(?m)^\s*[Aa]\s*[)）.．]\s*"#)
        for match in matches.reversed() {
            guard let start = Range(match.range, in: text)?.lowerBound else { continue }
            let tail = String(text[start...])
            let labels = Set(tail.matches(#"(?:^|\s)([A-Oa-o])\s*[)）.．]"#).compactMap { $0.letter(1) })
            if labels.count >= 10 { return start..<text.endIndex }
        }
        return nil
    }

    static func replaceBlanks(_ text: String, numbers: ClosedRange<Int>) -> String {
        var value = text.replacingOccurrences(of: #"[_\-—]{2,}\s*(\d{1,2})\s*[_\-—]{2,}"#,
                                               with: "{{q$1}}", options: .regularExpression)
        // OCR often drops the blank number, leaving it on its own line or as a
        // token such as `_JJ__`. Fill the remaining numbers in order.
        for number in numbers {
            value = value.replacingOccurrences(of: #"(?m)^\s*\#(number)\s*$"#,
                                               with: "{{q\(number)}}", options: .regularExpression)
        }
        let existing = Set(value.matches(#"\{\{q(\d{1,2})\}\}"#).compactMap { $0.integer(1) })
        var missing = numbers.filter { !existing.contains($0) }
        guard !missing.isEmpty else { return value }
        let tokens = value.matches(#"(?m)(?<![A-Za-z0-9])_{1,}[A-Za-z0-9!]{0,4}_{0,3}(?![A-Za-z0-9])"#)
        var result = ""
        var cursor = value.startIndex
        for match in tokens {
            guard !missing.isEmpty, let range = Range(match.range, in: value) else { break }
            result += value[cursor..<range.lowerBound]
            result += "{{q\(missing.removeFirst())}}"
            cursor = range.upperBound
        }
        result += value[cursor...]
        return result
    }

    static func stripDirections(_ text: String, marker: String) -> String {
        guard let range = text.range(of: marker, options: .caseInsensitive) else { return text }
        let after = text[range.upperBound...]
        if let period = after.firstIndex(where: { $0 == "." || $0 == "。" }) {
            return String(after[after.index(after: period)...])
        }
        return String(after)
    }

    static func wordBankChoices(in text: String) -> [[String: Any]] {
        var value = text
        value = value.replacingOccurrences(of: #"(?m)^\s*0\s*[)）.．、]\s+"#,
                                           with: "O) ", options: .regularExpression)
        value = value.replacingOccurrences(of: #"(?m)^\s*([A-O])D\s+"#,
                                           with: "$1) ", options: .regularExpression)
        // Scans often lose the space after the label (`A）attendance`) or glue
        // the label to the word (`Imood` for `I) mood`).
        value = value.replacingOccurrences(of: #"([A-O])\s*[)）.．](?=\S)"#,
                                           with: "$1) ", options: .regularExpression)
        value = value.replacingOccurrences(of: #"(?m)^\s*([A-O])([a-z])"#,
                                           with: "$1) $2", options: .regularExpression)
        let matches = value.matches(#"(?:^|\s)([A-Oa-o])\s*[)）.．、]?\s+"#, options: [])
        var values: [String: String] = [:]
        for (index, match) in matches.enumerated() {
            guard let letter = match.letter(1),
                  let start = Range(match.range, in: value)?.upperBound else { continue }
            let end = index + 1 < matches.count
                ? (Range(matches[index + 1].range, in: value)?.lowerBound ?? value.endIndex)
                : value.endIndex
            let text = cleanOption(String(value[start..<end]))
            if !text.isEmpty, values[letter] == nil { values[letter] = text }
        }
        return "ABCDEFGHIJKLMNO".compactMap { letter in
            guard let text = values[String(letter)] else { return nil }
            return ["id": String(letter).lowercased(), "label": String(letter), "text": text]
        }
    }

    static func paragraphChoices(in passage: String) -> [[String: Any]] {
        var expected = Character("A")
        var seen = Set<String>()
        var result: [[String: Any]] = []
        for match in passage.matches(#"(?m)^\s*\[?([A-O])\]?\s*[)）.．、]?\s+"#, options: []) {
            guard let letter = match.letter(1), letter == String(expected),
                  seen.insert(letter).inserted else { continue }
            result.append(["id": letter.lowercased(), "label": letter, "text": "段落 \(letter)"])
            expected = Character(UnicodeScalar(expected.unicodeScalars.first!.value + 1)!)
        }
        return result
    }

    static func passageSegments(in text: String, numbers: ClosedRange<Int>) -> [(label: String, text: String)] {
        let matches = text.matches(#"(?im)^\s*Passage\s*(One|Two|1|2)\b"#)
        if matches.count >= 2,
           let first = Range(matches[0].range, in: text)?.lowerBound,
           let second = Range(matches[1].range, in: text)?.lowerBound {
            return [("One", String(text[first..<second])), ("Two", String(text[second...]))]
        }
        let secondStart = numbers.lowerBound + 5
        if let second = text.firstMatch(#"(?m)^\s*\#(secondStart)\s*[.．、]\s*"#),
           let range = Range(second.range, in: text) {
            return [("One", String(text[..<range.lowerBound])), ("Two", String(text[range.lowerBound...]))]
        }
        return [("One", text)]
    }

    static let fullWidth: [Character: Character] = {
        let ascii = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        let wide = Array("ＡＢＣＤＥＦＧＨＩＪＫＬＭＮＯＰＱＲＳＴＵＶＷＸＹＺａｂｃｄｅｆｇｈｉｊｋｌｍｎｏｐｑｒｓｔｕｖｗｘｙｚ０１２３４５６７８９")
        return Dictionary(uniqueKeysWithValues: zip(wide, ascii))
    }()
}
