import Foundation

public enum ChoicePracticeKind: String, Codable, Equatable, Hashable, Sendable {
    case single
    case multiple
}

public struct ChoiceOption: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let text: String
    public var feedback: String?

    public init(id: String, text: String, feedback: String? = nil) {
        self.id = id
        self.text = text
        self.feedback = feedback
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, feedback
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        feedback = try container.decodeIfPresent(String.self, forKey: .feedback)
    }
}

public enum ChoiceErrorTag {
    public static let common: [String] = ["概念混淆", "漏看条件", "计算失误", "排除正确项", "记忆不牢"]
}

public struct ChoicePracticeAttempt: Codable, Equatable, Hashable, Sendable {
    public let selected: [String]
    public let correct: Bool
    public let at: Double
    public var errorTag: String?

    public init(selected: [String], correct: Bool, at: Double, errorTag: String? = nil) {
        self.selected = selected
        self.correct = correct
        self.at = at
        self.errorTag = errorTag
    }

    public var date: Date {
        Date(timeIntervalSince1970: at >= 100_000_000_000 ? at / 1000 : at)
    }
}

public struct ChoicePracticeRecord: Codable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let question: String
    public let answer: String
    public let correct: [String]
    public var attempts: [ChoicePracticeAttempt]
    public var options: [ChoiceOption]?
    public var explanation: String?
    public var concept: String?
    public var kind: ChoicePracticeKind?

    public init(id: String, label: String, question: String, answer: String, correct: [String], attempts: [ChoicePracticeAttempt],
                options: [ChoiceOption]? = nil, explanation: String? = nil, concept: String? = nil, kind: ChoicePracticeKind? = nil) {
        self.id = id
        self.label = label
        self.question = question
        self.answer = answer
        self.correct = correct
        self.attempts = attempts
        self.options = options
        self.explanation = explanation
        self.concept = concept
        self.kind = kind
    }
}


public struct ChoicePracticeComparison: Equatable, Sendable {
    public let improved: Bool?
    public let text: String

    public init(improved: Bool?, text: String) {
        self.improved = improved
        self.text = text
    }
}

public struct ChoicePracticeHistory: Codable, Equatable, Sendable {
    public var correct: [String]
    public var attempts: [ChoicePracticeAttempt]
    public var lastDiscussedAt: Double?
    public var options: [ChoiceOption]?
    public var explanation: String?
    public var concept: String?
    public var kind: ChoicePracticeKind?
    public var latest: ChoicePracticeAttempt? { attempts.last }
    public var previous: ChoicePracticeAttempt? { attempts.count > 1 ? attempts[attempts.count - 2] : nil }

    public init(correct: [String], attempts: [ChoicePracticeAttempt], lastDiscussedAt: Double? = nil,
                options: [ChoiceOption]? = nil, explanation: String? = nil, concept: String? = nil, kind: ChoicePracticeKind? = nil) {
        self.correct = correct
        self.attempts = attempts
        self.lastDiscussedAt = lastDiscussedAt
        self.options = options
        self.explanation = explanation
        self.concept = concept
        self.kind = kind
    }

    public var comparison: ChoicePracticeComparison? {
        guard let previous, let latest else { return nil }
        if !previous.correct && latest.correct {
            return .init(improved: true, text: "较上次进步：由错误变为正确")
        }
        if previous.correct && !latest.correct {
            return .init(improved: false, text: "较上次退步：由正确变为错误")
        }
        if previous.correct && latest.correct {
            return .init(improved: nil, text: "较上次保持正确")
        }
        let previousWrong = previous.selected.filter { !correct.contains($0) }.count
        let latestWrong = latest.selected.filter { !correct.contains($0) }.count
        if latestWrong < previousWrong {
            return .init(improved: true, text: "较上次进步：误选减少 \(previousWrong - latestWrong) 个")
        }
        if latestWrong > previousWrong {
            return .init(improved: false, text: "较上次退步：误选增加 \(latestWrong - previousWrong) 个")
        }
        let previousMissing = correct.filter { !previous.selected.contains($0) }.count
        let latestMissing = correct.filter { !latest.selected.contains($0) }.count
        if latestMissing < previousMissing {
            return .init(improved: true, text: "较上次进步：漏选减少 \(previousMissing - latestMissing) 个")
        }
        if latestMissing > previousMissing {
            return .init(improved: false, text: "较上次退步：漏选增加 \(latestMissing - previousMissing) 个")
        }
        return .init(improved: nil, text: "较上次仍为错误")
    }
}
