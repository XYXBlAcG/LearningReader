import AICore
import LearningCore
import PracticeCore
import XCTest
@testable import LearningReader

@MainActor
final class EnglishPaperRepairTests: XCTestCase {
    private let id = UUID()
    private let counts = ["singleChoice": 1]

    func testThemeReservationSurvivesResumeAndRotatesOnlyAfterAllCandidates() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = EnglishThemeHistory(url: directory.appendingPathComponent("themes.json"))
        let values = Array(EnglishGenerationTopic.catalog.prefix(3))
        let initial = Date(timeIntervalSince1970: 100)
        let first = try history.reserve(id: id, course: "english", candidates: values, usedInCourse: [])
        XCTAssertEqual(try history.reserve(id: id, course: "english", candidates: values, usedInCourse: []), first)
        try history.finish(id, date: initial)
        let two = UUID(), three = UUID()
        let second = try history.reserve(id: two, course: "english", candidates: values, usedInCourse: [])
        let third = try history.reserve(id: three, course: "english", candidates: values, usedInCourse: [])
        XCTAssertEqual(Set([first, second, third]), Set(values))
        XCTAssertThrowsError(try history.reserve(id: UUID(), course: "english", candidates: [first, second, third], usedInCourse: []))
        try history.discardReservation(two)
        let retry = UUID()
        XCTAssertEqual(try history.reserve(id: retry, course: "english", candidates: values, usedInCourse: []), second)
        try history.finish(retry, date: initial.addingTimeInterval(1))
        try history.finish(three, date: initial.addingTimeInterval(2))
        XCTAssertEqual(try history.reserve(id: UUID(), course: "english", candidates: values, usedInCourse: []), first)
    }

    func testThemeCandidatesKeepExistingDifficultyLevelsAfterScheduleNormalization() {
        let counts = ["singleChoice": 1]
        let catalog = EnglishGenerationTopic.catalog
        let basic = EnglishGenerationTopic.candidates(difficulty: "基础", counts: counts)
        let standard = EnglishGenerationTopic.candidates(difficulty: "四级", counts: counts)
        let comprehensive = EnglishGenerationTopic.candidates(difficulty: "六级", counts: counts)
        let advanced = EnglishGenerationTopic.candidates(difficulty: "提高", counts: counts)
        XCTAssertEqual(Set(basic.map(\.id)), Set(catalog.filter { $0.minimumLevel == 0 }.map(\.id)))
        XCTAssertEqual(Set(standard.map(\.id)), Set(catalog.filter { $0.minimumLevel <= 1 }.map(\.id)))
        XCTAssertEqual(Set(comprehensive.map(\.id)), Set(catalog.map(\.id)))
        XCTAssertEqual(Set(advanced.map(\.id)), Set(catalog.map(\.id)))

        var schedule = StudySchedule(courseID: "english", kind: .englishPaper, timeZoneID: "UTC")
        for (mathValue, englishValue) in [("常规", "四级"), ("综合", "六级"), ("挑战", "提高")] {
            schedule.difficulty = mathValue
            XCTAssertEqual(schedule.normalizedEnglishDifficulty, englishValue)
            XCTAssertEqual(EnglishGenerationTopic.candidates(difficulty: schedule.normalizedEnglishDifficulty, counts: counts),
                           EnglishGenerationTopic.candidates(difficulty: englishValue, counts: counts))
        }
    }

    func testChangedChoicesStillReuseStandaloneStem() throws {
        let original = EnglishPaperRepair.markdown(from: reply(), id: id, mode: .practice)
        let paper = try EnglishPaperRepair.validate(original, mode: .practice, counts: counts)
        let changed = EnglishPaperRepair.markdown(from: reply().replacingOccurrences(of: "I walk.", with: "We play."), id: UUID(), mode: .practice)
        XCTAssertThrowsError(try EnglishPaperRepair.validate(changed, mode: .practice, counts: counts,
                                                            excluded: EnglishPaperRepair.fingerprints([paper])))
    }

    func testChangedTitleAndQuestionsCannotReuseReadingMaterial() throws {
        let source = #"{"schemaVersion":1,"id":"first","revision":1,"title":"Materials","topicID":"campus-library","mode":"practice","materials":[{"id":"p1","markdown":"The community library now opens early on Mondays."}],"sections":[{"id":"read","title":"Read","materialID":"p1","items":[{"id":"q1","kind":"singleChoice","prompt":"When does the library open early?","points":1,"skills":["reading.detail"],"choices":[{"id":"a","label":"A","text":"Monday"},{"id":"b","label":"B","text":"Tuesday"}],"correctChoiceID":"a","explanation":"It opens early on Mondays."}]}]}"#
        let original = EnglishPaperRepair.markdown(from: source, id: id, mode: .practice)
        let paper = try EnglishPaperRepair.validate(original, mode: .practice, counts: counts)
        XCTAssertEqual(paper.topicID, "campus-library")
        let changed = source.replacingOccurrences(of: "Materials", with: "Different Title")
            .replacingOccurrences(of: "When does the library open early?", with: "Which day is mentioned?")
            .replacingOccurrences(of: "The community library", with: #"# Changed heading\n\nThe community library"#)
        let next = EnglishPaperRepair.markdown(from: changed, id: UUID(), mode: .practice)
        XCTAssertThrowsError(try EnglishPaperRepair.validate(next, mode: .practice, counts: counts,
                                                            excluded: EnglishPaperRepair.fingerprints([paper]))) {
            XCTAssertTrue($0.localizedDescription.contains("阅读材料重复"))
        }
    }

    func testUnusedEmptySectionChoicesAndExplicitSingleChoiceAliasAreNormalized() throws {
        let result = EnglishPaperRepair.markdown(from: reply(kind: "multiple-choice"), id: id, mode: .practice)
        let paper = try EnglishPaperRepair.validate(result, mode: .practice, counts: counts)
        XCTAssertNil(paper.sections.first?.choices)
        XCTAssertEqual(paper.questions.first?.item.correctChoiceID, "b")
    }

    func testInvalidAnswerReusesDraftAfterNetworkFailureThenClearsOnlyScratch() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AssistantResumeStore(directory: directory)
        try store.save(.englishGeneration(courseID: "english", theme: "Grammar", difficulty: "CET4",
                                          counts: counts, evidence: [], mode: .practice), id: id)
        let first = reply(answer: "missing-choice")
        var calls = [Bool]()
        do {
            _ = try await EnglishPaperRepair.prepare(id: id, mode: .practice, counts: counts, previous: nil, store: store) { correction in
                calls.append(correction != nil)
                if let correction {
                    XCTAssertTrue(correction.draft.contains("missing-choice"))
                    XCTAssertTrue(correction.issue.contains("q1"))
                    throw URLError(.networkConnectionLost)
                }
                return first
            }
            XCTFail("Expected a suspended correction")
        } catch { XCTAssertTrue(AIConnectivity.permitsResume(error)) }

        let paper = try await EnglishPaperRepair.prepare(id: id, mode: .practice, counts: counts, previous: nil, store: store) { correction in
            calls.append(correction != nil)
            return self.reply()
        }
        XCTAssertEqual(calls, [false, true, true])
        XCTAssertEqual(paper.questions.count, 1)
        XCTAssertNotNil(try store.response(EnglishPaperRepair.Checkpoint.self, id: id))
        try store.removeResponse(id)
        XCTAssertNil(try store.response(EnglishPaperRepair.Checkpoint.self, id: id))
        guard case .englishGeneration(let courseID, _, _, _, _, _, _, _) = try store.load(id) else {
            return XCTFail("Expected the generation input to remain")
        }
        XCTAssertEqual(courseID, "english")
    }

    func testRepairsAreBoundedAndLeaveTheLastDraftForReview() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AssistantResumeStore(directory: directory)
        var count = 0
        do {
            _ = try await EnglishPaperRepair.prepare(id: id, mode: .practice, counts: counts, previous: nil, store: store) { _ in
                count += 1
                return self.reply(answer: "invalid")
            }
            XCTFail("Expected bounded repair failure")
        } catch let error as EnglishPaperRepair.Unresolved {
            XCTAssertTrue(error.markdown.contains("invalid"))
        }
        XCTAssertEqual(count, 3)
        XCTAssertNotNil(try store.response(EnglishPaperRepair.Checkpoint.self, id: id))
    }

    private func reply(kind: String = "singleChoice", answer: String = "b") -> String {
        """
        {"schemaVersion":1,"id":"fixture","revision":1,"title":"Grammar",
         "sections":[{"id":"multiple-choice","title":"Choose","choices":[],"items":[
         {"id":"q1","kind":"\(kind)","prompt":"Which sentence uses the past tense?","points":1,"skills":["language.word-form"],
          "choices":[{"id":"a","label":"A","text":"I walk."},{"id":"b","label":"B","text":"I walked."}],
          "correctChoiceID":"\(answer)","explanation":"Walked is past tense."}]}]}
        """
    }
}
