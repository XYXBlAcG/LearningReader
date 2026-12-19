import Foundation
import AICore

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

public struct PracticeTarget: Codable, Equatable, Sendable {
    public let obstacle: QuestionAssessment.Obstacle?
    public let firstStep: QuestionAssessment.FirstStep?
    public let hintLevel: Int?
    public let error: String?
    public let reflection: String?
    public let evidenceIDs: [UUID]

    public init(obstacle: QuestionAssessment.Obstacle? = nil, firstStep: QuestionAssessment.FirstStep? = nil,
                hintLevel: Int? = nil, error: String? = nil, reflection: String? = nil,
                evidenceIDs: [UUID] = []) {
        self.obstacle = obstacle
        self.firstStep = firstStep
        self.hintLevel = hintLevel
        self.error = error
        self.reflection = reflection
        self.evidenceIDs = evidenceIDs
    }
}

public struct PracticeFollowUp: Codable, Equatable, Sendable {
    public let id: UUID
    public let source: QuestionAssessmentReference
    public let lineageKey: String
    public let obstacle: QuestionAssessment.Obstacle
    public let error: String?
    public let reflection: String?
    public let hintLevel: Int?
    public let firstStep: QuestionAssessment.FirstStep?
    public let evidenceIDs: [UUID]
    public let originRunID: UUID?
    public let originDay: String
    public let day: String
    public let createdAt: Date
    public let basis: WeeklyPracticeQuestion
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
    public let target: PracticeTarget?
    public let mathKind: StudySchedule.MathQuestionKind?
    public let options: [String]?
    public let correct: [String]?

    public init(title: String, question: String, answer: String, reason: String, source: QuestionAssessmentReference?,
                evidenceIDs: [UUID] = [], generated: Bool = false, variant: VariantInfo? = nil,
                target: PracticeTarget? = nil, mathKind: StudySchedule.MathQuestionKind? = nil,
                options: [String]? = nil, correct: [String]? = nil) {
        id = UUID()
        self.title = title
        self.question = question
        self.answer = answer
        self.reason = reason
        self.source = source
        self.evidenceIDs = evidenceIDs
        self.generated = generated
        self.variant = variant
        self.target = target
        self.mathKind = mathKind
        self.options = options
        self.correct = correct
    }

    public static func optionLabel(_ index: Int) -> String {
        let letters = Array("ABCDEFGH")
        return index >= 0 && index < letters.count ? String(letters[index]) : String(index + 1)
    }

    /// 题面加选项列表，供导出、AI 提问和加入复习等只读取 question 的场景使用。
    public var questionWithOptions: String {
        guard let options, !options.isEmpty else { return question }
        let list = options.enumerated().map { index, option in
            Self.optionLabel(index) + ". " + option
        }.joined(separator: "\n")
        return question + "\n\n" + list
    }

    /// 在答案前标明正确选项，供导出、AI 提问和加入复习等只读取 answer 的场景使用。
    public var answerWithCorrect: String {
        guard let correct, !correct.isEmpty else { return answer }
        let prefix = "正确选项：" + correct.joined(separator: "、")
        return answer.isEmpty ? prefix : prefix + "\n\n" + answer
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
    public var selectedQuestionID: UUID? = nil
    public var revealedQuestionIDs: Set<UUID>? = nil
    public var seenAnswerQuestionIDs: Set<UUID>? = nil
    public var questionedQuestionIDs: Set<UUID>? = nil
    public var focusByQuestion: [UUID: String]? = nil
    public var drafts: [UUID: String]? = nil
    public var followUp: PracticeFollowUp? = nil

    public var kind: StudySchedule.Kind { schedule?.kind ?? .mathPaper }
    public var day: String { scheduledDay ?? period }
    /// completedAt 记录生成完成；用户点“完成”的时间以 dismissedAt 为准。
    public var finishedAt: Date? { dismissedAt ?? completedAt }

    public var visibleQuestions: [WeeklyPracticeQuestion] {
        state == .ready || plan != nil ? questions : []
    }

    public var resumedQuestionID: UUID? {
        let ids = Set(visibleQuestions.map(\.id))
        if let selectedQuestionID, ids.contains(selectedQuestionID) { return selectedQuestionID }
        return visibleQuestions.first?.id
    }

    public var isLegacy: Bool { state == .ready && !kind.isEnglish && mode != .variants }

    public func assessmentReference(for item: WeeklyPracticeQuestion) -> QuestionAssessmentReference? {
        if !item.generated { return item.source }
        let source = StudySource(courseID: courseID, kind: "weeklyPaper",
                                 path: (item.variant == nil ? "周日自习卷 " : "每周自习卷 ") + period,
                                 anchor: item.id.uuidString, courseKey: item.source?.courseKey ?? courseID)
        return .init(source: source, title: item.title, question: item.question,
                     basis: item.source.map(QuestionAssessmentReference.Basis.init))
    }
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
        updated.runs[index].selectedQuestionID = nil
        updated.runs[index].revealedQuestionIDs = nil
        updated.runs[index].seenAnswerQuestionIDs = nil
        updated.runs[index].questionedQuestionIDs = nil
        updated.runs[index].focusByQuestion = nil
        updated.runs[index].drafts = nil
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

    public func beginFollowUp(_ followUp: PracticeFollowUp, schedule: StudySchedule) throws -> WeeklyPracticeRun? {
        guard schedule.kind == .mathPractice, schedule.count == 1,
              !archive.runs.contains(where: { $0.followUp?.lineageKey == followUp.lineageKey && $0.state != .skipped }) else { return nil }
        let run = WeeklyPracticeRun(id: UUID(), taskID: schedule.id, courseID: schedule.courseID, period: followUp.day,
                                    state: .retry, mode: .variants, issue: "等待生成卡点练习",
                                    questions: [followUp.basis], schedule: schedule, followUp: followUp)
        var updated = archive
        updated.runs.insert(run, at: 0)
        try save(updated)
        return run
    }

    public func updateProgress(_ id: UUID, _ edit: (inout WeeklyPracticeRun) -> Void) throws {
        guard let index = archive.runs.firstIndex(where: { $0.id == id }) else { return }
        var updated = archive
        edit(&updated.runs[index])
        guard updated.runs[index] != archive.runs[index] else { return }
        try save(updated)
    }

    private func save(_ updated: Archive) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(updated).write(to: url, options: .atomic)
        archive = updated
    }
}
