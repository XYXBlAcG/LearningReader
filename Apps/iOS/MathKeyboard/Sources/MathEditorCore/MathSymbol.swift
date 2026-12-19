import Foundation

public enum SymbolOutput: String, CaseIterable, Codable, Sendable { case latex, unicode }

public enum MathSymbol: String, CaseIterable, Sendable {
    case alpha, beta, gamma, delta, epsilon, theta, pi, lambda, mu, sigma, phi, omega, infinity
    case less, greater, lessEqual, greaterEqual, notEqual, approximate, arrow, plusMinus, multiplication
    case element, union, intersection, forall, exists, negation, implies, equivalent, real, integer
    case partial, nabla, angle, perpendicular, parallel
    public var label: String {
        switch self {
        case .alpha: return "α"
        case .beta: return "β"
        case .gamma: return "γ"
        case .delta: return "δ"
        case .epsilon: return "ε"
        case .theta: return "θ"
        case .pi: return "π"
        case .lambda: return "λ"
        case .mu: return "μ"
        case .sigma: return "σ"
        case .phi: return "φ"
        case .omega: return "ω"
        case .infinity: return "∞"
        case .less: return "<"
        case .greater: return ">"
        case .lessEqual: return "≤"
        case .greaterEqual: return "≥"
        case .notEqual: return "≠"
        case .approximate: return "≈"
        case .arrow: return "→"
        case .plusMinus: return "±"
        case .multiplication: return "×"
        case .element: return "∈"
        case .union: return "∪"
        case .intersection: return "∩"
        case .forall: return "∀"
        case .exists: return "∃"
        case .negation: return "¬"
        case .implies: return "⇒"
        case .equivalent: return "⇔"
        case .real: return "ℝ"
        case .integer: return "ℤ"
        case .partial: return "∂"
        case .nabla: return "∇"
        case .angle: return "∠"
        case .perpendicular: return "⊥"
        case .parallel: return "∥"
        }
    }
    public func output(_ mode: SymbolOutput) -> String {
        if mode == .unicode { return label }
        switch self {
        case .epsilon: return "\\varepsilon"
        case .infinity: return "\\infty"
        case .less, .greater: return label
        case .lessEqual: return "\\leq"
        case .greaterEqual: return "\\geq"
        case .notEqual: return "\\neq"
        case .approximate: return "\\approx"
        case .arrow: return "\\to"
        case .plusMinus: return "\\pm"
        case .multiplication: return "\\times"
        case .element: return "\\in"
        case .union: return "\\cup"
        case .intersection: return "\\cap"
        case .forall: return "\\forall"
        case .exists: return "\\exists"
        case .negation: return "\\neg"
        case .implies: return "\\Rightarrow"
        case .equivalent: return "\\Leftrightarrow"
        case .real: return "\\mathbb{R}"
        case .integer: return "\\mathbb{Z}"
        case .angle: return "\\angle"
        case .perpendicular: return "\\perp"
        case .parallel: return "\\parallel"
        default: return "\\" + rawValue
        }
    }
}
