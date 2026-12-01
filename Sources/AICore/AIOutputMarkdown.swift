import Foundation

public enum AIOutputMarkdown {
    public static func note(_ text: String) -> String {
        transformOutsideCode(text)
            .trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    private static func transformOutsideCode(_ text: String) -> String {
        var segments: [(text: String, code: Bool)] = []
        var plain = ""
        var code = ""
        var fence: String?
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let active = fence {
                code += line + "\n"
                if trimmed.hasPrefix(active) {
                    segments.append((code, true))
                    code = ""
                    fence = nil
                }
            } else if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                if !plain.isEmpty {
                    segments.append((plain, false))
                    plain = ""
                }
                fence = trimmed.hasPrefix("```") ? "```" : "~~~"
                code += line + "\n"
            } else {
                plain += line + "\n"
            }
        }
        if !plain.isEmpty { segments.append((plain, false)) }
        if !code.isEmpty { segments.append((code, true)) }
        return segments.map { $0.code ? $0.text : transform($0.text) }.joined()
    }

    private static func transform(_ segment: String) -> String {
        var result = replace(#"[ \t]*\\\[(.*?)\\\][ \t]*"#, in: segment, options: [.dotMatchesLineSeparators]) { groups in
            let content = groups[1].trimmingCharacters(in: .whitespacesAndNewlines)
            return content.isEmpty ? "" : "\n\n$$\n" + content + "\n$$\n\n"
        }
        result = replace(#"\n{3,}"#, in: result, options: []) { _ in "\n\n" }
        result = replace(#"(?<!\\)\\\((.+?)(?<!\\)\\\)"#, in: result, options: []) { groups in
            "$" + groups[1] + "$"
        }
        result = replace(#"[ \t]*\[S[1-9][0-9]*(?:[ \t]+p[1-9][0-9]*)?\]"#, in: result, options: []) { _ in "" }
        return result
    }

    private static func replace(_ pattern: String, in source: String, options: NSRegularExpression.Options,
                                transform: ([String]) -> String) -> String {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: options) else { return source }
        var result = ""
        var cursor = source.startIndex
        for match in expression.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
            guard let range = Range(match.range, in: source) else { continue }
            var groups: [String] = []
            for index in 0..<match.numberOfRanges {
                if let group = Range(match.range(at: index), in: source) {
                    groups.append(String(source[group]))
                } else {
                    groups.append("")
                }
            }
            result += source[cursor..<range.lowerBound]
            result += transform(groups)
            cursor = range.upperBound
        }
        result += source[cursor...]
        return result
    }
}
