import XCTest
import PDFKit
import AICore
import LearningCore
import PracticeCore
@testable import LearningReader

@MainActor
final class WeeklyPracticeIntegrationTests: XCTestCase {
    func testShortcutTargetsOnlySelectedTaskAndResumesItsExistingRun() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("weekly.json")
        let store = try WeeklyPracticeStore(url: url)
        var selected = StudySchedule(courseID: "math", kind: .mathPaper, timeZoneID: "Asia/Shanghai")
        selected.weekdays = [1]
        selected.activationDay = "2026-11-29"
        var other = selected
        other.id = UUID()
        try store.configure(selected)
        try store.configure(other)
        let otherRun = try XCTUnwrap(store.begin(schedule: other, day: "2026-11-29", automatic: false))
        try store.interrupt(otherRun.id, issue: "断网", waitingForNetwork: true)
        let beforeDue = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-29T02:00:00Z"))
        XCTAssertEqual(WeeklyPracticeWorkspace(url: url).shortcutAction(for: selected.id, now: beforeDue),
                       .start(selected, day: "2026-11-29"))
        let run = try XCTUnwrap(store.begin(schedule: selected, day: "2026-11-29", automatic: false))
        try store.interrupt(run.id, issue: "断网", waitingForNetwork: true)
        let afterDue = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-06T14:00:00Z"))
        XCTAssertEqual(WeeklyPracticeWorkspace(url: url).shortcutAction(for: selected.id, now: afterDue),
                       .resume(try XCTUnwrap(store.runs.first { $0.id == run.id })))
        XCTAssertTrue(try store.skip(schedule: selected, day: "2026-11-29"))
        XCTAssertEqual(WeeklyPracticeWorkspace(url: url).shortcutAction(for: selected.id, now: beforeDue),
                       .existing(try XCTUnwrap(store.runs.first { $0.id == run.id })))
        selected.enabled = false
        try store.configure(selected)
        XCTAssertEqual(WeeklyPracticeWorkspace(url: url).shortcutAction(for: selected.id, now: afterDue), .unavailable)
    }

    func testLatestGenerationSkipsUnfinishedDraftsAndUsesActualTopicAndCount() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AssistantResultStore(directory: directory.appendingPathComponent("results"))
        let schedule = StudySchedule(courseID: "english", kind: .englishPractice, timeZoneID: "Asia/Shanghai")
        let archive = try WeeklyPracticeStore(url: directory.appendingPathComponent("weekly.json"))
        try archive.configure(schedule)
        let run = try XCTUnwrap(archive.begin(schedule: schedule, day: "2026-11-29", automatic: false))
        let paper = try EnglishPaperGeneration.validated("""
        ```paper
        {"schemaVersion":1,"id":"new-topic","revision":1,"title":"英语训练","mode":"practice","sections":[{"id":"a","title":"选词","items":[{"id":"one","kind":"singleChoice","prompt":"Which word means to prepare?","points":1,"skills":["vocabulary"],"choices":[{"id":"a","label":"A","text":"plan"},{"id":"b","label":"B","text":"read"}],"correctChoiceID":"a","explanation":"To plan is to prepare in advance."}]}]}
        ```
        """)
        let saved = Date(timeIntervalSince1970: 1_795_900_000)
        var draft = GeneratedEnglishPaper(id: run.id, courseID: schedule.courseID, markdown: try EnglishPaperGeneration.document(paper),
                                          path: "exercise/valid.md", theme: "校园公共服务", completedAt: saved)
        try store.save(draft, id: run.id)
        try archive.finishEnglish(run.id, at: saved)
        let brokenID = UUID()
        let manualID = UUID()
        draft.issue = "校验失败"
        try store.save(draft, id: brokenID)
        draft.issue = nil
        draft.completedAt = saved.addingTimeInterval(60)
        try store.save(draft, id: manualID)
        let manual = AssistantBackgroundTasks.Activity(id: manualID, destination: .init(kind: .englishGeneration, id: manualID),
                                                       state: .complete, detail: nil, startedAt: saved.addingTimeInterval(-120))
        let broken = AssistantBackgroundTasks.Activity(id: brokenID, destination: .init(kind: .englishGeneration, id: brokenID),
                                                       state: .failed, detail: nil, startedAt: saved.addingTimeInterval(120))
        let latest = try XCTUnwrap(GeneratedStudyResult.latest(runs: archive.runs, activities: [broken, manual], store: store))
        XCTAssertEqual(latest.destination.id, manualID)
        XCTAssertEqual(latest.title, "英语练习已生成")
        XCTAssertEqual(latest.body, "校园公共服务 · 1 题")
        let encoded = try JSONEncoder().encode(latest.destination)
        let decoded = try JSONDecoder().decode(AssistantTaskDestination.self, from: encoded)
        XCTAssertEqual(decoded.opensGeneratedPaper, true)
        XCTAssertEqual(decoded.activityDestination, manual.destination)
        XCTAssertNil(GeneratedStudyResult.latest(runs: [run], activities: [broken], store: store))

        var singleQuestion = StudySchedule(courseID: "math", kind: .mathPractice, timeZoneID: "Asia/Shanghai")
        singleQuestion.count = 1
        try archive.configure(singleQuestion)
        let mathRun = try XCTUnwrap(archive.begin(schedule: singleQuestion, day: "2026-11-29", automatic: false))
        let basis = WeeklyPracticeQuestion(title: "连续函数", question: "证明 x² 在闭区间一致连续。", answer: "由一致连续定理。",
                                           reason: "复习一致连续", source: nil)
        let plan = try WeeklyPracticePlan(count: 1, bases: [basis])
        try archive.savePlan(mathRun.id, plan: plan)
        let variant = try plan.accept(.init(slotID: plan.slots[0].id, skill: "复合函数的一致连续性",
                                            change: "改用绝对值函数", question: "证明 $|x|$ 在整个实轴一致连续。",
                                            answer: "由反三角不等式可证。", check: "取 $\\delta=\\epsilon$。"), excluding: [])
        try archive.append(mathRun.id, questions: [variant])
        try archive.finish(mathRun.id, at: saved.addingTimeInterval(180))
        let finishedRuns = try WeeklyPracticeStore(url: directory.appendingPathComponent("weekly.json")).runs
        let mathLatest = try XCTUnwrap(GeneratedStudyResult.latest(runs: finishedRuns, activities: [manual], store: store))
        XCTAssertEqual(mathLatest.destination.id, mathRun.id)
        XCTAssertEqual(mathLatest.title, "数学练习已生成")
        XCTAssertEqual(mathLatest.body, "复合函数的一致连续性 · 1 题")
    }

    func testCourseQuestionsComposeAPrintablePaperWithSeparateAnswers() async throws {
        let renderer = ExercisePDFRenderer()
        let source = #"""
        # 一致连续练习

        ## 题目

        ### 第 1 题

        证明 $f(x)=x^2$ 在 $[0,1]$ 上一致连续。

        ## 参考答案

        ### 第 1 题

        利用 $|x^2-y^2|\leq 2|x-y|$ 得证。
        """#
        let items = try await renderer.questions(in: source)
        let question = try XCTUnwrap(items.first)
        XCTAssertEqual(items.count, 1)
        XCTAssertTrue(question.answer.contains("得证"))
        XCTAssertFalse(question.question.contains("得证"))
        let basis = WeeklyPracticeQuestion(title: question.label, question: question.question, answer: question.answer,
                                           reason: "复习一致连续", source: nil)
        let plan = try WeeklyPracticePlan(count: 3, bases: [basis])
        let variant = try plan.accept(.init(slotID: plan.slots[0].id, skill: "一致连续与复合",
            change: "改用奇偶对称的分段函数", question: "证明 $f(x)=|x|$ 在整个实数轴上一致连续。",
            answer: "由反三角不等式，有 $|f(x)-f(y)|\\leq|x-y|$，因此一致连续。",
            check: "取 $\\delta=\\varepsilon$ 检验定义。"), excluding: [])
        let compiled = try await renderer.compose([variant], title: "每周自习卷", answers: true)
        let pdf = try await renderer.export(compiled, header: false, footer: false)
        let document = try XCTUnwrap(PDFDocument(data: pdf))
        XCTAssertEqual(compiled.questionCount, 1)
        XCTAssertGreaterThanOrEqual(document.pageCount, 2)
        let first = try XCTUnwrap(document.page(at: 0)?.string).precomposedStringWithCompatibilityMapping
        XCTAssertTrue(first.contains("实数轴"))
        XCTAssertFalse(first.contains("不等式"))
        let appendix = (1..<document.pageCount).compactMap { document.page(at: $0)?.string }
            .joined(separator: "\n").precomposedStringWithCompatibilityMapping
        XCTAssertTrue(appendix.contains("不等式"), appendix)
        XCTAssertTrue(appendix.contains("检验"), appendix)
    }

    func testSyncFileIsScopedAndPreservesTwoDeviceAttempts() throws {
        let course = "github:42:main:"
        let source = StudySource(courseID: "phone", kind: "exercise", path: "limits.md", anchor: "study-1", courseKey: course)
        let ref = try XCTUnwrap(QuestionAssessmentReference(source: source, title: "极限", question: "计算极限"))
        var attempt = QuestionAssessment(reference: ref, mastery: .developing)
        attempt.reflection = "先找到等价无穷小，再检查误差阶数。"
        let deviceA = QuestionAssessmentArchive(records: [attempt])
        let deviceB = QuestionAssessmentArchive(records: [.init(reference: ref, mastery: .independent)])
        let wire = try QuestionAssessmentSyncFile.encode(deviceA.merged(with: deviceB), courseKey: course)
        let restored = try QuestionAssessmentSyncFile.decode(wire, courseKey: course)
        XCTAssertEqual(Set(restored.records.map(\.mastery)), [.developing, .independent])
        XCTAssertEqual(restored.records.first { $0.id == attempt.id }?.reflection, attempt.reflection)
        XCTAssertThrowsError(try QuestionAssessmentSyncFile.decode(wire, courseKey: "another-course"))
        XCTAssertFalse(String(decoding: wire, as: UTF8.self).contains("计算极限"))
    }

    func testReaderStatusMatchesTheSavedQuestionVersion() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = QuestionAssessmentWorkspace(url: directory.appendingPathComponent("records.json"))
        let source = StudySource(courseID: "course", kind: "exercise", path: "A.md", anchor: "one", courseKey: "github:1")
        let reference = try XCTUnwrap(QuestionAssessmentReference(source: source, title: "极限", question: "原题"))
        let item = QuestionAssessment(reference: reference, mastery: .developing)
        try workspace.save(item)
        let questions = [
            ReaderAssessmentQuery(id: "saved", label: "极限", request: "原题", anchor: "one"),
            ReaderAssessmentQuery(id: "changed", label: "极限", request: "新版题干", anchor: "one")
        ]
        XCTAssertEqual(workspace.states(courseID: "course", courseKey: "github:1", path: "A.md", questions: questions),
                       ["saved": "部分掌握"])
        try workspace.delete(item.id)
        XCTAssertTrue(workspace.states(courseID: "course", courseKey: "github:1", path: "A.md", questions: questions).isEmpty)
    }
}
