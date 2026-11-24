import Foundation

public struct QuestionVerification: Codable, Equatable, Sendable {
    public enum Method: String, Codable, Sendable { case symbolic, ai }
    public enum Basis: String, Codable, CaseIterable, Sendable {
        case integrand, reference

        public var title: String {
            switch self {
            case .integrand: "被积函数"
            case .reference: "参考原函数"
            }
        }
    }

    public enum Verdict: String, Codable, Sendable {
        case correct, domainMismatch, derivativeMismatch, indeterminate

        public var title: String {
            switch self {
            case .correct: "核验通过"
            case .domainMismatch: "定义域不符合"
            case .derivativeMismatch: "导数不匹配"
            case .indeterminate: "无法判定"
            }
        }
    }

    public let method: Method
    public let basis: Basis
    public let verdict: Verdict
    public let target: String
    public let formula: String
    public let variable: String
    public let checkedInterval: String
    public let detail: String
    public let date: Date

    public init(method: Method, basis: Basis, verdict: Verdict, target: String, formula: String, variable: String, checkedInterval: String,
                detail: String, date: Date = Date()) {
        self.method = method
        self.basis = basis
        self.verdict = verdict
        self.target = target
        self.formula = formula
        self.variable = variable
        self.checkedInterval = checkedInterval
        self.detail = detail
        self.date = date
    }

    public var title: String {
        switch (method, basis, verdict) {
        case (.ai, _, .correct): "AI 估计一致"
        case (.ai, _, .domainMismatch): "AI 提示定义域问题"
        case (.ai, _, .derivativeMismatch): "AI 提示导数有差异"
        case (.ai, _, .indeterminate): "AI 无法判定"
        case (.symbolic, .reference, .correct): "与参考式相差常数"
        default: verdict.title
        }
    }

    func validate() throws {
        guard !target.isEmpty, target.count <= 500, !formula.isEmpty, formula.count <= 500, variable.count == 1,
              checkedInterval.count <= 240, !detail.isEmpty, detail.count <= 3600 else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }
}
