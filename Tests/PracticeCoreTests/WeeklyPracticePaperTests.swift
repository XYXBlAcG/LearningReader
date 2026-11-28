import XCTest
import AICore
@testable import PracticeCore

final class WeeklyPracticePaperTests: XCTestCase {
    func testSchedulesMultipleDaysAndMigratesTheLegacyOccurrence() throws {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("weekly.json")
        let parser = ISO8601DateFormatter()
        let now = try XCTUnwrap(parser.date(from: "2026-11-25T12:00:00Z"))
        let legacy = LegacyWeeklyPracticeTask(id: UUID(), courseID: "math", timeZoneID: "Asia/Shanghai", count: 5,
            enabled: true, firstWeek: "2026-11-22", reminder: true, schedule: .init(weekday: 4, hour: 19, minute: 30))
        let run = WeeklyPracticeRun(id: UUID(), taskID: legacy.id, courseID: legacy.courseID, period: "2026-11-22",
                                    state: .retry, mode: nil, issue: "已保存", questions: [])
        try writeLegacy(legacy, run: run, to: url)

        let reopened = try WeeklyPracticeStore(url: url)
        let schedule = try XCTUnwrap(reopened.schedules.first)
        XCTAssertEqual(schedule.id, legacy.id)
        XCTAssertEqual(schedule.kind, .mathPaper)
        XCTAssertEqual(reopened.runs.first?.id, run.id)
        XCTAssertEqual(schedule.occurrence(at: now)?.key, "2026-11-25")
        XCTAssertNil(try reopened.begin(schedule: schedule, day: "2026-11-25", automatic: true))
        XCTAssertEqual(try reopened.resume(run.id)?.id, run.id)

        var english = StudySchedule(courseID: "english", kind: .englishPractice, timeZoneID: "Asia/Shanghai")
        english.weekdays = [2, 4, 6]
        english.hour = 19
        english.activationDay = "2026-11-24"
        XCTAssertEqual(english.occurrence(at: now)?.key, "2026-11-25")
        try reopened.configure(english)
        let englishRun = try XCTUnwrap(reopened.begin(schedule: english, day: "2026-11-25", automatic: true))
        try reopened.finishEnglish(englishRun.id)
        XCTAssertNil(try reopened.begin(schedule: english, day: "2026-11-25", automatic: true))
        try reopened.skip(schedule: english, day: "2026-11-27")
        XCTAssertNil(try reopened.begin(schedule: english, day: "2026-11-27", automatic: true))
    }

    func testSundayUsesConfiguredTimeZoneAndManualCatchup() throws {
        let time = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-21T16:30:00Z"))
        var task = StudySchedule(courseID: "course", kind: .mathPaper, timeZoneID: "Asia/Shanghai")
        task.weekdays = [1]
        task.hour = 0
        task.minute = 0
        XCTAssertEqual(task.occurrence(at: time)?.key, "2026-11-22")
        task.timeZoneID = "UTC"
        XCTAssertEqual(task.occurrence(at: time)?.key, "2026-11-15")
        XCTAssertEqual(task.dayKey(time.addingTimeInterval(86400)), "2026-11-22")
    }

    func testCustomTimeCatchesUpWithoutBackfillingDisabledDates() throws {
        let formatter = ISO8601DateFormatter()
        let opened = try XCTUnwrap(formatter.date(from: "2026-11-22T04:00:00Z"))
        var task = StudySchedule(courseID: "course", kind: .mathPaper, timeZoneID: "Asia/Shanghai")
        task.weekdays = [3]
        task.hour = 20
        task.minute = 30
        task.activationDay = task.dayKey(opened)
        let due = try XCTUnwrap(formatter.date(from: "2026-11-24T12:30:00Z"))
        XCTAssertEqual(task.nextDate(after: opened), due)
        XCTAssertNil(task.occurrence(at: due.addingTimeInterval(-1)))
        XCTAssertEqual(task.occurrence(at: due.addingTimeInterval(36 * 3600))?.key, "2026-11-24")
    }

    func testOldScheduleDefaultsAndSpringForwardUsesNextValidTime() throws {
        let legacy = LegacyWeeklyPracticeTask(id: UUID(), courseID: "course", timeZoneID: "America/New_York", count: 5,
            enabled: true, firstWeek: nil, reminder: nil, schedule: nil)
        var scheduled = StudySchedule(legacy: legacy)
        XCTAssertEqual(scheduled.weekdays, [1])
        XCTAssertEqual(scheduled.hour, 0)
        scheduled.hour = 2
        scheduled.minute = 30
        let formatter = ISO8601DateFormatter()
        let before = try XCTUnwrap(formatter.date(from: "2026-03-08T05:00:00Z"))
        let after = try XCTUnwrap(formatter.date(from: "2026-03-08T07:00:00Z"))
        XCTAssertEqual(scheduled.nextDate(after: before), after)
        XCTAssertEqual(scheduled.occurrence(at: after)?.key, "2026-03-08")
    }

