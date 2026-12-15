import Foundation

public struct ReviewEvidence: Codable, Equatable, Sendable {
    public var firstStepIndependent: Bool?
    public var hintLevel: Int?
    public var resultCorrect: Bool?
    public var proofComplete: Bool?
    public var minutes: Double?
    public var error: String?
    public var answerRevealed: Bool?

    public init(firstStepIndependent: Bool? = nil, hintLevel: Int? = nil, resultCorrect: Bool? = nil, proofComplete: Bool? = nil, minutes: Double? = nil, error: String? = nil, answerRevealed: Bool? = nil) {
        self.firstStepIndependent = firstStepIndependent
        self.hintLevel = hintLevel
        self.resultCorrect = resultCorrect
        self.proofComplete = proofComplete
        self.minutes = minutes
        self.error = error
        self.answerRevealed = answerRevealed
    }

    public func validate() throws {
        guard hintLevel.map({ (0...4).contains($0) }) ?? true,
              minutes.map({ $0 >= 0 && $0.isFinite }) ?? true else { throw CocoaError(.fileReadCorruptFile) }
    }
}

public struct ReviewSession: Codable, Equatable, Sendable {
    public let ids: [UUID]
    public var position = 0
    public var revealed = false
    public var choiceMeaning: String?
    public var lastGraded: UUID?
    public var evidence: ReviewEvidence?
    public var passes: Int?
    public var pass: Int?
    public var grades: [String: [Int]]?
    public var reached: Int?
    public var queue: [UUID]?
    public var mastery: [String: Int]?
    public var attempts: [String: Int]?
    public var required: [String: Int]?
    public var history: [UUID]?
    public var reviewing: UUID?
    public var reviewingCursor: Int?

    public init(ids: [UUID], passes: Int = 1) {
        self.ids = ids
        self.passes = passes > 1 ? passes : nil
        self.pass = passes > 1 ? 1 : nil
    }

    public var queueMode: Bool { queue != nil }
    public var requiredCorrect: Int { max(1, passes ?? 1) }
    public func requiredAttempts(for id: UUID) -> Int { required?[id.uuidString] ?? requiredCorrect }
    public var masteredCount: Int { ids.count - (queue?.count ?? ids.count) }
    public var remainingCount: Int { queue?.count ?? ids.count }
    public var completed: Bool { queueMode ? (queue?.isEmpty ?? true) : current == nil }
    public var current: UUID? {
        if let reviewing { return reviewing }
        if let queue { return queue.first }
        return ids.indices.contains(position) ? ids[position] : nil
    }
    public var totalPasses: Int { max(1, passes ?? 1) }
    public var currentPass: Int { min(max(1, pass ?? 1), totalPasses) }
    public var totalSteps: Int { queueMode ? ids.count : ids.count * totalPasses }
    public var step: Int {
        if queueMode { return masteredCount }
        return completed ? totalSteps : (currentPass - 1) * ids.count + position
    }
    public var isReviewingPrevious: Bool {
        if queueMode { return reviewing != nil }
        return !completed && step < (reached ?? 0)
    }

    public func streak(for id: UUID) -> Int { mastery?[id.uuidString] ?? 0 }
    public func attemptCount(for id: UUID) -> Int { attempts?[id.uuidString] ?? 0 }
    public func remainingPasses(for id: UUID) -> Int { max(0, requiredAttempts(for: id) - attemptCount(for: id)) }

    mutating func prepareQueue(requiredCorrect: Int) {
        guard queue == nil else { return }
        queue = ids
        mastery = [:]
        attempts = [:]
        required = [:]
        history = ids.first.map { [$0] } ?? []
        passes = requiredCorrect
        pass = nil
        position = 0
        reviewing = nil
        reviewingCursor = nil
    }

