import Foundation
import AICore

public struct QuestionAssessmentReference: Codable, Equatable, Identifiable, Sendable {
    public struct Basis: Codable, Equatable, Sendable {
        public let questionKey: String
        public let path: String

        public init(_ original: QuestionAssessmentReference) {
            questionKey = original.questionKey
            path = original.source.path
        }
    }

    public let source: StudySource
    public let title: String
    public let questionDigest: String
    public let basis: Basis?

    public init?(source: StudySource, title: String, question: String, basis: Basis? = nil) {
        guard !source.courseID.isEmpty, !source.kind.isEmpty, !source.path.isEmpty, !source.anchor.isEmpty,
              !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        self.source = source
        self.title = title
        self.basis = basis
        questionDigest = StudySource.hash(question.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public var courseKey: String { source.courseKey.isEmpty ? source.courseID : source.courseKey }

    public var locationKey: String {
        [courseKey, source.kind, source.path, source.anchor].map { "\($0.utf8.count):\($0)" }.joined()
    }

    public var questionKey: String { locationKey + ":" + questionDigest }
    public var id: String { questionKey }
}

public struct QuestionAssessment: Codable, Equatable, Identifiable, Sendable {
    public static let reflectionByteLimit = 32_000
    public enum Mastery: String, Codable, CaseIterable, Sendable {
        case independent, developing, unable
        public var title: String {
            switch self {
            case .independent: "能独立完成"
            case .developing: "部分掌握"
            case .unable: "还不会"
            }
        }
    }

    public enum FirstStep: String, Codable, CaseIterable, Sendable {
        case independent, prompted, stuck
        public var title: String {
            switch self {
            case .independent: "独立想到"
            case .prompted: "需要提示"
            case .stuck: "没找到思路"
            }
        }
    }

    public enum Obstacle: String, Codable, CaseIterable, Sendable {
        case concept, method, reasoning, calculation, verification, other
        public var title: String {
            switch self {
            case .concept: "概念或条件"
            case .method: "选方法"
            case .reasoning: "构造或推导"
            case .calculation: "运算"
            case .verification: "验算或表达"
            case .other: "其他"
            }
        }
    }

    public enum Duration: String, Codable, CaseIterable, Sendable {
        case under5, fiveTo15, fifteenTo30, over30
        public var title: String {
            switch self {
            case .under5: "不足 5 分钟"
            case .fiveTo15: "5–15 分钟"
            case .fifteenTo30: "15–30 分钟"
            case .over30: "超过 30 分钟"
            }
        }
        public var minutes: Double {
            switch self {
            case .under5: 3
            case .fiveTo15: 10
            case .fifteenTo30: 22
            case .over30: 35
            }
        }
    }

    public let id: UUID
    public var reference: QuestionAssessmentReference
    public var date: Date
    public var updatedAt: Date
    public var mastery: Mastery
    public var firstStep: FirstStep?
    public var obstacle: Obstacle?
    public var duration: Duration?
    public var evidence: ReviewEvidence
    public var verification: QuestionVerification?
    public var reflection: String?

    public init(reference: QuestionAssessmentReference, mastery: Mastery, firstStep: FirstStep? = nil,
                obstacle: Obstacle? = nil, date: Date = Date()) {
        id = UUID()
        self.reference = reference
        self.mastery = mastery
        self.firstStep = firstStep
        self.obstacle = obstacle
        self.date = date
        updatedAt = date
        evidence = ReviewEvidence()
    }
}

public struct QuestionAssessmentDeletion: Codable, Equatable, Sendable {
    public let courseKey: String
    public let date: Date

    public init(courseKey: String, date: Date) {
        self.courseKey = courseKey
        self.date = date
    }
}

public struct QuestionAssessmentArchive: Codable, Equatable, Sendable {
    public let schema: Int
    public var records: [QuestionAssessment]
    public var deleted: [UUID: QuestionAssessmentDeletion]

    public init(records: [QuestionAssessment] = [], deleted: [UUID: QuestionAssessmentDeletion] = [:]) {
        schema = 1
        self.records = records
        self.deleted = deleted
    }

    public func validated() throws -> Self {
        guard schema == 1, Set(records.map(\.id)).count == records.count else { throw CocoaError(.fileReadCorruptFile) }
        for record in records {
            let reference = record.reference
            guard !reference.source.courseID.isEmpty, !reference.source.kind.isEmpty, !reference.source.path.isEmpty,
                  !reference.source.anchor.isEmpty, reference.questionDigest.count == 64, record.updatedAt >= record.date else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try record.evidence.validate()
            try record.verification?.validate()
            guard (record.reflection?.utf8.count ?? 0) <= QuestionAssessment.reflectionByteLimit else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        return self
    }

    public func merged(with other: Self) throws -> Self {
        _ = try validated()
        _ = try other.validated()
        let deletions = deleted.merging(other.deleted) { $0.date >= $1.date ? $0 : $1 }
        var versions = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
        for record in other.records where versions[record.id].map({ $0.updatedAt <= record.updatedAt }) ?? true {
            versions[record.id] = record
        }
        let surviving = versions.values.filter { record in
            record.updatedAt > (deletions[record.id]?.date ?? .distantPast)
        }
        return .init(records: surviving.sorted { $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date },
                     deleted: deletions.filter { id, deletion in versions[id].map { $0.updatedAt <= deletion.date } ?? true })
    }

    public func forCourse(_ key: String) -> Self {
        .init(records: matching(courseKey: key), deleted: deleted.filter { $0.value.courseKey == key })
    }

    public func attempts(for reference: QuestionAssessmentReference) -> [QuestionAssessment] {
        records.filter { $0.reference.questionKey == reference.questionKey }
            .sorted { $0.date == $1.date ? $0.updatedAt < $1.updatedAt : $0.date < $1.date }
    }

    public func matching(courseKey: String? = nil, query: String = "", since: Date? = nil,
                         before: Date? = nil, mastery: QuestionAssessment.Mastery? = nil) -> [QuestionAssessment] {
        records.filter { record in
            let ref = record.reference
            return (courseKey == nil || ref.courseKey == courseKey)
                && (mastery == nil || record.mastery == mastery)
                && (since.map { record.date >= $0 } ?? true)
                && (before.map { record.date < $0 } ?? true)
                && (query.isEmpty || [ref.title, ref.source.path, record.reflection ?? ""].contains { $0.localizedCaseInsensitiveContains(query) })
        }
    }
}

public final class QuestionAssessmentStore {
    private let url: URL
    public private(set) var archive: QuestionAssessmentArchive

    public init(url: URL) throws {
        self.url = url
        archive = FileManager.default.fileExists(atPath: url.path)
            ? try JSONDecoder().decode(QuestionAssessmentArchive.self, from: Data(contentsOf: url)).validated()
            : .init()
    }

    public func attempts(for reference: QuestionAssessmentReference) -> [QuestionAssessment] {
        archive.attempts(for: reference)
    }

    public func save(_ record: QuestionAssessment) throws {
        try merge(.init(records: [record]))
    }

    public func delete(_ id: UUID, at date: Date = Date()) throws {
        guard let record = archive.records.first(where: { $0.id == id }) else { return }
        try merge(.init(deleted: [id: .init(courseKey: record.reference.courseKey, date: max(date, record.updatedAt))]))
    }

    public func merge(_ other: QuestionAssessmentArchive) throws {
        let next = try archive.merged(with: other)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(next).write(to: url, options: .atomic)
        archive = next
    }
}
