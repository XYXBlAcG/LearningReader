import Foundation
import AICore
import PracticeCore

struct IntegralQuestionContext: Identifiable {
    let id = UUID()
    let title: String
    let stem: String
    let referenceAnswer: String
    let assessment: QuestionAssessmentReference?

    init(title: String, stem: String, referenceAnswer: String, assessment: QuestionAssessmentReference?) {
        self.title = title
        self.stem = stem
        self.referenceAnswer = referenceAnswer
        self.assessment = assessment
    }

    init(_ question: StudyQuestion) {
        self.init(title: question.label, stem: question.request, referenceAnswer: question.answer, assessment: question.assessmentReference)
    }

    var canVerify: Bool { !problems.isEmpty || stem.contains("\\int") || stem.contains("不定积分") }

    struct Problem: Equatable, Hashable {
        let integrand: String
        let variable: String
        let interval: String
    }

    var problems: [Problem] {
        var seen = Set<Problem>()
        return Self.math(in: stem).compactMap { source in
            let left = source.split(separator: "=", maxSplits: 1).first.map(String.init) ?? ""
            let head = #"^\s*\\int(?![A-Za-z])\s*(.*?)\s*(?:\\mathrm\{d\}|(?<![A-Za-z])d|\bd)\s*([A-Za-z])\s*[,，。]?\s*$"#
            guard let groups = Self.captures(head, in: left), groups.count == 2 else { return nil }
            let integrand = groups[0].trimmingCharacters(in: .whitespacesAndNewlines)
            guard let first = integrand.first, first != "_", first != "^", !integrand.contains("\\int"),
                  !integrand.contains("\\\\") else { return nil }
            let item = Problem(integrand: integrand, variable: groups[1], interval: explicitInterval(variable: groups[1]))
            return seen.insert(item).inserted ? item : nil
        }
    }

    var referenceCandidates: [String] {
        var seen = Set<String>()
        return Array(Self.math(in: referenceAnswer).reversed().compactMap { latex -> String? in
            guard !latex.contains("\\\\"), let last = latex.split(separator: "=").last else { return nil }
            let formula = Self.clean(String(last))
            guard !formula.isEmpty, formula.count <= 500, !formula.contains("\\int"),
                  !formula.contains("'"), !formula.contains("\\Rightarrow"), !formula.contains("\\qquad"),
                  seen.insert(formula).inserted else { return nil }
            return formula
        }.prefix(8))
    }

    static func clean(_ string: String) -> String {
        var text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        for (opening, closing) in [("$$", "$$"), ("$", "$"), (#"\("#, #"\)"#), (#"\["#, #"\]"#)] {
            if text.hasPrefix(opening), text.hasSuffix(closing), text.count >= opening.count + closing.count {
                text = String(text.dropFirst(opening.count).dropLast(closing.count))
                break
            }
        }
        return text.replacingOccurrences(of: #"^\s*(?:[Ff]\s*\([A-Za-z]\)\s*)?=\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func explicitInterval(variable: String) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: variable)
        let conditions = Self.math(in: stem).compactMap { text -> String? in
            if let match = Self.captures("^" + escaped + #"\s*\\in\s*([\[(][^\[\]()]+[\])])\s*$"#, in: text) {
                return match.first
            }
            if let match = Self.captures("^" + escaped + #"\s*([<>])\s*(-?[0-9]+)\s*$"#, in: text) {
                return match[0] == ">" ? "(" + match[1] + ",\\infty)" : "(-\\infty," + match[1] + ")"
            }
            return nil
        }
        let unique = Set(conditions)
        return unique.count == 1 ? unique.first ?? "" : ""
    }

    private static func math(in markdown: String) -> [String] {
        let pattern = #"(?s)\$\$(.+?)\$\$|\$(.+?)\$|\\\[(.+?)\\\]|\\\((.+?)\\\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown)).compactMap { match in
            (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: markdown) }
                .first.map { String(markdown[$0]) }
        }
    }

    private static func captures(_ pattern: String, in string: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
              let match = regex.firstMatch(in: string, range: NSRange(string.startIndex..., in: string)) else { return nil }
        return (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: string).map { String(string[$0]) } }
    }
}

struct IntegralVerificationInput: Encodable, Equatable {
    var target: String
    var candidate: String
    var variable: String
    var interval: String
    var mode: QuestionVerification.Basis

    var wire: [String: String] {
        ["target": target, "candidate": candidate, "variable": variable, "interval": interval, "mode": mode.rawValue]
    }

    var isValid: Bool {
        !target.isEmpty && target.count <= 500 && !candidate.isEmpty && candidate.count <= 500 &&
        variable.range(of: #"^[a-df-zA-BD-Z]$"#, options: .regularExpression) != nil && interval.count <= 240
    }
}

struct IntegralSymbolicResult: Decodable {
    struct Witness: Decodable {
        let point: String
        let difference: String
        let corner: Bool?
    }

    let status: QuestionVerification.Verdict
    let mode: QuestionVerification.Basis
    let message: String
    let targetDomain: String?
    let candidateDomain: String?
    let missing: String?
    let verified: String?
    let derivative: String?
    let expected: String?
    let missingConstant: Bool?
    let counterexample: Witness?

    var summaryMarkdown: String { summarySections.joined(separator: "\n\n") }

    var assessmentMarkdown: String {
        var accepted = ""
        for section in summarySections where accepted.count + section.count + 2 <= 3600 {
            if !accepted.isEmpty { accepted += "\n\n" }
            accepted += section
        }
        return accepted
    }

    private var summarySections: [String] {
        var sections = [message]
        for (label, formula) in [
            ("要求的区间", targetDomain), ("答案的实数定义域", candidateDomain),
            ("已核验的范围", verified), ("缺失的范围", missing),
            ("你的答案求导", derivative), (mode == .integrand ? "题目的被积函数" : "参考式求导", expected),
        ] {
            if let formula, !formula.isEmpty {
                sections.append("**" + label + "**\n\n$$\n" + formula + "\n$$")
            }
        }
        if let witness = counterexample {
            let value = witness.corner == true ? "该点的导数或单侧斜率不符合。" : "该点两者的导数差并非零。"
            sections.append("**反例点**\n\n$$\n" + witness.point + "\n$$\n\n" + value +
                            "\n\n$$\n" + witness.difference + "\n$$")
        }
        if status == .correct, missingConstant == true, mode == .integrand {
            sections.append("这是一个原函数。写通解时可以补上积分常数 $C$。")
        }
        return sections
    }
}