    mutating func recordAttempt(id: UUID, grade: Int) -> Bool {
        let key = id.uuidString
        let count = (attempts?[key] ?? 0) + 1
        attempts?[key] = count
        var target = required?[key] ?? (grade == 3 ? 1 : grade == 2 ? 2 : 3)
        var streakValue = mastery?[key] ?? 0
        if grade == 3 {
            streakValue += 1
        } else {
            streakValue = 0
            if count >= target { target = count + 1 }
        }
        required?[key] = target
        mastery?[key] = streakValue
        var values = grades ?? [:]
        values[key, default: []].append(grade)
        grades = values
        let mastered = grade == 3 && count >= target
        if mastered {
            queue?.removeAll { $0 == id }
        } else if let index = queue?.firstIndex(of: id) {
            queue?.remove(at: index)
            queue?.append(id)
        }
        reviewing = nil
        reviewingCursor = nil
        revealed = false
        choiceMeaning = nil
        appendCurrentToHistory()
        return mastered
    }

    mutating func removeLastAttempt(id: UUID) {
        let key = id.uuidString
        var values = grades?[key] ?? []
        guard !values.isEmpty else {
            grades?[key] = nil
            attempts?[key] = nil
            required?[key] = nil
            mastery?[key] = nil
            return
        }
        values.removeLast()
        if values.isEmpty {
            grades?[key] = nil
            attempts?[key] = nil
            required?[key] = nil
            mastery?[key] = nil
            return
        }
        var target = 0
        var streakValue = 0
        for (offset, grade) in values.enumerated() {
            let count = offset + 1
            if target == 0 { target = grade == 3 ? 1 : grade == 2 ? 2 : 3 }
            if grade == 3 {
                streakValue += 1
            } else {
                streakValue = 0
                if count >= target { target = count + 1 }
            }
        }
        grades?[key] = values
        attempts?[key] = values.count
        required?[key] = target
        mastery?[key] = streakValue
    }

    mutating func skipCurrent() {
        guard queue?.first != nil else { return }
        queue?.removeFirst()
        reviewing = nil
        reviewingCursor = nil
        revealed = false
        choiceMeaning = nil
        appendCurrentToHistory()
    }

    mutating func appendCurrentToHistory() {
        guard let id = queue?.first else { return }
        var values = history ?? []
        values.append(id)
        if values.count > 40 { values.removeFirst(values.count - 40) }
        history = values
    }

    mutating func moveReviewBack() {
        let values = history ?? []
        guard !values.isEmpty else { return }
        let cursor = reviewingCursor ?? max(0, values.count - 1)
        let target = max(0, cursor - 1)
        reviewingCursor = target
        reviewing = values[target]
    }

    mutating func resumeQueue() {
        reviewing = nil
        reviewingCursor = nil
    }

    mutating func advance() {
        reached = max(reached ?? 0, step + 1)
        evidence = nil
        revealed = false
        choiceMeaning = nil
        if position + 1 < ids.count {
            position += 1
            return
        }
        if currentPass < totalPasses {
            pass = currentPass + 1
            position = 0
            return
        }
        position = ids.count
    }

    mutating func move(toStep target: Int) {
        let clamped = min(max(0, target), max(0, totalSteps - 1))
        if totalPasses > 1 { pass = clamped / max(1, ids.count) + 1 }
        position = clamped % max(1, ids.count)
        revealed = true
    }

    public func shouldUseReverseRecall(for id: UUID) -> Bool {
        guard queueMode, attemptCount(for: id) > 0,
              attemptCount(for: id) + 1 >= requiredAttempts(for: id) else { return false }
        return (grades?[id.uuidString] ?? []).contains { $0 < 3 }
    }

    func derivedGrade(for id: UUID) -> Int {
        let values = grades?[id.uuidString] ?? []
        if values.contains(1) { return 1 }
        if values.contains(2) { return 2 }
        return 3
    }
}

extension ReviewSession {
    func restricted(to include: (UUID) -> Bool) -> ReviewSession? {
        let visible = ids.filter(include)
        guard !visible.isEmpty else { return nil }
        var result = ReviewSession(ids: visible)
        result.position = ids.prefix(position).filter(include).count
        result.lastGraded = lastGraded.flatMap { include($0) ? $0 : nil }
        if current == result.current {
            result.revealed = revealed
            result.evidence = evidence
        }
        return result
    }
}
