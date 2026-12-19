import Foundation

public enum WeeklyPracticeFocus: String, Codable, Sendable {
    case strengthen, transfer, synthesis

    public var title: String {
        switch self {
        case .strengthen: "核心方法"
        case .transfer: "条件迁移"
        case .synthesis: "综合应用"
        }
    }
}

public struct WeeklyPracticeVariant: Codable, Sendable {
    public let slotID: UUID
    public let skill: String
    public let change: String
    public let question: String
    public let answer: String
    public let check: String
    public let type: StudySchedule.MathQuestionKind?
    public let options: [String]?
    public let correct: [String]?

    public init(slotID: UUID, skill: String, change: String, question: String, answer: String, check: String,
                type: StudySchedule.MathQuestionKind? = nil, options: [String]? = nil, correct: [String]? = nil) {
        self.slotID = slotID
        self.skill = skill
        self.change = change
        self.question = question
        self.answer = answer
        self.check = check
        self.type = type
        self.options = options
        self.correct = correct
    }
}

public struct WeeklyPracticePlan: Codable, Equatable, Sendable {
    public struct Slot: Identifiable, Codable, Equatable, Sendable {
        public let id: UUID
        public let focus: WeeklyPracticeFocus
        public let basis: WeeklyPracticeQuestion
        public let related: WeeklyPracticeQuestion?
        public let mathKind: StudySchedule.MathQuestionKind?

        public init(id: UUID, focus: WeeklyPracticeFocus, basis: WeeklyPracticeQuestion,
                    related: WeeklyPracticeQuestion?, mathKind: StudySchedule.MathQuestionKind? = nil) {
            self.id = id
            self.focus = focus
            self.basis = basis
            self.related = related
            self.mathKind = mathKind
        }
    }

    public let slots: [Slot]

    public init(count: Int, bases: [WeeklyPracticeQuestion]) throws {
        try self.init(count: count, bases: bases, mathKinds: nil)
    }

    public init(count: Int, bases: [WeeklyPracticeQuestion], mathKinds: [StudySchedule.MathQuestionKind]?) throws {
        guard (1...10).contains(count), !bases.isEmpty, bases.allSatisfy({ !$0.generated }) else {
            throw WeeklyPracticePlanError.missingBasis
        }
        let orderedKinds: [StudySchedule.MathQuestionKind]?
        if let mathKinds, !mathKinds.isEmpty {
            guard mathKinds.count == count else { throw WeeklyPracticePlanError.missingBasis }
            let order = Dictionary(uniqueKeysWithValues: StudySchedule.MathQuestionKind.allCases.enumerated().map { ($1, $0) })
            orderedKinds = mathKinds.sorted { (order[$0] ?? 0) < (order[$1] ?? 0) }
        } else {
            orderedKinds = nil
        }
        let preferred = bases.filter { !$0.evidenceIDs.isEmpty }
        slots = (0..<count).map { index in
            let pool = index < count / 2 && !preferred.isEmpty ? preferred : bases
            let basis = pool[index % pool.count]
            let related = index == count - 1 && count >= 5 ? bases.first {
                $0.source?.source.path != basis.source?.source.path && $0.question != basis.question
            } : nil
            let focus: WeeklyPracticeFocus = index < count / 2 ? .strengthen : (related == nil ? .transfer : .synthesis)
            return Slot(id: UUID(), focus: focus, basis: basis, related: related, mathKind: orderedKinds?[index])
        }
    }

    public func remaining(after questions: [WeeklyPracticeQuestion]) -> [Slot] {
        let completed = Set(questions.compactMap { $0.variant?.slotID })
        return slots.filter { !completed.contains($0.id) }
    }

    public struct BatchResult: Sendable {
        public let accepted: [WeeklyPracticeQuestion]
        public let issue: String?
    }

    public func checkBatch(_ variants: [WeeklyPracticeVariant], requested: [Slot], excluding prior: [String]) -> BatchResult {
        var accepted: [WeeklyPracticeQuestion] = []
        var diagnoses: [String] = []
        let relevant = Dictionary(grouping: variants, by: \.slotID)
        for slot in requested {
            guard let responses = relevant[slot.id], responses.count == 1, let variant = responses.first else {
                diagnoses.append("\(slot.id.uuidString)：必须恰好返回一道题")
                continue
            }
            do { accepted.append(try accept(variant, excluding: prior + accepted.map(\.question))) }
            catch { diagnoses.append("\(slot.id.uuidString)：" + error.localizedDescription) }
        }
        return BatchResult(accepted: accepted, issue: diagnoses.isEmpty ? nil : diagnoses.joined(separator: "；"))
    }

