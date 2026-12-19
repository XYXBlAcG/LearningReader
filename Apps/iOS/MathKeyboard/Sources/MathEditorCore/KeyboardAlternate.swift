public enum KeyboardAlternate: Equatable, Sendable {
    case text(String)
    case symbol(MathSymbol)
    case template(FormulaTemplate)

    public static let roots: [Self] = [.template(.squareRoot), .template(.cubeRoot), .template(.fourthRoot), .template(.nthRoot)]
    private static let pairs: [(String, MathSymbol)] = [
        ("a", .alpha), ("b", .beta), ("g", .gamma), ("d", .delta), ("e", .epsilon), ("t", .theta),
        ("p", .pi), ("l", .lambda), ("m", .mu), ("s", .sigma), ("f", .phi), ("w", .omega)
    ]
    private static let textAlternates: [String: [String]] = [
        "<": ["≤", ">"], ">": ["≥", "<"],
        "≤": ["<", "≥"], "≥": [">", "≤"],
        "=": ["≠", "≈"], "≠": ["=", "≈"], "≈": ["=", "≠"],
        "+": ["±"], "-": ["−"], "±": ["+"],
        ".": [","], ",": ["."], "0": ["%"], "%": ["0"]
    ]

    public var label: String {
        switch self {
        case .text(let value): value
        case .symbol(let value): value.label
        case .template(let value): value.label
        }
    }

    public var accessibilityLabel: String {
        if case .template(let value) = self { return value.name }
        return label
    }

    public static func options(for label: String) -> [Self] {
        if let pair = pairs.first(where: { $0.0 == label.lowercased() }) { return [.symbol(pair.1)] }
        if let pair = pairs.first(where: { $0.1.label == label }) { return [.text(pair.0), .text(pair.0.uppercased())] }
        if let alternates = textAlternates[label] { return alternates.map { .text($0) } }
        return []
    }

    public func edit(output: SymbolOutput) -> FormulaEdit {
        switch self {
        case .text(let value): .text(value)
        case .symbol(let value): .text(value.output(output))
        case .template(let value): .template(value)
        }
    }
}
