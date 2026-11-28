import AICore
import LearningCore
import XCTest
@testable import LearningReader

@MainActor
final class EnglishPaperRepairTests: XCTestCase {
    private let id = UUID()
    private let counts = ["singleChoice": 1]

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
        guard case .englishGeneration(let courseID, _, _, _, _, _) = try store.load(id) else {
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
