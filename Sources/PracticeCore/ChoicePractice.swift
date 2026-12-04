public struct ChoicePracticeAttempt: Codable, Equatable, Hashable, Sendable {
    public let selected: [String]
    public let correct: Bool
    public let at: Double

    public init(selected: [String], correct: Bool, at: Double) {
        self.selected = selected
        self.correct = correct
        self.at = at
    }
}

public struct ChoicePracticeRecord: Codable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let question: String
    public let answer: String
    public let correct: [String]
    public var attempts: [ChoicePracticeAttempt]

    public init(id: String, label: String, question: String, answer: String, correct: [String], attempts: [ChoicePracticeAttempt]) {
        self.id = id
        self.label = label
        self.question = question
        self.answer = answer
        self.correct = correct
        self.attempts = attempts
    }
}


public struct ChoicePracticeHistory: Codable, Equatable, Sendable {
    public var correct: [String]
    public var attempts: [ChoicePracticeAttempt]
    public var lastDiscussedAt: Double?
    public var latest: ChoicePracticeAttempt? { attempts.last }
}