    func testManualCatchupCanRunWithAutomaticTurnedOff() throws {
        let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try WeeklyPracticeStore(url: url)
        var task = StudySchedule(courseID: "course", kind: .mathPaper, timeZoneID: "UTC")
        task.enabled = false
        let sunday = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-22T10:00:00Z"))
        try store.configure(task)
        XCTAssertNil(task.occurrence(at: sunday))
        let day = try XCTUnwrap(task.dayKey(sunday))
        XCTAssertNil(try store.begin(schedule: task, day: day, automatic: true))
        XCTAssertNotNil(try store.begin(schedule: task, day: day, automatic: false))
    }

    func testOnlyMissingSlotsNeedCorrectionAfterPartialBatch() throws {
        let basis = WeeklyPracticeQuestion(title: "原题", question: "求函数的导数。", answer: "按定义。", reason: "", source: nil)
        let plan = try WeeklyPracticePlan(count: 2, bases: [basis])
        let slot = try XCTUnwrap(plan.slots.first)
        let valid = WeeklyPracticeVariant(slotID: slot.id, skill: "导数", change: "讨论分段函数",
            question: "给出两种不同的分段函数，说明为何只比较左右导数还不够。",
            answer: "分别检查函数在分界点的取值和连续性，并用极限定义求导。", check: "写出分界点处的差商。")
        let batch = plan.checkBatch([valid], requested: plan.slots, excluding: [])
        XCTAssertEqual(batch.accepted.count, 1)
        XCTAssertTrue(batch.issue?.contains(plan.slots[1].id.uuidString) == true)
        XCTAssertEqual(plan.remaining(after: batch.accepted).map(\.id), [plan.slots[1].id])
    }

    func testSingleQuestionMathPracticeUsesTheExistingVariantPlan() throws {
        var task = StudySchedule(courseID: "math", kind: .mathPractice, timeZoneID: "UTC")
        task.count = 1
        XCTAssertTrue(task.isValid)
        let basis = WeeklyPracticeQuestion(title: "题目", question: "判断函数是否连续。", answer: "按定义判断。", reason: "", source: nil)
        XCTAssertEqual(try WeeklyPracticePlan(count: task.count, bases: [basis]).slots.count, 1)
        task.kind = .mathPaper
        XCTAssertFalse(task.isValid)
    }

