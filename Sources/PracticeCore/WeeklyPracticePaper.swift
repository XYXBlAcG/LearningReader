import Foundation

struct LegacyWeeklyPracticeTask: Codable {
    struct Timing: Codable {
        let weekday: Int
        let hour: Int
        let minute: Int
    }

    let id: UUID
    let courseID: String
    let timeZoneID: String
    let count: Int
    let enabled: Bool
    let firstWeek: String?
    let reminder: Bool?
    let schedule: Timing?
}

public struct WeeklyPracticeQuestion: Codable, Equatable, Identifiable, Sendable {
    public struct VariantInfo: Codable, Equatable, Sendable {
        public let slotID: UUID
        public let focus: WeeklyPracticeFocus
        public let change: String
        public let relatedSource: QuestionAssessmentReference?
    }

    public let id: UUID
    public let title: String
    public let question: String
    public let answer: String
    public let reason: String
    public let source: QuestionAssessmentReference?
    public let evidenceIDs: [UUID]
    public let generated: Bool
    public let variant: VariantInfo?

    public init(title: String, question: String, answer: String, reason: String, source: QuestionAssessmentReference?,
                evidenceIDs: [UUID] = [], generated: Bool = false, variant: VariantInfo? = nil) {
        id = UUID()
        self.title = title
        self.question = question
        self.answer = answer
        self.reason = reason
        self.source = source
        self.evidenceIDs = evidenceIDs
        self.generated = generated
        self.variant = variant
    }
}

public struct WeeklyPracticeRun: Codable, Equatable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable { case preparing, waitingForNetwork, retry, ready, skipped }
    public enum Mode: String, Codable, Sendable { case course, personalized, variants }
    public let id: UUID
    public let taskID: UUID
    public let courseID: String
    public let period: String
    public var state: State
    public var mode: Mode?
    public var issue: String?
    public var questions: [WeeklyPracticeQuestion]
    public var plan: WeeklyPracticePlan?
    public var schedule: StudySchedule?
    public var completedAt: Date?
    public var dismissedAt: Date?
    var scheduledDay: String?

    public var kind: StudySchedule.Kind { schedule?.kind ?? .mathPaper }
    public var day: String { scheduledDay ?? period }

    public var visibleQuestions: [WeeklyPracticeQuestion] {
        state == .ready || plan != nil ? questions : []
    }

    public var isLegacy: Bool { state == .ready && !kind.isEnglish && mode != .variants }
}

public final class WeeklyPracticeStore {
    private struct Archive: Codable {
        var task: LegacyWeeklyPracticeTask?
        var schedules: [StudySchedule]?
        var runs: [WeeklyPracticeRun] = []
    }
    private var archive: Archive
    private let url: URL
    public var schedules: [StudySchedule] { archive.schedules ?? [] }
    public var runs: [WeeklyPracticeRun] { archive.runs }

    public init(url: URL) throws {
        self.url = url
        archive = FileManager.default.fileExists(atPath: url.path)
            ? try JSONDecoder().decode(Archive.self, from: Data(contentsOf: url)) : Archive()
        var updated = archive
        var changed = false
        if updated.schedules == nil, let legacy = updated.task {
            let schedule = StudySchedule(legacy: legacy)
            updated.schedules = [schedule]
            updated.task = nil
            for index in updated.runs.indices where updated.runs[index].taskID == schedule.id {
                updated.runs[index].scheduledDay = schedule.legacyDay(updated.runs[index].period)
                updated.runs[index].schedule = schedule
            }
            changed = true
        }
        for index in updated.runs.indices where updated.runs[index].state == .preparing {
            updated.runs[index].state = .retry
            updated.runs[index].issue = "上次生成已暂停，可从断点继续。"
            changed = true
        }
        if changed { try save(updated) }
    }

    public func configure(_ schedule: StudySchedule) throws {
        guard schedule.isValid else { throw CocoaError(.fileWriteUnknown) }
        var updated = archive
        var entries = schedules
        if let index = entries.firstIndex(where: { $0.id == schedule.id }) { entries[index] = schedule }
        else { entries.append(schedule) }
        updated.schedules = entries
        try save(updated)
    }

    public func begin(schedule: StudySchedule, day: String, automatic: Bool, replacingLegacy: Bool = false) throws -> WeeklyPracticeRun? {
        guard schedules.contains(schedule), (!automatic || schedule.enabled),
              !archive.runs.contains(where: {
                  $0.taskID == schedule.id && (($0.day == day && !(!automatic && replacingLegacy && $0.isLegacy)) ||
                                              ($0.day > day && automatic))
              }) else { return nil }
        let run = WeeklyPracticeRun(id: UUID(), taskID: schedule.id, courseID: schedule.courseID, period: day,
                                    state: .preparing, mode: nil, issue: nil, questions: [], schedule: schedule)
        var updated = archive
        updated.runs.insert(run, at: 0)
        try save(updated)
        return run
    }

