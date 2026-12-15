import Foundation

/// Extracts the 1–55 objective answers from a CET answer PDF's text.
///
/// CET answer books use several layouts: a compact key (`1. A 2. B`), a
/// per-question explanation (`故本题答案为 C`), a two-column explanation page
/// (`C）【精析】…`), and newer books (`答案解析 C。`). The parser tries the
/// compact and per-question forms first, then fills gaps from the ordered
/// explanation markers.
public struct CETAnswerKey: Sendable {
    public let answers: [Int: String]
    public let missing: [Int]
    public let warnings: [String]

    public init(answers: [Int: String], missing: [Int], warnings: [String]) {
        self.answers = answers
        self.missing = missing
        self.warnings = warnings
    }

    public static func parse(_ text: String, expected: Set<Int>, legacy: Bool = false) -> CETAnswerKey {
        let normalized = CETPaperParser.normalize(text)
        var answers: [Int: String] = [:]
        var warnings: [String] = []
        let aNumbers = Array(legacy ? 36...45 : 26...35)
        let bcNumbers = Array(legacy ? 46...65 : 36...55)

        // Some answer books contain a compact `答案速查` page with all 55
        // letters. It is far more reliable than the detailed explanation pages,
        // so use it first when present.
        if let range = normalized.range(of: "答案速查", options: .caseInsensitive) {
            let summary = summaryAnswers(in: String(normalized[range.lowerBound...]), expected: expected)
            for (number, letter) in summary where expected.contains(number) {
                answers[number] = letter
            }
            let missing = expected.sorted().filter { answers[$0] == nil }
            if missing.isEmpty {
                return CETAnswerKey(answers: answers, missing: [], warnings: [])
            }
            if summary.count >= 40 {
                warnings.append("答案速查表识别到 \(summary.count)/\(expected.count) 个答案。")
            }
        }

        // 1. Compact key lines: `1.A`, `26. C）`, `36. E.`.
        for match in normalized.matches(#"(?m)^\s*(\d{1,2})\s*[.．]\s*([A-O])\s*[）).．、]"#) {
            guard let number = match.integer(1), expected.contains(number),
                  let letter = match.letter(2), answers[number] == nil else { continue }
            answers[number] = letter
        }

        // Banked-cloze books print `31.答案：F）preventing`; these lines are
        // stronger than any letter that happens to appear in a listening
        // transcript or an option explanation, so they override earlier hits.
        for match in normalized.matches(#"(?m)^\s*(\d{1,2})\s*[.．、]\s*答案\s*[:：]\s*([A-O])\s*[）).．、]?"#) {
            guard let number = match.integer(1), expected.contains(number),
                  let letter = match.letter(2) else { continue }
            answers[number] = letter
        }

        // 2. Per-question blocks. Keep the strongest marker in each block.
        // Whitespace is removed before matching because OCR often splits a
        // Chinese phrase (`正 确答案`) or places the letter on its own line.
        // Start after the writing sample: its numbered sentences (`1. I
        // propose…`) otherwise become fake question blocks.
        let blocks: String
        if let listening = normalized.range(of: "Listening Comprehension", options: .caseInsensitive)
            ?? normalized.range(of: "听力原文", options: .caseInsensitive) {
            blocks = String(normalized[listening.lowerBound...])
        } else {
            blocks = normalized
        }
        let starts = blocks.matches(#"(?m)^\s*(\d{1,2})\s*(?:[.．、]\s*|【)"#)
        for (index, match) in starts.enumerated() {
            guard let number = match.integer(1), expected.contains(number) else { continue }
            guard let start = Range(match.range, in: blocks)?.lowerBound else { continue }
            let end = index + 1 < starts.count
                ? (Range(starts[index + 1].range, in: blocks)?.lowerBound ?? blocks.endIndex)
                : blocks.endIndex
            let block = String(blocks[start..<end].prefix(8_000))
            let squashed = block.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
            guard let letter = answer(in: squashed) else { continue }
            if answers[number] == nil { answers[number] = letter }
        }

        // 3. Ordered fallback for layouts where the number and explanation are
        // split across columns. Restrict the listening sequence to the
        // listening part; otherwise reading explanations shift the indices.
        let listeningText: String
        let readingText: String
        if let listening = normalized.range(of: "Listening Comprehension", options: .caseInsensitive),
           let reading = normalized.range(of: "Reading Comprehension", options: .caseInsensitive),
           listening.upperBound < reading.lowerBound {
            listeningText = String(normalized[listening.upperBound..<reading.lowerBound])
            readingText = String(normalized[reading.upperBound...])
        } else {
            listeningText = normalized
            readingText = normalized
        }
        fill(&answers, from: explanationSequence(in: listeningText, marker: "【精析】", allowed: "ABCD"),
             numbers: Array(1...25), warnings: &warnings, label: "听力")
        fill(&answers, from: explanationSequence(in: readingText, marker: "【语法判断】", allowed: "ABCDEFGHIJKLMNO"),
             numbers: aNumbers, warnings: &warnings, label: "选词填空")
        fill(&answers, from: explanationSequence(in: readingText, marker: "【精析】", allowed: "ABCDEFGHIJKLMNO"),
             numbers: bcNumbers, warnings: &warnings, label: "阅读")

        // Newer answer books put the letter in `因此，选项 B 是正确答案`.
        let newer = sequence(in: listeningText, pattern: #"选项\s*([A-D])\s*是正确答案"#, allowed: "ABCD")
        fill(&answers, from: newer, numbers: Array(1...25), warnings: &warnings, label: "听力")
        // Some books print every listening answer as `【答案】B` and lose the
        // question number; the letters are still in question order.
        let bracketedListening = sequence(in: listeningText, pattern: #"【答案】\s*[\[［]?([A-D])"#,
                                         allowed: "ABCD")
        fill(&answers, from: bracketedListening, numbers: Array(1...25),
             warnings: &warnings, label: "听力")
        let newerReading = sequence(in: readingText, pattern: #"答案解析\s*([A-O])(?![A-Za-z])"#,
                                    allowed: "ABCDEFGHIJKLMNO")
        fill(&answers, from: newerReading, numbers: bcNumbers, warnings: &warnings, label: "阅读")

        // Section B answer books print one `答案解析 X` per statement and
        // sometimes lose the statement number entirely during OCR. Map those
        // markers within each section so the letters stay aligned.
        if let bRange = readingText.range(of: "Section B", options: .caseInsensitive),
           let cRange = readingText.range(of: "Section C", options: .caseInsensitive),
           bRange.lowerBound < cRange.lowerBound {
            let bText = String(readingText[bRange.upperBound..<cRange.lowerBound])
            let cText = String(readingText[cRange.upperBound...])
            let bNumbers = Array(legacy ? 46...55 : 36...45)
            let cNumbers = Array(legacy ? 56...65 : 46...55)
            fill(&answers, from: sequence(in: bText, pattern: #"答案解析\s*([A-O])(?![A-Za-z])"#,
                                          allowed: "ABCDEFGHIJKLMNO"),
                 numbers: bNumbers, warnings: &warnings, label: "段落匹配")
            fill(&answers, from: sequence(in: cText, pattern: #"答案解析\s*([A-O])(?![A-Za-z])"#,
                                          allowed: "ABCDEFGHIJKLMNO"),
                 numbers: cNumbers, warnings: &warnings, label: "仔细阅读")
        }

        // 4. Ordered fallback for single-column explanation books whose
        // question numbers are lost or printed after the explanation. Section
        // B answers use `答案解析 X` or `X。由题干…`; Section C answers use
        // `故选项 X 正确` / `故选 X` / `因此选项 X 正确`.
        if let reading = normalized.range(of: "Reading Comprehension", options: .caseInsensitive) {
            let body = String(normalized[reading.upperBound...])
            let cStart = body.range(of: "Passage One", options: .caseInsensitive)?.lowerBound
                ?? body.range(of: "Section C", options: .caseInsensitive)?.lowerBound
            let bText = cStart.map { String(body[..<$0]) } ?? body
            let cText = cStart.map { String(body[$0...]) } ?? ""
            let bNumbers = Array(legacy ? 46...55 : 36...45)
            let cNumbers = Array(legacy ? 56...65 : 46...55)
            let bSequence = orderedAnswers(in: bText, patterns: [
                #"(?:答|營|笞)?案?解析[】\]]?\s*([A-O])(?![A-Za-z])"#,
                #"(?m)^\s*([A-O])[。.]\s*(?:由题干|由题)"#,
                #"【答案】\s*[\[［]?([A-O])"#
            ])
            fillOrdered(&answers, from: bSequence, numbers: bNumbers, warnings: &warnings, label: "段落匹配")
            let cSequence = orderedAnswers(in: cText, patterns: [
                #"故(?:选|选项)?\s*([A-O])\s*(?:项)?\s*(?:是|为)?\s*正"#,
                #"因此[，,]?\s*(?:选项)?\s*([A-O])\s*(?:项)?\s*(?:是|为)?\s*正"#,
                #"故选\s*([A-O])"#,
                #"选项\s*([A-O])\s*(?:是|为)?\s*正确"#,
                #"故答案为\s*([A-O])(?![A-Za-z])"#,
                #"因此[，,]?\s*答案为\s*([A-O])(?![A-Za-z])"#,
                #"所以[，,]?\s*答案为\s*([A-O])(?![A-Za-z])"#,
                #"【答案】\s*[\[［]?([A-O])"#
            ])
            fillOrdered(&answers, from: cSequence, numbers: cNumbers, warnings: &warnings, label: "仔细阅读")
        }

        let missing = expected.sorted().filter { answers[$0] == nil }
        if !missing.isEmpty {
            warnings.append("答案页缺少第 \(missing.map(String.init).joined(separator: "、")) 题。")
        }
        return CETAnswerKey(answers: answers, missing: missing, warnings: warnings)
    }

    /// Strong markers that identify the chosen option inside a question block.
    static func answer(in block: String) -> String? {
        let patterns = [
            #"【答案】\s*[\[［]?([A-O])[\]］]?"#,
            #"^\d{1,2}\s*[.．、]\s*([A-O])\s*[)）]"#,
            #"^\s*([A-O])\s*[)）]?\s*[。.]"#,
            #"【(?:精析|语法判断|详解)】\s*\[([A-O])\]"#,
            #"【(?:精析|语法判断|详解)】\s*([A-O])\s*[。.)）]"#,
            #"故本题答案为\s*([A-O])"#,
            #"故答案为\s*([A-O])"#,
            #"因此[，,]?\s*答案为\s*([A-O])"#,
            #"所以\s*[答營笞築][案築]?是\s*([A-O])\s*项?"#,
            #"[答營笞築][案築]?[是为]\s*([A-O])\s*项"#,
            #"答案(?:解析|是|为)\s*[:：]?\s*([A-O])(?![A-Za-z])"#,
            #"正确答案(?:是|为)?\s*(?:选项)?\s*([A-O])(?![A-Za-z])"#,
            #"选项\s*([A-O])\s*(?:是|为)?\s*正确答"#,
            #"选项\s*([A-O])\s*正"#,
            #"[答營笞][^\n]{0,4}?解\s*析\s*([A-O])(?![A-Za-z])"#,
            #"选项\s*([A-O])\s*(?:正确|符合)"#,
            #"([A-O])\s*与[^。]{0,80}为正确答"#,
            #"([A-O])\s*与[^。]{0,80}为正"#,
            #"([A-O])\s*项?[^。]{0,60}故为(?:正确)?答案"#,
            #"([A-O])\s*项?[^。]{0,60}为正确答"#,
            #"([A-O])\s*项?[^。]{0,60}为答案"#,
            #"([A-O])\s*为正确答案"#,
            #"([A-O])\s*为答案"#,
            #"([A-O])\s*项[^。]{0,60}一致"#,
            #"([A-O])\s*项?是正确答案"#,
            #"故选\s*([A-O])"#,
            #"答案选\s*([A-O])"#,
            #"【答案】\s*([A-O])"#,
            #"([A-O])\s*[)）]?\s*[。.]?\s*【(?:精析|语法判断|详解)】"#,
            #"【(?:精析|语法判断|详解)】\s*([A-O])\s*[。.)）]"#,
            #"【(?:精析|语法判断)】[^\n]{0,80}\n\s*([A-O])\s*[）)]?"#
        ]
        for pattern in patterns {
            if let match = block.firstMatch(pattern), let letter = match.letter(1) {
                return letter
            }
        }
        return nil
    }

    /// Reads the compact key page. OCR often reads `I` as `1` and `O` as `0`.
    static func summaryAnswers(in text: String, expected: Set<Int>) -> [Int: String] {
        var value = text
        value = value.replacingOccurrences(of: #"(?m)(\d{1,2})\s*[.．]\s*1(?![0-9])"#,
                                           with: "$1. I", options: .regularExpression)
        value = value.replacingOccurrences(of: #"(?m)(\d{1,2})\s*[.．]\s*0(?![0-9])"#,
                                           with: "$1. O", options: .regularExpression)
        var result: [Int: String] = [:]
        for match in value.matches(#"(?m)(\d{1,2})\s*[.．]\s*([A-O])(?![A-Za-z])"#) {
            guard let number = match.integer(1), let letter = match.letter(2),
                  expected.contains(number), result[number] == nil else { continue }
            result[number] = letter
        }
        return result
    }

    /// Reads one answer per explanation marker. Some OCR layouts place the
    /// letter on the line before `【精析】`, others on the next line.
    static func explanationSequence(in text: String, marker: String, allowed: String) -> [String] {
        let letters = Set(allowed)
        let matches = text.matches(NSRegularExpression.escapedPattern(for: marker))
        var result: [String] = []
        for match in matches {
            guard let range = Range(match.range, in: text) else { continue }
            let beforeStart = text.index(range.lowerBound, offsetBy: -40, limitedBy: text.startIndex) ?? text.startIndex
            let before = String(text[beforeStart..<range.lowerBound])
            if let letter = before.lastMatch(#"([A-O])\s*[）)]?\s*$"#), letters.contains(letter) {
                result.append(letter)
                continue
            }
            let afterEnd = text.index(range.upperBound, offsetBy: 160, limitedBy: text.endIndex) ?? text.endIndex
            let after = String(text[range.upperBound..<afterEnd])
            if let letter = after.firstMatch(#"(?m)^\s*([A-O])\s*[）)]?\s*$"#)?.letter(1),
               letters.contains(letter) {
                result.append(letter)
                continue
            }
            if let letter = after.firstMatch(#"\s([A-O])\s*[）)]"#)?.letter(1), letters.contains(letter) {
                result.append(letter)
            }
        }
        return result
    }

    static func sequence(in text: String, pattern: String, allowed: String) -> [String] {
        let letters = Set(allowed)
        return text.matches(pattern).compactMap { match in
            guard let letter = match.letter(1), letters.contains(letter) else { return nil }
            return letter
        }
    }

    static func orderedAnswers(in text: String, patterns: [String]) -> [String] {
        guard !text.isEmpty else { return [] }
        var events: [(Int, String)] = []
        for pattern in patterns {
            for match in text.matches(pattern, options: []) {
                guard let letter = match.letter(1) else { continue }
                events.append((match.range.location, letter))
            }
        }
        events.sort { $0.0 < $1.0 }
        var result: [String] = []
        var last = -100
        for (position, letter) in events where position - last > 6 {
            result.append(letter)
            last = position
        }
        return result
    }

    static func fill(_ answers: inout [Int: String], from sequence: [String],
                     numbers: [Int], warnings: inout [String], label: String) {
        guard !sequence.isEmpty else { return }
        let missing = numbers.filter { answers[$0] == nil }
        guard !missing.isEmpty else { return }
        if sequence.count == numbers.count {
            for (number, letter) in zip(numbers, sequence) where answers[number] == nil {
                answers[number] = letter
            }
            return
        }
        if sequence.count > numbers.count / 2 {
            warnings.append("\(label)答案顺序识别到 \(sequence.count)/\(numbers.count) 个，未强行补齐。")
        }
    }

    /// Aligns ordered markers with question numbers using already-known
    /// answers as anchors. Books sometimes print two explanations without a
    /// question number and omit the conclusion phrase for a third question;
    /// a plain positional fill would shift every letter after the gap.
    static func fillOrdered(_ answers: inout [Int: String], from sequence: [String],
                            numbers: [Int], warnings: inout [String], label: String) {
        guard !sequence.isEmpty, sequence.count >= numbers.count / 2 else { return }
        var used = 0
        for number in numbers {
            guard used < sequence.count else { break }
            if let known = answers[number] {
                if known.caseInsensitiveCompare(sequence[used]) == .orderedSame {
                    used += 1
                }
                continue
            }
            answers[number] = sequence[used]
            used += 1
        }
        let remaining = numbers.filter { answers[$0] == nil }
        if !remaining.isEmpty && sequence.count >= numbers.count / 2 {
            warnings.append("\(label)答案按顺序匹配到 \(numbers.count - remaining.count)/\(numbers.count) 题。")
        }
    }
}

struct TextMatch {
    let result: NSTextCheckingResult
    let source: String

    var range: NSRange { result.range }

    func integer(_ index: Int) -> Int? {
        guard index < result.numberOfRanges,
              let range = Range(result.range(at: index), in: source) else { return nil }
        return Int(source[range])
    }

    func letter(_ index: Int) -> String? {
        guard index < result.numberOfRanges,
              let range = Range(result.range(at: index), in: source) else { return nil }
        return source[range].uppercased()
    }
}

extension String {
    func matches(_ pattern: String, options: NSRegularExpression.Options = [.caseInsensitive]) -> [TextMatch] {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        return expression.matches(in: self, options: [], range: NSRange(startIndex..., in: self))
            .map { TextMatch(result: $0, source: self) }
    }

    func firstMatch(_ pattern: String, options: NSRegularExpression.Options = [.caseInsensitive]) -> TextMatch? {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        guard let match = expression.firstMatch(in: self, options: [], range: NSRange(startIndex..., in: self)) else { return nil }
        return TextMatch(result: match, source: self)
    }

    func lastMatch(_ pattern: String, options: NSRegularExpression.Options = [.caseInsensitive]) -> String? {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        let all = expression.matches(in: self, options: [], range: NSRange(startIndex..., in: self))
        guard let match = all.last else { return nil }
        return TextMatch(result: match, source: self).letter(1)
    }
}