    func testPersistedRunBlocksDuplicateAutomaticRequestsAndCanBeResumed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("weekly.json")
        let task = StudySchedule(courseID: "course", kind: .mathPaper, timeZoneID: "Asia/Shanghai")
        let initial = try WeeklyPracticeStore(url: url)
        try initial.configure(task)
        let run = try XCTUnwrap(initial.begin(schedule: task, day: "2026-11-22", automatic: true))
        XCTAssertNil(try initial.begin(schedule: task, day: run.day, automatic: true))
        let basis = WeeklyPracticeQuestion(title: "原题", question: "证明 $x^2$ 在 $[0,1]$ 上一致连续。", answer: "估计差值", reason: "回顾", source: nil)
        let plan = try WeeklyPracticePlan(count: 5, bases: [basis])
        try initial.savePlan(run.id, plan: plan)
        let question = try plan.accept(.init(slotID: plan.slots[0].id, skill: "一致连续",
            change: "由有界区间改为找反例", question: "构造两列点说明平方函数在整个实数轴上不一致连续。",
            answer: "取 $x_n=n$，$y_n=n+1/n$，两点距离趋于零但函数值之差趋于 2。",
            check: "验证函数值之差没有趋于零。"), excluding: [])
        try initial.append(run.id, questions: [question])
        XCTAssertThrowsError(try initial.finish(run.id))
        let reopened = try WeeklyPracticeStore(url: url)
        XCTAssertEqual(reopened.runs.first?.state, .retry)
        XCTAssertNil(try reopened.begin(schedule: task, day: run.day, automatic: true))
        let resumed = try XCTUnwrap(reopened.resume(run.id))
        XCTAssertEqual(resumed.id, run.id)
        XCTAssertEqual(resumed.plan?.slots.map(\.id), plan.slots.map(\.id))
        XCTAssertEqual(resumed.questions.map(\.id), [question.id])
        XCTAssertThrowsError(try reopened.append(run.id, questions: [basis]))
        XCTAssertEqual(try WeeklyPracticeStore(url: url).runs.first?.questions.first?.question, question.question)
    }

    func testACompletePaperAcceptsOnlyDistinctStructuralVariants() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try WeeklyPracticeStore(url: root.appendingPathComponent("weekly.json"))
        var task = StudySchedule(courseID: "course", kind: .mathPaper, timeZoneID: "UTC")
        task.count = 3
        try store.configure(task)
        let run = try XCTUnwrap(store.begin(schedule: task, day: "2026-11-22", automatic: false))
        let basis = WeeklyPracticeQuestion(title: "原题", question: "求 $x^2$ 在 $x=1$ 处的导数。",
            answer: "等于 $2$。", reason: "导数概念", source: nil)
        let plan = try WeeklyPracticePlan(count: 3, bases: [basis])
        try store.savePlan(run.id, plan: plan)
        let first = plan.slots[0]
        let copied = WeeklyPracticeVariant(slotID: first.id, skill: "导数概念", change: "更换数字",
            question: "求 $x^3$ 在 $x=4$ 处的导数！", answer: "等于 $48$。", check: "对照定义。")
        XCTAssertThrowsError(try plan.accept(copied, excluding: []))
        let stems = ["用定义判断分段函数 $f(x)=|x|$ 在原点是否可导。",
                     "解释可导函数与可微函数之间的推导关系并给出反例。",
                     "给定抛物线在某点的切线，反推切点坐标并验证。"]
        for (slot, stem) in zip(plan.slots, stems) {
            let variant = WeeklyPracticeVariant(slotID: slot.id, skill: "导数概念", change: "改变数学任务",
                question: stem, answer: "写出定义并代入条件检验。", check: "验证条件是否满足。")
            XCTAssertThrowsError(try plan.accept(variant, excluding: [stem]))
            let accepted = try plan.accept(variant, excluding: [])
            try store.append(run.id, questions: [accepted])
        }
        try store.finish(run.id)
        XCTAssertEqual(store.runs.first?.mode, .variants)
        XCTAssertEqual(store.runs.first?.questions.map(\.question), stems)
        XCTAssertNil(try store.begin(schedule: task, day: run.day, automatic: true))
        XCTAssertNil(try store.begin(schedule: task, day: run.day, automatic: false, replacingLegacy: true))
    }

    func testLegacyDraftCannotBeShownAndCompletedLegacyPaperCanBeReplacedExplicitly() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("weekly.json")
        let legacy = LegacyWeeklyPracticeTask(id: UUID(), courseID: "course", timeZoneID: "UTC", count: 3,
            enabled: true, firstWeek: nil, reminder: nil, schedule: nil)
        let original = WeeklyPracticeQuestion(title: "原题", question: "求方程的解。", answer: "已知解", reason: "原题", source: nil)
        var run = WeeklyPracticeRun(id: UUID(), taskID: legacy.id, courseID: legacy.courseID, period: "2026-11-22",
            state: .retry, mode: nil, issue: nil, questions: [original])
        try writeLegacy(legacy, run: run, to: url)
        let interrupted = try WeeklyPracticeStore(url: url)
        XCTAssertEqual(interrupted.runs.first?.questions.count, 1)
        XCTAssertTrue(interrupted.runs.first?.visibleQuestions.isEmpty == true)

        run.state = .ready
        run.mode = .course
        try writeLegacy(legacy, run: run, to: url)
        let reopened = try WeeklyPracticeStore(url: url)
        let task = try XCTUnwrap(reopened.schedules.first)
        XCTAssertNil(try reopened.begin(schedule: task, day: run.day, automatic: true, replacingLegacy: true))
        XCTAssertNil(try reopened.begin(schedule: task, day: run.day, automatic: false))
        let replacement = try XCTUnwrap(reopened.begin(schedule: task, day: run.day, automatic: false, replacingLegacy: true))
        XCTAssertNotEqual(replacement.id, run.id)
        XCTAssertEqual(reopened.runs.last?.visibleQuestions.map(\.id), [original.id])
    }

    private func writeLegacy(_ task: LegacyWeeklyPracticeTask, run: WeeklyPracticeRun, to url: URL) throws {
        struct Archive: Encodable {
            let task: LegacyWeeklyPracticeTask
            let runs: [WeeklyPracticeRun]
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(Archive(task: task, runs: [run])).write(to: url)
    }
}
