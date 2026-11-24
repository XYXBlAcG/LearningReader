import Foundation

public struct WeeklyPracticeTask: Codable, Equatable, Sendable {
    public let id: UUID
    public var courseID: String
    public var timeZoneID: String
    public var count: Int
    public var enabled: Bool

    public init(courseID: String, timeZoneID: String, count: Int = 5, enabled: Bool = true) {
        id = UUID()
        self.courseID = courseID
        self.timeZoneID = timeZoneID
        self.count = count
        self.enabled = enabled
    }

    public func period(at date: Date, automatic: Bool) -> String? {
        guard (!automatic || enabled), let zone = TimeZone(identifier: timeZoneID) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let daysSinceSunday = calendar.component(.weekday, from: date) - 1
        guard (!automatic || daysSinceSunday == 0),
              let sunday = calendar.date(byAdding: .day, value: -daysSinceSunday, to: date) else { return nil }
        let parts = calendar.dateComponents([.year, .month, .day], from: sunday)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

public struct WeeklyPracticeQuestion: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let question: String
    public let answer: String
    public let reason: String
    public let source: QuestionAssessmentReference?
    public let evidenceIDs: [UUID]
    public let generated: Bool

    public init(title: String, question: String, answer: String, reason: String, source: QuestionAssessmentReference?,
                evidenceIDs: [UUID] = [], generated: Bool = false) {
        id = UUID()
        self.title = title
        self.question = question
        self.answer = answer
        self.reason = reason
        self.source = source
        self.evidenceIDs = evidenceIDs
        self.generated = generated
    }
}

public struct WeeklyPracticeRun: Codable, Equatable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable { case preparing, waitingForNetwork, retry, ready }
    public enum Mode: String, Codable, Sendable { case course, personalized }
    public let id: UUID
    public let taskID: UUID
    public let courseID: String
    public let period: String
    public var state: State
    public var mode: Mode?
    public var issue: String?
    public var questions: [WeeklyPracticeQuestion]
}

public final class WeeklyPracticeStore {
    private struct Archive: Codable {
        var task: WeeklyPracticeTask?
        var runs: [WeeklyPracticeRun] = []
    }
    private var archive: Archive
    private let url: URL
    public var task: WeeklyPracticeTask? { archive.task }
    public var runs: [WeeklyPracticeRun] { archive.runs }

    public init(url: URL) throws {
        self.url = url
        archive = FileManager.default.fileExists(atPath: url.path)
            ? try JSONDecoder().decode(Archive.self, from: Data(contentsOf: url)) : Archive()
        if archive.runs.contains(where: { $0.state == .preparing }) {
            var updated = archive
            for index in updated.runs.indices where updated.runs[index].state == .preparing {
                updated.runs[index].state = .retry
                updated.runs[index].issue = "上次出卷已中断，可继续准备本期试卷。"
            }
            try save(updated)
        }
    }

    public func configure(_ task: WeeklyPracticeTask) throws {
        guard !task.courseID.isEmpty, (3...10).contains(task.count), TimeZone(identifier: task.timeZoneID) != nil else {
            throw CocoaError(.fileWriteUnknown)
        }
        var updated = archive
        updated.task = task
        try save(updated)
    }

    public func begin(period: String, automatic: Bool) throws -> WeeklyPracticeRun? {
        guard let task, (!automatic || task.enabled), !archive.runs.contains(where: { $0.state == .preparing }) else { return nil }
        var updated = archive
        if let index = updated.runs.firstIndex(where: { $0.taskID == task.id && $0.period == period }) {
            let state = updated.runs[index].state
            guard state == .waitingForNetwork || (!automatic && state == .retry) else { return nil }
            updated.runs[index].state = .preparing
            updated.runs[index].issue = nil
            try save(updated)
            return updated.runs[index]
        }
        let run = WeeklyPracticeRun(id: UUID(), taskID: task.id, courseID: task.courseID, period: period, state: .preparing, mode: nil, issue: nil, questions: [])
        updated.runs.insert(run, at: 0)
        try save(updated)
        return run
    }

    public func interrupt(_ id: UUID, issue: String, waitingForNetwork: Bool = false) throws {
        guard let index = archive.runs.firstIndex(where: { $0.id == id && $0.state == .preparing }) else { return }
        var updated = archive
        updated.runs[index].state = waitingForNetwork ? .waitingForNetwork : .retry
        updated.runs[index].issue = issue
        try save(updated)
    }

    public func saveDraft(_ id: UUID, questions: [WeeklyPracticeQuestion]) throws {
        guard let index = archive.runs.firstIndex(where: { $0.id == id && $0.state == .preparing }) else { return }
        var updated = archive
        updated.runs[index].questions = questions
        try save(updated)
    }

    public func finish(_ id: UUID, questions: [WeeklyPracticeQuestion], mode: WeeklyPracticeRun.Mode) throws {
        guard let index = archive.runs.firstIndex(where: { $0.id == id && $0.state == .preparing }),
              !questions.isEmpty, questions.allSatisfy({ !$0.question.isEmpty }) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var updated = archive
        updated.runs[index].state = .ready
        updated.runs[index].mode = mode
        updated.runs[index].issue = nil
        updated.runs[index].questions = questions
        try save(updated)
    }

    private func save(_ updated: Archive) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(updated).write(to: url, options: .atomic)
        archive = updated
    }
}