    public func resume(_ id: UUID) throws -> WeeklyPracticeRun? {
        guard let index = archive.runs.firstIndex(where: { $0.id == id }),
              [.retry, .waitingForNetwork].contains(archive.runs[index].state) else { return nil }
        var updated = archive
        updated.runs[index].state = .preparing
        updated.runs[index].issue = nil
        try save(updated)
        return updated.runs[index]
    }

    @discardableResult
    public func skip(schedule: StudySchedule, day: String) throws -> Bool {
        guard schedules.contains(schedule) else { return false }
        var updated = archive
        if let index = updated.runs.firstIndex(where: { $0.taskID == schedule.id && $0.day == day }) {
            guard [.retry, .waitingForNetwork].contains(updated.runs[index].state) else { return false }
            updated.runs[index].state = .skipped
            updated.runs[index].issue = nil
        } else {
            updated.runs.insert(.init(id: UUID(), taskID: schedule.id, courseID: schedule.courseID, period: day, state: .skipped,
                                      mode: nil, issue: nil, questions: [], schedule: schedule), at: 0)
        }
        try save(updated)
        return true
    }

    public func dismiss(_ id: UUID, at date: Date = .now) throws {
        guard let index = archive.runs.firstIndex(where: { $0.id == id && $0.state == .ready }) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var updated = archive
        updated.runs[index].dismissedAt = date
        if updated.runs[index].completedAt == nil { updated.runs[index].completedAt = date }
        try save(updated)
    }

    public func finishEnglish(_ id: UUID, at date: Date = .now) throws {
        guard let index = archive.runs.firstIndex(where: { $0.id == id && $0.state == .preparing && $0.kind.isEnglish }) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var updated = archive
        updated.runs[index].state = .ready
        updated.runs[index].issue = nil
        updated.runs[index].completedAt = date
        try save(updated)
    }

    public func interrupt(_ id: UUID, issue: String, waitingForNetwork: Bool = false) throws {
        guard let index = archive.runs.firstIndex(where: { $0.id == id && $0.state == .preparing }) else { return }
        var updated = archive
        updated.runs[index].state = waitingForNetwork ? .waitingForNetwork : .retry
        updated.runs[index].issue = issue
        try save(updated)
    }

    public func savePlan(_ id: UUID, plan: WeeklyPracticePlan) throws {
        guard let index = archive.runs.firstIndex(where: { $0.id == id && $0.state == .preparing && $0.plan == nil }) else {
            throw WeeklyPracticePlanError.incomplete
        }
        var updated = archive
        updated.runs[index].plan = plan
        updated.runs[index].questions = []
        try save(updated)
    }

    public func append(_ id: UUID, questions: [WeeklyPracticeQuestion]) throws {
        guard let index = archive.runs.firstIndex(where: { $0.id == id && $0.state == .preparing }),
              let plan = archive.runs[index].plan else { throw WeeklyPracticePlanError.incomplete }
        let current = archive.runs[index].questions
        let available = Set(plan.remaining(after: current).map(\.id))
        let incoming = questions.compactMap { $0.variant?.slotID }
        let signatures = (current + questions).map { WeeklyPracticePlan.signature($0.question) }
        guard !questions.isEmpty, questions.allSatisfy(\.generated),
              incoming.count == questions.count, Set(incoming).count == incoming.count,
              Set(incoming).isSubset(of: available), Set(signatures).count == signatures.count else {
            throw WeeklyPracticePlanError.invalidVariant
        }
        let bySlot = Dictionary(uniqueKeysWithValues: (current + questions).compactMap { item in
            item.variant.map { ($0.slotID, item) }
        })
        var updated = archive
        updated.runs[index].questions = plan.slots.compactMap { bySlot[$0.id] }
        try save(updated)
    }

    public func finish(_ id: UUID, at date: Date = .now) throws {
        guard let index = archive.runs.firstIndex(where: { $0.id == id && $0.state == .preparing }),
              let plan = archive.runs[index].plan, plan.remaining(after: archive.runs[index].questions).isEmpty else {
            throw WeeklyPracticePlanError.incomplete
        }
        var updated = archive
        updated.runs[index].state = .ready
        updated.runs[index].mode = .variants
        updated.runs[index].issue = nil
        updated.runs[index].completedAt = date
        try save(updated)
    }

    private func save(_ updated: Archive) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(updated).write(to: url, options: .atomic)
        archive = updated
    }
}
