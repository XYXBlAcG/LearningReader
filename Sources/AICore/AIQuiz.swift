import Foundation

public struct AIQuiz: Codable, Equatable, Sendable {
    public struct Question: Codable, Equatable, Sendable {
        public let stem: String
        public let options: [String]
        public let correct: [Int]
        public let explanation: String

        fileprivate var isValid: Bool {
            !stem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && stem.count <= 4000
            && (2...6).contains(options.count)
            && options.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 1200 }
            && Set(options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }).count == options.count
            && !correct.isEmpty && Set(correct).count == correct.count && correct.allSatisfy(options.indices.contains)
            && !explanation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && explanation.count <= 4000
        }
    }

    public let questions: [Question]
    public static let fence = "```zhixu-quiz"

    public static func parse(_ text: String, complete: Bool) -> (body: String, quiz: AIQuiz?, invalid: Bool) {
        guard text.contains(fence) || (!complete && text.contains("```z")) else { return (text, nil, false) }
        let lines = text.components(separatedBy: .newlines)
        var prose: [String] = []
        var drafts: [String] = []
        var draft: [String]?
        for (index, line) in lines.enumerated() {
            let marker = line.trimmingCharacters(in: .whitespaces)
            if let current = draft {
                if marker == "```" {
                    drafts.append(current.joined(separator: "\n"))
                    draft = nil
                } else {
                    draft?.append(line)
                }
            } else if marker == fence {
                draft = []
            } else if !complete && index == lines.count - 1 && marker.hasPrefix("```z") && fence.hasPrefix(marker) {
                continue
            } else {
                prose.append(line)
            }
        }
        let body = prose.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard complete, draft != nil || !drafts.isEmpty else { return (body, nil, false) }
        guard draft == nil, drafts.count == 1,
              let quiz = try? JSONDecoder().decode(Self.self, from: Data(drafts[0].utf8)),
              (1...10).contains(quiz.questions.count), quiz.questions.allSatisfy(\.isValid)
        else { return (body, nil, true) }
        return (body, quiz, false)

    }
}
