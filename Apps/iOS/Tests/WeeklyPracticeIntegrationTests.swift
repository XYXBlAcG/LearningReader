import XCTest
import PDFKit
import SwiftUI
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

    func testLatestReadyMathPaperSkipsDraftsAndEnglishPapers() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("weekly.json")
        let store = try WeeklyPracticeStore(url: url)
        let schedule = StudySchedule(courseID: "math", kind: .mathPaper, timeZoneID: "Asia/Shanghai")
        try store.configure(schedule)
        func finishMath(day: String) throws -> WeeklyPracticeRun {
            let run = try XCTUnwrap(store.begin(schedule: schedule, day: day, automatic: false))
            let basis = WeeklyPracticeQuestion(title: "题", question: "题干", answer: "答案", reason: "理由", source: nil)
            let plan = try WeeklyPracticePlan(count: 1, bases: [basis])
            try store.savePlan(run.id, plan: plan)
            let variant = try plan.accept(.init(slotID: plan.slots[0].id, skill: "技能", change: "改动",
                                                question: "新题 " + day, answer: "新答案", check: "核对"), excluding: [])
            try store.append(run.id, questions: [variant])
            try store.finish(run.id)
            return try XCTUnwrap(store.runs.first { $0.id == run.id })
        }
        let older = try finishMath(day: "2026-12-07")
        let newer = try finishMath(day: "2026-12-08")
        _ = try store.begin(schedule: schedule, day: "2026-12-09", automatic: false)
        let english = StudySchedule(courseID: "english", kind: .englishPaper, timeZoneID: "Asia/Shanghai")
        try store.configure(english)
        let englishRun = try XCTUnwrap(store.begin(schedule: english, day: "2026-12-10", automatic: false))
        try store.finishEnglish(englishRun.id)
        let latest = try XCTUnwrap(WeeklyPracticeWorkspace(url: url).latestReadyMathRun)
        XCTAssertEqual(latest.id, newer.id)
        XCTAssertNotEqual(latest.id, older.id)
    }

    func testPaperExportIncludesEverySelfAssessmentAndLinkedSourceEvidence() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try WeeklyPracticeStore(url: directory.appendingPathComponent("weekly.json"))
        let schedule = StudySchedule(courseID: "math", kind: .mathPaper, timeZoneID: "Asia/Shanghai")
        try store.configure(schedule)
        let run = try XCTUnwrap(store.begin(schedule: schedule, day: "2026-12-07", automatic: false))
        let source = StudySource(courseID: "math", kind: "exercise", path: "连续函数.md", anchor: "one", courseKey: "math")
        let sourceReference = try XCTUnwrap(QuestionAssessmentReference(source: source, title: "一致连续", question: "证明 $x^2$ 在 $[0,1]$ 上一致连续。"))
        var sourceAttempt = QuestionAssessment(reference: sourceReference, mastery: .unable, firstStep: .stuck,
                                               obstacle: .method, date: Date(timeIntervalSince1970: 1_795_000_000))
        sourceAttempt.evidence.hintLevel = 4
        sourceAttempt.reflection = "完全没想到用 $|x^2-y^2|$ 分解。"
        let basis = WeeklyPracticeQuestion(title: "一致连续", question: sourceReference.title + "原题",
                                           answer: "利用平方差分解。", reason: "回顾一致连续的定义与估计",
                                           source: sourceReference, evidenceIDs: [sourceAttempt.id])
        let plan = try WeeklyPracticePlan(count: 1, bases: [basis])
        try store.savePlan(run.id, plan: plan)
        let variant = try plan.accept(.init(slotID: plan.slots[0].id, skill: "绝对值函数的一致连续",
                                            change: "把平方函数换成绝对值函数", question: "证明 $f(x)=|x|$ 在实数轴上一致连续。",
                                            answer: "由反三角不等式得到 $|f(x)-f(y)|\\leq|x-y|$。", check: "取 $\\delta=\\varepsilon$。"),
                                   excluding: [])
        try store.append(run.id, questions: [variant])
        try store.finish(run.id, at: Date(timeIntervalSince1970: 1_795_100_000))
        let finished = try XCTUnwrap(store.runs.first { $0.id == run.id })
        let reference = try XCTUnwrap(finished.assessmentReference(for: try XCTUnwrap(finished.visibleQuestions.first)))
        var attempt = QuestionAssessment(reference: reference, mastery: .developing, firstStep: .prompted,
                                         obstacle: .reasoning, date: Date(timeIntervalSince1970: 1_795_200_000))
        attempt.duration = .fiveTo15
        attempt.evidence = .init(firstStepIndependent: false, hintLevel: 2, resultCorrect: true, proofComplete: false,
                                 minutes: 9.5, error: "没有写清取 $\\delta$ 的依据。")
        attempt.reflection = "知道要用反三角不等式，但没写出取 $\\delta$ 的过程。"
        let markdown = WeeklyPracticeAnalysis.markdown(run: finished, title: "数学试卷",
                                                       assessments: .init(records: [sourceAttempt, attempt]))
        XCTAssertTrue(markdown.contains("# 数学试卷与作答自评"))
        XCTAssertTrue(markdown.contains("证明 $f(x)=|x|$ 在实数轴上一致连续。"))
        XCTAssertTrue(markdown.contains("参考答案"))
        XCTAssertTrue(markdown.contains("知道要用反三角不等式"))
        XCTAssertTrue(markdown.contains("没有写清取 $\\delta$ 的依据"))
        XCTAssertTrue(markdown.contains("选题依据自评"))
        XCTAssertTrue(markdown.contains("完全没想到用 $|x^2-y^2|$ 分解"))
        XCTAssertTrue(markdown.contains("原题来源"))
        XCTAssertEqual(markdown.components(separatedBy: "### 自评记录").count - 1, 1)
    }

    func testPaperReportUsesLatestAssessmentForWeakAndUnassessedQuestions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try WeeklyPracticeStore(url: directory.appendingPathComponent("weekly.json"))
        let schedule = StudySchedule(courseID: "math", kind: .mathPaper, timeZoneID: "Asia/Shanghai")
        try store.configure(schedule)
        let run = try XCTUnwrap(store.begin(schedule: schedule, day: "2026-12-07", automatic: false))
        let source = StudySource(courseID: "math", kind: "exercise", path: "连续函数.md", anchor: "one", courseKey: "math")
        let sourceReference = try XCTUnwrap(QuestionAssessmentReference(source: source, title: "一致连续", question: "证明一致连续。"))
        let basis = WeeklyPracticeQuestion(title: "一致连续", question: "证明一致连续。", answer: "答案", reason: "复习",
                                           source: sourceReference)
        let plan = try WeeklyPracticePlan(count: 4, bases: [basis])
        try store.savePlan(run.id, plan: plan)
        let stems = ["证明常数函数一致连续。", "证明线性函数一致连续。", "证明正弦函数一致连续。", "证明指数函数在闭区间一致连续。"]
        let variants = try plan.slots.enumerated().map { index, slot in
            try plan.accept(.init(slotID: slot.id, skill: "一致连续第 \(index + 1) 题", change: "改变函数",
                                  question: stems[index], answer: "变式答案 \(index + 1)", check: "核对"), excluding: [])
        }
        try store.append(run.id, questions: variants)
        try store.finish(run.id)
        let finished = try XCTUnwrap(store.runs.first { $0.id == run.id })
        let questions = finished.visibleQuestions
        XCTAssertEqual(questions.count, 4)
        let references = try questions.map { try XCTUnwrap(finished.assessmentReference(for: $0)) }
        let older = QuestionAssessment(reference: references[0], mastery: .independent,
                                       date: Date(timeIntervalSince1970: 1_795_200_000))
        let latest = QuestionAssessment(reference: references[0], mastery: .developing, firstStep: .prompted,
                                        obstacle: .reasoning, date: Date(timeIntervalSince1970: 1_795_300_000))
        let independent = QuestionAssessment(reference: references[1], mastery: .independent,
                                             date: Date(timeIntervalSince1970: 1_795_200_000))
        let unable = QuestionAssessment(reference: references[2], mastery: .unable, firstStep: .stuck,
                                        obstacle: .calculation, date: Date(timeIntervalSince1970: 1_795_200_000))
        let report = WeeklyPracticeReport(run: finished,
                                          assessments: .init(records: [latest, older, independent, unable]))
        XCTAssertEqual(report.questionCount, 4)
        XCTAssertEqual(report.assessedCount, 3)
        XCTAssertEqual(report.attemptCount, 4)
        XCTAssertEqual(report.masteryCount(.independent), 1)
        XCTAssertEqual(report.masteryCount(.developing), 1)
        XCTAssertEqual(report.masteryCount(.unable), 1)
        XCTAssertEqual(report.weakEntries.map(\.index), [3, 1])
        XCTAssertEqual(report.weakEntries.first?.latest?.mastery, .unable)
        XCTAssertEqual(report.unassessedEntries.map(\.index), [4])
        XCTAssertEqual(report.obstacleCounts.map(\.obstacle), [.reasoning, .calculation])
        XCTAssertEqual(report.obstacleCounts.map(\.count), [1, 1])
        XCTAssertEqual(finished.finishedAt, finished.completedAt)
        let dismissedAt = Date(timeIntervalSince1970: 1_795_400_000)
        try store.dismiss(finished.id, at: dismissedAt)
        XCTAssertEqual(store.runs.first { $0.id == run.id }?.finishedAt, dismissedAt)
    }

    func testPaperAskMaterialIncludesOnlyRequestedContext() throws {
        let reference = try XCTUnwrap(QuestionAssessmentReference(
            source: .init(courseID: "math", kind: "exercise", path: "A.md", anchor: "one"), title: "绝对值", question: "证明绝对值函数一致连续。"))
        let item = WeeklyPracticeQuestion(title: "绝对值函数", question: "证明 $f(x)=|x|$ 一致连续。",
                                          answer: "由反三角不等式可证。", reason: "复习", source: reference)
        let full = WeeklyPracticeAsk.material(title: "数学试卷", item: item, index: 2, includeAnswer: true,
                                              focus: "取 $\\delta=\\varepsilon$ 这一步", source: reference.source)
        XCTAssertTrue(full.text.contains("重点段落（请优先讲解）"))
        XCTAssertTrue(full.text.contains("> 取 $\\delta=\\varepsilon$ 这一步"))
        XCTAssertTrue(full.text.contains("参考答案"))
        XCTAssertTrue(full.text.contains("由反三角不等式可证"))
        XCTAssertEqual(full.title, "数学试卷 · 第 2 题")
        let minimal = WeeklyPracticeAsk.material(title: "数学试卷", item: item, index: 2, includeAnswer: false,
                                                 focus: "  ", source: nil)
        XCTAssertFalse(minimal.text.contains("参考答案"))
        XCTAssertFalse(minimal.text.contains("由反三角不等式可证"))
        XCTAssertFalse(minimal.text.contains("重点段落"))
        XCTAssertNil(minimal.source)
        XCTAssertEqual(WeeklyPracticeAsk.suggestions(hasFocus: true).first, "重点讲讲我标出的这一段")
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
        let plan = try WeeklyPracticePlan(count: 4, bases: [basis])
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

    func testQuickAssessmentReusesOneAttemptAndUndoRestoresIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = QuestionAssessmentWorkspace(url: directory.appendingPathComponent("records.json"))
        let source = StudySource(courseID: "course", kind: "exercise", path: "A.md", anchor: "one", courseKey: "github:1")
        let reference = try XCTUnwrap(QuestionAssessmentReference(source: source, title: "极限", question: "原题"))

        let started = Date(timeIntervalSince1970: 1_700_000_000)
        let first = try workspace.quickSave(reference, mastery: .developing, firstStep: .prompted, now: started)
        XCTAssertEqual(workspace.latest(for: reference)?.mastery, .developing)
        XCTAssertEqual(workspace.latest(for: reference)?.date, started)
        XCTAssertEqual(workspace.archive.attempts(for: reference).count, 1)

        let later = started.addingTimeInterval(3_600)
        let second = try workspace.quickSave(reference, mastery: .unable, firstStep: .stuck,
                                             obstacle: .method, now: later)
        XCTAssertEqual(workspace.latest(for: reference)?.mastery, .unable)
        XCTAssertEqual(workspace.latest(for: reference)?.obstacle, .method)
        XCTAssertEqual(workspace.latest(for: reference)?.date, later)
        XCTAssertEqual(workspace.archive.matching(since: started.addingTimeInterval(1_800)).count, 1)
        XCTAssertEqual(workspace.archive.attempts(for: reference).count, 1)

        try workspace.revert(second)
        XCTAssertEqual(workspace.latest(for: reference)?.mastery, .developing)
        XCTAssertEqual(workspace.latest(for: reference)?.date, started)
        XCTAssertNil(workspace.latest(for: reference)?.obstacle)

        try workspace.revert(first)
        XCTAssertNil(workspace.latest(for: reference))
    }

    func testQuickAssessmentBarRenders() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = QuestionAssessmentWorkspace(url: directory.appendingPathComponent("records.json"))
        let source = StudySource(courseID: "course", kind: "exercise", path: "A.md", anchor: "one", courseKey: "github:1")
        let reference = try XCTUnwrap(QuestionAssessmentReference(source: source, title: "极限", question: "原题"))

        func render(_ bar: QuickAssessmentBar, name: String) throws {
            let controller = UIHostingController(rootView: bar
                .frame(width: 360)
                .padding(16)
                .background(Color(uiColor: .systemBackground)))
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 392, height: 260))
            window.rootViewController = controller
            window.isHidden = false
            controller.view.frame = window.bounds
            controller.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let renderer = UIGraphicsImageRenderer(bounds: controller.view.bounds)
            let image = renderer.image { context in controller.view.layer.render(in: context.cgContext) }
            XCTAssertGreaterThan(try XCTUnwrap(image.pngData()).count, 1000)
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
            window.isHidden = true
        }

        try render(QuickAssessmentBar(reference: reference, workspace: workspace, issue: .constant(nil)),
                   name: "QuickAssessment-default")
        try workspace.quickSave(reference, mastery: .developing, firstStep: .prompted, obstacle: .method)
        XCTAssertEqual(workspace.latest(for: reference)?.mastery, .developing)
        try render(QuickAssessmentBar(reference: reference, workspace: workspace, issue: .constant(nil)),
                   name: "QuickAssessment-selected")
    }

    func testFollowUpRunStaysVisibleOnHomeWithoutRecurringScheduleAndCanComplete() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("weekly.json")
        let store = try WeeklyPracticeStore(url: url)
        let source = StudySource(courseID: "math", kind: "exercise", path: "连续函数.md", anchor: "one", courseKey: "math")
        let reference = try XCTUnwrap(QuestionAssessmentReference(source: source, title: "一致连续",
                                                                  question: "证明 $x^2$ 在 $[0,1]$ 上一致连续。"))
        let basis = WeeklyPracticeQuestion(title: "一致连续", question: reference.title + "原题",
                                           answer: "利用平方差分解。", reason: "针对上次卡点「选方法」",
                                           source: reference,
                                           target: PracticeTarget(obstacle: .method, firstStep: .stuck))
        let createdAt = Date(timeIntervalSince1970: 1_795_400_000)
        let followUp = try JSONDecoder().decode(PracticeFollowUp.self, from: JSONEncoder().encode(
            FollowUpFixture(id: UUID(), source: reference, lineageKey: reference.questionKey, obstacle: .method,
                            error: nil, reflection: "没想到用平方差分解。", hintLevel: 2, firstStep: .stuck,
                            evidenceIDs: [], originRunID: nil, originDay: "2026-12-14", day: "2026-12-15",
                            createdAt: createdAt, basis: basis)))
        var schedule = StudySchedule(courseID: "math", kind: .mathPractice, timeZoneID: "Asia/Shanghai")
        schedule.count = 1
        schedule.scope = basis.title
        let run = try XCTUnwrap(store.beginFollowUp(followUp, schedule: schedule))
        XCTAssertEqual(run.state, .retry)
        XCTAssertTrue(store.schedules.isEmpty)

        let workspace = WeeklyPracticeWorkspace(url: url)
        XCTAssertTrue(workspace.schedules.isEmpty)
        XCTAssertEqual(workspace.homeRuns.map(\.id), [run.id])
        XCTAssertEqual(workspace.homeRuns.first?.state, .retry)

        let reopened = WeeklyPracticeWorkspace(url: url)
        XCTAssertTrue(reopened.schedules.isEmpty)
        XCTAssertEqual(reopened.homeRuns.map(\.id), [run.id])
        XCTAssertEqual(reopened.homeRuns.first?.followUp?.id, followUp.id)

        let readyAt = Date(timeIntervalSince1970: 1_795_500_000)
        try store.updateProgress(run.id) { current in
            current.state = .ready
            current.issue = nil
            current.completedAt = readyAt
        }
        let updated = WeeklyPracticeWorkspace(url: url)
        let homeRun = try XCTUnwrap(updated.homeRuns.first)
        XCTAssertEqual(homeRun.id, run.id)
        XCTAssertEqual(homeRun.state, .ready)
        XCTAssertTrue(updated.complete(homeRun))
        XCTAssertTrue(updated.homeRuns.isEmpty)
        XCTAssertTrue(WeeklyPracticeWorkspace(url: url).homeRuns.isEmpty)
        XCTAssertTrue(store.schedules.isEmpty)
    }
}

private struct FollowUpFixture: Encodable {
    let id: UUID
    let source: QuestionAssessmentReference
    let lineageKey: String
    let obstacle: QuestionAssessment.Obstacle
    let error: String?
    let reflection: String?
    let hintLevel: Int?
    let firstStep: QuestionAssessment.FirstStep?
    let evidenceIDs: [UUID]
    let originRunID: UUID?
    let originDay: String
    let day: String
    let createdAt: Date
    let basis: WeeklyPracticeQuestion
}
