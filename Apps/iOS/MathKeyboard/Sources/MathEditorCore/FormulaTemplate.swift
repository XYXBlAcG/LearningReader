import Foundation

public struct TemplateStop: Equatable, Sendable {
    public let offset: Int
    public let label: String
}

public struct GeneratedTemplate: Equatable, Sendable {
    public let text: String
    public let stops: [TemplateStop]
}

public enum FormulaPart: Codable, Equatable, Sendable {
    case text(String)
    case slot(String)
}

public struct FormulaPattern: Codable, Equatable, Sendable {
    public let parts: [FormulaPart]
    public var matrix: MatrixConfiguration?
    public var generated: GeneratedTemplate {
        var text = ""
        var stops: [TemplateStop] = []
        for part in parts {
            switch part {
            case .text(let value): text += value
            case .slot(let label): stops.append(TemplateStop(offset: text.count, label: label))
            }
        }
        stops.append(TemplateStop(offset: text.count, label: "完成"))
        return GeneratedTemplate(text: text, stops: stops)
    }
}

public enum FormulaTemplate: String, CaseIterable, Identifiable, Sendable {
    case fraction, squareRoot, superscript, `subscript`, nthRoot, sum, product, integral, limit
    case parentheses, absolute, cases, aligned, bold, blackboard, vector
    case cubeRoot, fourthRoot
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .fraction: return "a/b"
        case .squareRoot: return "√"
        case .cubeRoot: return "∛"
        case .fourthRoot: return "∜"
        case .superscript: return "xⁿ"
        case .subscript: return "xₙ"
        case .nthRoot: return "ⁿ√"
        case .sum: return "∑"
        case .product: return "∏"
        case .integral: return "∫"
        case .limit: return "lim"
        case .parentheses: return "(x)"
        case .absolute: return "|x|"
        case .cases: return "分段"
        case .aligned: return "对齐"
        case .bold: return "粗体"
        case .blackboard: return "𝔸"
        case .vector: return "向量"
        }
    }
    public var name: String {
        switch self {
        case .fraction: return "分式"
        case .squareRoot: return "平方根"
        case .cubeRoot: return "立方根"
        case .fourthRoot: return "四次方根"
        case .nthRoot: return "自定义次数根式"
        case .superscript: return "上标"
        case .subscript: return "下标"
        default: return label
        }
    }
    public var generated: GeneratedTemplate { pattern.generated }
    public var pattern: FormulaPattern {
        let parts: [FormulaPart]
        switch self {
        case .fraction: parts = [.text("\\frac{"), .slot("分子"), .text("}{"), .slot("分母"), .text("}")]
        case .squareRoot: parts = [.text("\\sqrt{"), .slot("根号内"), .text("}")]
        case .cubeRoot, .fourthRoot:
            parts = [.text(self == .cubeRoot ? "\\sqrt[3]{" : "\\sqrt[4]{"), .slot("被开方项"), .text("}")]
        case .superscript: parts = [.text("^{"), .slot("上标"), .text("}")]
        case .subscript: parts = [.text("_{"), .slot("下标"), .text("}")]
        case .nthRoot: parts = [.text("\\sqrt["), .slot("根指数"), .text("]{"), .slot("被开方项"), .text("}")]
        case .sum, .product, .integral:
            let command = self == .sum ? "sum" : self == .product ? "prod" : "int"
            parts = [.text("\\" + command + "_{"), .slot("下限"), .text("}^{"), .slot("上限"), .text("} ")]
        case .limit: parts = [.text("\\lim_{"), .slot("趋近条件"), .text("} ")]
        case .parentheses: parts = [.text("\\left("), .slot("括号内"), .text("\\right)")]
        case .absolute: parts = [.text("\\left\\lvert "), .slot("绝对值内"), .text("\\right\\rvert")]
        case .cases: parts = [.text("\\begin{cases}"), .slot("表达式 1"), .text(" & "), .slot("条件 1"), .text(" \\\\ "), .slot("表达式 2"), .text(" & "), .slot("条件 2"), .text("\\end{cases}")]
        case .aligned: parts = [.text("\\begin{aligned}"), .slot("左侧 1"), .text(" &= "), .slot("右侧 1"), .text(" \\\\ "), .slot("左侧 2"), .text(" &= "), .slot("右侧 2"), .text("\\end{aligned}")]
        case .bold, .blackboard, .vector:
            let command = self == .bold ? "mathbf" : self == .blackboard ? "mathbb" : "vec"
            parts = [.text("\\" + command + "{"), .slot("内容"), .text("}")]
        }
        return FormulaPattern(parts: parts)
    }
}

public enum MatrixEnvironment: String, CaseIterable, Codable, Sendable {
    case bmatrix, pmatrix, vmatrix, Vmatrix, Bmatrix, matrix
    public var label: String {
        switch self {
        case .bmatrix: return "[ ]"
        case .pmatrix: return "( )"
        case .vmatrix: return "| |"
        case .Vmatrix: return "‖ ‖"
        case .Bmatrix: return "{ }"
        case .matrix: return "无"
        }
    }
}

public struct MatrixConfiguration: Codable, Equatable, Sendable {
    public let rows: Int
    public let columns: Int
    public let environment: MatrixEnvironment
    public init(rows: Int, columns: Int, environment: MatrixEnvironment) throws {
        guard (1...6).contains(rows), (1...6).contains(columns) else { throw FormulaError.invalidMatrix }
        self.rows = rows; self.columns = columns; self.environment = environment
    }
    public var pattern: FormulaPattern {
        var parts: [FormulaPart] = [.text("\\begin{\(environment.rawValue)}\n")]
        for row in 0..<rows {
            if row > 0 { parts.append(.text(" \\\\\n")) }
            for column in 0..<columns {
                if column > 0 { parts.append(.text(" & ")) }
                parts.append(.slot("第 \(row + 1) 行 \(column + 1) 列"))
            }
        }
        parts.append(.text("\n\\end{\(environment.rawValue)}"))
        return FormulaPattern(parts: parts, matrix: self)
    }
}

public enum FormulaError: Error { case invalidMatrix, invalidDocument, unsupportedVersion }

public enum FormulaOutput: String, CaseIterable, Codable, Sendable {
    case plain, inline, display, parentheses, brackets
    public var label: String {
        switch self {
        case .plain: return "纯公式"
        case .inline: return "$…$"
        case .display: return "$$…$$"
        case .parentheses: return "\\(…\\)"
        case .brackets: return "\\[…\\]"
        }
    }
    public func wrap(_ latex: String) -> String {
        switch self {
        case .plain: return latex
        case .inline: return "$" + latex + "$"
        case .display: return "$$\n" + latex + "\n$$"
        case .parentheses: return "\\(" + latex + "\\)"
        case .brackets: return "\\[" + latex + "\\]"
        }
    }
}

public enum LatexBoundary {
    public static func insertion(_ text: String, after context: String?) -> String {
        guard let first = text.utf8.first,
              (65...90).contains(first) || (97...122).contains(first),
              let bytes = context.map({ Array($0.utf8) }) else { return text }
        var index = bytes.count
        while index > 0, (65...90).contains(bytes[index - 1]) || (97...122).contains(bytes[index - 1]) { index -= 1 }
        guard index < bytes.count else { return text }
        var backslashes = 0
        while index > 0, bytes[index - 1] == 92 { backslashes += 1; index -= 1 }
        return backslashes.isMultiple(of: 2) ? text : " " + text
    }
}
