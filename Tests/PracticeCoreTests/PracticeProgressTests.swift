import XCTest
import AICore
@testable import PracticeCore

final class PracticeProgressTests: XCTestCase {
    private func reference(_ anchor: String = "q1", question: String = "求导数") -> QuestionAssessmentReference {
        let source = StudySource(courseID: "course", kind: "exercise",
                                 path: "exercises/ch1.md", anchor: anchor, courseKey: "key")
        return QuestionAssessmentReference(source: source, title: "第 1 题", question: question)!
    }

    func testProgressDistinguishesImprovedMaintainedAndNeedsWork() {
        let before = QuestionAssessment(reference: reference(), mastery: .unable, firstStep: .stuck, obstacle: .method)
        var after = QuestionAssessment(reference: reference("weekly", question: "变式"), mastery: .independent)
        let improved = PracticeProgress(before: before, after: after)
        XCTAssertEqual(improved?.outcome, .improved)
        XCTAssertEqual(improved?.headline, "这次独立完成了")
        XCTAssertTrue(improved?.beforeLine.contains("仍不会") == true)
        XCTAssertTrue(improved?.beforeLine.contains("选方法") == true)

        let maintained = PracticeProgress(before: after, after: after)
        XCTAssertNil(maintained)

        let previousIndependent = QuestionAssessment(reference: reference("a", question: "甲"), mastery: .independent)
        let currentIndependent = QuestionAssessment(reference: reference("b", question: "乙"), mastery: .independent)
        XCTAssertEqual(PracticeProgress(before: previousIndependent, after: currentIndependent)?.outcome, .maintained)
        after = QuestionAssessment(reference: reference("c", question: "丙"), mastery: .unable, obstacle: .calculation)
        let needsWork = PracticeProgress(before: before, after: after)
        XCTAssertEqual(needsWork?.outcome, .needsWork)
        XCTAssertTrue(needsWork?.headline.contains("运算") == true)
    }

    func testFollowUpPlannerOffersNextDayVariantForObstacleAndDeduplicatesLineage() throws {
        let calendar = Calendar(identifier: .gregorian)
        let day1 = calendar.date(from: .init(year: 2026, month: 12, day: 13, hour: 10))!
        let day2 = calendar.date(from: .init(year: 2026, month: 12, day: 14, hour: 9))!
        let source = reference()
        var record = QuestionAssessment(reference: source, mastery: .developing, firstStep: .prompted,
                                        obstacle: .method, date: day1)
        record.evidence.error = "没想到换元"
        record.evidence.hintLevel = 2
        record.reflection = "应该先看结构"
        let item = WeeklyPracticeQuestion(title: "原题", question: "求导数", answer: "答", reason: "",
                                          source: source, evidenceIDs: [record.id],
                                          target: PracticeTarget(obstacle: .method, evidenceIDs: [record.id]))
        let run = WeeklyPracticeRun(id: UUID(), taskID: UUID(), courseID: "course", period: "2026-12-13",
                                    state: .ready, mode: .variants, issue: nil, questions: [item],
                                    completedAt: day1.addingTimeInterval(600))
        let archive = QuestionAssessmentArchive(records: [record])

        XCTAssertNil(PracticeFollowUpPlanner.next(runs: [run], assessments: archive, now: day1, calendar: calendar))
        let candidate = try XCTUnwrap(PracticeFollowUpPlanner.next(runs: [run], assessments: archive, now: day2, calendar: calendar))
        XCTAssertEqual(candidate.followUp.obstacle, .method)
        XCTAssertEqual(candidate.followUp.day, "2026-12-14")
        XCTAssertEqual(candidate.followUp.lineageKey, source.questionKey)
        XCTAssertEqual(candidate.followUp.basis.target?.hintLevel, 2)
        XCTAssertEqual(candidate.followUp.basis.target?.error, "没想到换元")
        XCTAssertTrue(candidate.reason.contains("选方法"))
        XCTAssertTrue(candidate.reason.contains("没想到换元"))

        let followUpRun = WeeklyPracticeRun(id: UUID(), taskID: UUID(), courseID: "course", period: "2026-12-14",
                                            state: .ready, mode: .variants, issue: nil, questions: [],
                                            followUp: candidate.followUp)
        XCTAssertNil(PracticeFollowUpPlanner.next(runs: [run, followUpRun], assessments: archive, now: day2, calendar: calendar))

        let resolved = QuestionAssessment(reference: source, mastery: .independent,
                                          date: day1.addingTimeInterval(3600))
        let afterArchive = QuestionAssessmentArchive(records: [record, resolved])
        XCTAssertNil(PracticeFollowUpPlanner.next(runs: [run], assessments: afterArchive, now: day2, calendar: calendar))
    }

    func testFollowUpRunPersistsAndRejectsDuplicateLineage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("weekly.json")
        let source = reference()
        let basis = WeeklyPracticeQuestion(title: "原题", question: "求导数", answer: "答", reason: "",
                                           source: source, target: PracticeTarget(obstacle: .concept))
        let followUp = PracticeFollowUp(id: UUID(), source: source, lineageKey: source.questionKey,
                                        obstacle: .concept, error: nil, reflection: nil, hintLevel: nil,
                                        firstStep: nil, evidenceIDs: [], originRunID: nil, originDay: "2026-12-13",
                                        day: "2026-12-14", createdAt: Date(), basis: basis)
        var schedule = StudySchedule(courseID: "course", kind: .mathPractice, timeZoneID: "UTC")
        schedule.count = 1
        let store = try WeeklyPracticeStore(url: url)
        let created = try XCTUnwrap(store.beginFollowUp(followUp, schedule: schedule))
        XCTAssertEqual(created.followUp?.lineageKey, source.questionKey)
        XCTAssertEqual(created.questions.map(\.id), [basis.id])
        XCTAssertNil(try store.beginFollowUp(followUp, schedule: schedule))
        let reopened = try WeeklyPracticeStore(url: url)
        XCTAssertEqual(reopened.runs.first?.followUp?.day, "2026-12-14")
        XCTAssertEqual(reopened.runs.first?.state, .retry)
    }

    func testPlanPropagatesTargetAndOldQuestionWithoutTargetDecodes() throws {
        let source = reference()
        let target = PracticeTarget(obstacle: .reasoning, firstStep: .stuck, hintLevel: 1,
                                    error: "构造走不通", reflection: "先写辅助线", evidenceIDs: [UUID()])
        let basis = WeeklyPracticeQuestion(title: "原题", question: "证明不等式成立。", answer: "按定义。",
                                           reason: "", source: source, target: target)
        let plan = try WeeklyPracticePlan(count: 1, bases: [basis])
        let slot = try XCTUnwrap(plan.slots.first)
        let accepted = try plan.accept(.init(slotID: slot.id, skill: "不等式", change: "换一个条件",
            question: "已知正数满足条件，证明新的不等式关系成立。",
            answer: "整理后使用均值不等式。", check: "代入边界数值核对。"), excluding: [])
        XCTAssertEqual(accepted.target, target)

        let old = WeeklyPracticeQuestion(title: "旧题", question: "旧题干", answer: "旧答案", reason: "", source: nil)
        let encoded = try JSONEncoder().encode(old)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "target")
        let decoded = try JSONDecoder().decode(WeeklyPracticeQuestion.self, from: try JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(decoded.target)
    }
}
