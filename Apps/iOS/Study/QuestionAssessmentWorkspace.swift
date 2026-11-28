import Foundation
import Combine
import AICore
import PracticeCore

@MainActor
final class QuestionAssessmentWorkspace: ObservableObject {
    @Published private(set) var archive = QuestionAssessmentArchive()
    private let store: QuestionAssessmentStore?
    let loadIssue: String?

    init(url: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LearningReader/Assessments/records.json")) {
        do {
            let loaded = try QuestionAssessmentStore(url: url)
            store = loaded
            archive = loaded.archive
            loadIssue = nil
        } catch {
            store = nil
            loadIssue = "无法读取作答自评：" + error.localizedDescription
        }
    }

    func snapshot() throws -> QuestionAssessmentArchive {
        guard let store else { throw CocoaError(.fileReadCorruptFile) }
        return store.archive
    }

    func states(courseID: String, courseKey: String, path: String, questions: [ReaderAssessmentQuery]) -> [String: String] {
        let records = archive.records.filter {
            $0.reference.courseKey == courseKey && $0.reference.source.kind == "exercise" && $0.reference.source.path == path
        }
        let masteryByKey = Dictionary(records.map { ($0.reference.questionKey, $0.mastery.title) }, uniquingKeysWith: { latest, _ in latest })
        return Dictionary(questions.compactMap { question in
            let source = StudySource(courseID: courseID, kind: "exercise", path: path, anchor: question.anchor, courseKey: courseKey)
            guard let reference = QuestionAssessmentReference(source: source, title: question.label, question: question.request),
                  let mastery = masteryByKey[reference.questionKey] else { return nil }
            return (question.id, mastery)
        }, uniquingKeysWith: { first, _ in first })
    }

    func save(_ assessment: QuestionAssessment) throws {
        guard let store else { throw CocoaError(.fileReadCorruptFile) }
        try store.save(assessment)
        archive = store.archive
    }

    func delete(_ id: UUID) throws {
        guard let store else { throw CocoaError(.fileReadCorruptFile) }
        try store.delete(id)
        archive = store.archive
    }

    func merge(_ remote: QuestionAssessmentArchive) throws {
        guard let store else { throw CocoaError(.fileReadCorruptFile) }
        try store.merge(remote)
        archive = store.archive
    }
}

struct QuestionAssessmentSyncFile: Codable {
    private let format: String
    private let courseKey: String
    private let archive: QuestionAssessmentArchive

    static func decode(_ data: Data, courseKey: String) throws -> QuestionAssessmentArchive {
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard value.format == "zhixu-question-assessments", value.courseKey == courseKey,
              value.archive.records.allSatisfy({ $0.reference.courseKey == courseKey }),
              value.archive.deleted.values.allSatisfy({ $0.courseKey == courseKey }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try value.archive.validated()
    }

    static func decode(_ data: Data, path: String) throws -> (String, QuestionAssessmentArchive) {
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard path == self.path(for: value.courseKey) else { throw CocoaError(.fileReadCorruptFile) }
        return (value.courseKey, try decode(data, courseKey: value.courseKey))
    }

    static func path(for courseKey: String) -> String {
        ".zhixu/assessments/" + StudySource.hash(courseKey) + ".json"
    }

    static func encode(_ archive: QuestionAssessmentArchive, courseKey: String) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(Self(format: "zhixu-question-assessments", courseKey: courseKey, archive: archive))
    }
}