    public func accept(_ response: WeeklyPracticeVariant, excluding priorQuestions: [String]) throws -> WeeklyPracticeQuestion {
        guard let slot = slots.first(where: { $0.id == response.slotID }) else {
            throw WeeklyPracticePlanError.invalidVariant
        }
        // 旧任务（slot.mathKind 为 nil）要求旧响应（type 为 nil）；指定题型时强制返回匹配题型。
        guard response.type == slot.mathKind else {
            throw WeeklyPracticePlanError.invalidVariant
        }
        let trim = CharacterSet.whitespacesAndNewlines
        let question = response.question.trimmingCharacters(in: trim)
        let answer = response.answer.trimmingCharacters(in: trim)
        let skill = response.skill.trimmingCharacters(in: trim)
        let change = response.change.trimmingCharacters(in: trim)
        let check = response.check.trimmingCharacters(in: trim)
        let choices = try Self.normalizedChoices(for: slot.mathKind, response: response)
        guard !question.isEmpty, question.count <= 10_000, !answer.isEmpty, answer.count <= 24_000,
              !skill.isEmpty, skill.count <= 120, !change.isEmpty, change.count <= 300,
              !check.isEmpty, check.count <= 2_000,
              question.range(of: #"如[上前下]图|见[上前下]图|沿用原题|与原题相同|参考上文|第[一二三四五六七八九十0-9]+题的结果|!\[|\]\(|<img|<iframe"#, options: .regularExpression) == nil,
              [question, answer, check].allSatisfy(Self.balancedMath),
              (choices?.options ?? []).allSatisfy(Self.balancedMath) else {
            throw WeeklyPracticePlanError.invalidVariant
        }
        let bases = slots.flatMap { [$0.basis.question, $0.related?.question].compactMap { $0 } }
        let signature = Self.signature(question)
        guard !signature.isEmpty,
              !(bases + priorQuestions).contains(where: { Self.matches(signature, Self.signature($0)) }) else {
            throw WeeklyPracticePlanError.duplicate
        }
        return WeeklyPracticeQuestion(title: skill, question: question, answer: answer + "\n\n**检验**\n\n" + check,
            reason: slot.basis.reason, source: slot.basis.source,
            evidenceIDs: slot.basis.evidenceIDs, generated: true,
            variant: .init(slotID: slot.id, focus: slot.focus, change: change, relatedSource: slot.related?.source),
            target: slot.basis.target, mathKind: slot.mathKind,
            options: choices?.options, correct: choices?.correct)
    }

    private struct ChoicePayload {
        let options: [String]
        let correct: [String]
    }

    private static func normalizedChoices(for kind: StudySchedule.MathQuestionKind?,
                                          response: WeeklyPracticeVariant) throws -> ChoicePayload? {
        guard let kind, kind == .singleChoice || kind == .multipleChoice else { return nil }
        guard let rawOptions = response.options, let rawCorrect = response.correct else {
            throw WeeklyPracticePlanError.invalidVariant
        }
        let options = rawOptions.map(normalizeOption)
        guard (4...8).contains(options.count),
              options.allSatisfy({ !$0.isEmpty && $0.count <= 600 }),
              Set(options).count == options.count else {
            throw WeeklyPracticePlanError.invalidVariant
        }
        let labels = (0..<options.count).map(WeeklyPracticeQuestion.optionLabel)
        let correct = rawCorrect.map(normalizeLabel)
        guard !correct.isEmpty,
              Set(correct).count == correct.count,
              correct.allSatisfy({ labels.contains($0) }) else {
            throw WeeklyPracticePlanError.invalidVariant
        }
        let ordered = correct.sorted { (labels.firstIndex(of: $0) ?? 0) < (labels.firstIndex(of: $1) ?? 0) }
        if kind == .singleChoice {
            guard ordered.count == 1 else { throw WeeklyPracticePlanError.invalidVariant }
        } else {
            guard (2...options.count).contains(ordered.count) else { throw WeeklyPracticePlanError.invalidVariant }
        }
        return ChoicePayload(options: options, correct: ordered)
    }

    private static func normalizeOption(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = text.range(of: #"^(?:[（(]\s*[A-Ha-h]\s*[)）]|[A-Ha-h]\s*[.．、:：)）])\s*"#, options: .regularExpression) {
            text.removeSubrange(range)
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    private static func normalizeLabel(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let letters = text.filter { $0.isASCII && $0.isLetter }
        return letters.count == 1 ? String(letters) : text
    }

    private static func balancedMath(_ text: String) -> Bool {
        let moneyEscaped = text.replacingOccurrences(of: #"\\\$"#, with: "", options: .regularExpression)
        let blocks = moneyEscaped.components(separatedBy: "$$")
        return blocks.count.isMultiple(of: 2) == false
            && blocks.allSatisfy { $0.filter { $0 == "$" }.count.isMultiple(of: 2) }
    }

    static func signature(_ stem: String) -> String {
        stem.precomposedStringWithCompatibilityMapping.lowercased()
            .replacingOccurrences(of: #"\d+(?:[.．]\d+)?"#, with: "0", options: .regularExpression)
            .replacingOccurrences(of: #"[^\p{L}\p{N}+*/=<>^√≤≥−-]"#, with: "", options: .regularExpression)
    }

    private static func matches(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == rhs { return true }
        guard min(lhs.count, rhs.count) >= 20 else { return false }
        func grams(_ text: String) -> Set<String> {
            let characters = Array(text)
            return Set((0...(characters.count - 5)).map { String(characters[$0..<($0 + 5)]) })
        }
        let left = grams(lhs), right = grams(rhs)
        return Double(left.intersection(right).count) / Double(left.union(right).count) >= 0.78
    }
}

public enum WeeklyPracticePlanError: LocalizedError {
    case missingBasis, invalidVariant, duplicate, incomplete, timeout

    public var errorDescription: String? {
        switch self {
        case .missingBasis: "这个课程暂时没有适合作为命题依据的题目。"
        case .invalidVariant: "生成结果缺少可独立完成的题面、解答或检验步骤。"
        case .duplicate: "生成题目与来源题或已有变式太接近。"
        case .incomplete: "本期题目尚未全部生成。"
        case .timeout: "本次出题等待超时，已记录并跳过这一批。"
        }
    }
}
