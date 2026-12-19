import XCTest
import AICore
@testable import PracticeCore

final class StudyRecommendationTests: XCTestCase {
    func testHiddenRecommendationsAreExcludedBeforeTakingLimit() {
        let context = StudyRecommendationContext(englishDue: 8, classroomDrafts: 1)
        let result = StudyRecommendationEngine.make(context, limit: 1, excluding: ["english"])
        XCTAssertEqual(result.map(\.action), [.classroom])
    }

    private func store() throws -> PracticeStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        return try PracticeStore(url: url)
    }

    private func dueItem(_ store: PracticeStore, title: String, due: Date) throws -> UUID {
        let id = try store.capture(title: title, question: title, answer: "答案", source: nil)
        try store.update(id) { item in
            item.scheduled = true
            item.card.due = due
        }
        return id
    }

    private func document(_ title: String, path: String = "note.md") -> StudyDocumentRef {
        .init(courseID: "course", kind: "note", path: path, title: title)
    }

    private func setMinutes(_ store: PracticeStore, id: UUID, minutes: Double) throws {
        let card = try XCTUnwrap(store.items.first { $0.id == id }?.card)
        try store.update(id) { item in
            item.reviews = [PracticeReview(date: Date(), grade: 3, previous: card,
                                           evidence: .init(minutes: minutes))]
        }
    }

    func testDueReviewComesFirst() throws {
        let store = try store()
        let now = Date()
        let first = try dueItem(store, title: "第一题", due: now.addingTimeInterval(-7200))
        _ = try dueItem(store, title: "第二题", due: now.addingTimeInterval(-3600))
        let items = store.items
        let result = StudyRecommendationEngine.make(.init(items: items, documents: [document("讲义")], now: now))
        XCTAssertEqual(result.first?.action, .review(first))
        XCTAssertEqual(result.first?.minutes, 5)
        XCTAssertTrue(result.first?.reason.contains("到期") == true)
    }

    func testWeakItemIsRecommendedWhenNothingIsDue() throws {
        let store = try store()
        let now = Date()
        let id = try store.capture(title: "薄弱题", question: "问", answer: "答", source: nil)
        try store.update(id) { $0.mistake = true }
        let result = StudyRecommendationEngine.make(.init(items: store.items, documents: [document("讲义")], now: now))
        XCTAssertEqual(result.first?.action, .review(id))
        XCTAssertTrue(result.first?.reason.contains("没做对") == true)
    }

    func testTimeFilterDropsLongTasksAndFallsBack() throws {
        let store = try store()
        let now = Date()
        let id = try store.capture(title: "旧题", question: "问", answer: "答", source: nil)
        let chapter = document("长章节")
        let result = StudyRecommendationEngine.make(.init(items: store.items, documents: [chapter],
                                                          chaptersDue: [chapter], availableMinutes: 5, now: now))
        XCTAssertTrue(result.allSatisfy { $0.minutes <= 5 })
        XCTAssertEqual(result.first?.action, .review(id))
    }

    func testEnglishAndClassroomCandidatesAppear() throws {
        let now = Date()
        let result = StudyRecommendationEngine.make(.init(englishDue: 12, classroomDrafts: 1, now: now))
        let actions = result.map(\.action)
        XCTAssertTrue(actions.contains(.englishReview))
        XCTAssertTrue(actions.contains(.classroom))
    }

    func testFollowUpObstacleRecommendationRespectsTimeFilter() {
        let now = Date()
        let prompt = StudyFollowUpPrompt(id: "lineage:2026-12-14", title: "导数题", reason: "昨天卡在「选方法」，今天换一道题")
        let full = StudyRecommendationEngine.make(.init(now: now, followUp: prompt))
        guard case .followUp(let id)? = full.first?.action else {
            return XCTFail("应优先推荐卡点练习")
        }
        XCTAssertEqual(id, "lineage:2026-12-14")
        XCTAssertTrue(full.first?.title.contains("导数题") == true)
        XCTAssertTrue(full.first?.reason.contains("选方法") == true)
        let limited = StudyRecommendationEngine.make(.init(availableMinutes: 3, now: now, followUp: prompt))
        XCTAssertFalse(limited.contains { item in
            if case .followUp = item.action { return true }
            return false
        })
    }

    func testEmptyContextSuggestsAddingACourse() {
        let result = StudyRecommendationEngine.make(.init(now: Date()))
        XCTAssertEqual(result.first?.action, .browseCourses)
    }

    func testResultIsLimitedAndUnique() throws {
        let store = try store()
        let now = Date()
        _ = try dueItem(store, title: "题一", due: now.addingTimeInterval(-100))
        _ = try dueItem(store, title: "题二", due: now.addingTimeInterval(-200))
        let documents = [document("甲", path: "a.md"), document("乙", path: "b.md")]
        let result = StudyRecommendationEngine.make(.init(items: store.items, documents: documents,
                                                          englishDue: 3, classroomDrafts: 1, now: now), limit: 3)
        XCTAssertLessThanOrEqual(result.count, 3)
        XCTAssertEqual(Set(result.map(\.id)).count, result.count)
    }

    func testRefreshRotationChangesDueCandidate() throws {
        let store = try store()
        let now = Date()
        let first = try dueItem(store, title: "第一题", due: now.addingTimeInterval(-300))
        let second = try dueItem(store, title: "第二题", due: now.addingTimeInterval(-200))
        let third = try dueItem(store, title: "第三题", due: now.addingTimeInterval(-100))
        let documents = [document("讲义")]
        XCTAssertEqual(StudyRecommendationEngine.make(.init(items: store.items, documents: documents, now: now), limit: 1).first?.action,
                       .review(first))
        XCTAssertEqual(StudyRecommendationEngine.make(.init(items: store.items, documents: documents, now: now, rotation: 1), limit: 1).first?.action,
                       .review(second))
        XCTAssertEqual(StudyRecommendationEngine.make(.init(items: store.items, documents: documents, now: now, rotation: 2), limit: 1).first?.action,
                       .review(third))
    }

    func testNextDocumentFollowsCourseOrderInsteadOfSkippingToSameKind() {
        let note = document("笔记一", path: "a.md")
        let exercise = StudyDocumentRef(courseID: "course", kind: "exercise", path: "b.md", title: "练习")
        let secondNote = document("笔记二", path: "c.md")
        let afterNote = StudyRecommendationEngine.make(.init(
            documents: [note, exercise, secondNote],
            now: Date(),
            currentDocumentKey: note.key), limit: 1)
        XCTAssertEqual(afterNote.first?.action, .openDocument(exercise))

        let skippedRead = StudyRecommendationEngine.make(.init(
            documents: [note, exercise, secondNote],
            recentDocumentKeys: [exercise.key],
            now: Date(),
            currentDocumentKey: note.key), limit: 1)
        XCTAssertEqual(skippedRead.first?.action, .openDocument(secondNote))
    }

    func testDocumentRecommendationsKeepProvidedReadingMinutes() {
        let chapter = StudyDocumentRef(courseID: "course", kind: "note", path: "a.md",
                                       title: "章节回顾", minutes: 7)
        let fromChapter = StudyRecommendationEngine.make(.init(chaptersDue: [chapter], now: Date()), limit: 1)
        XCTAssertEqual(fromChapter.first?.action, .openDocument(chapter))
        XCTAssertEqual(fromChapter.first?.minutes, 7)

        let next = StudyDocumentRef(courseID: "course", kind: "note", path: "b.md",
                                    title: "下一节", minutes: 12)
        let fromDocument = StudyRecommendationEngine.make(.init(documents: [next], now: Date()), limit: 1)
        XCTAssertEqual(fromDocument.first?.action, .openDocument(next))
        XCTAssertEqual(fromDocument.first?.minutes, 12)
    }

    func testNextDocumentFollowsCurrentPosition() {
        let first = document("第一节", path: "a.md")
        let second = document("第二节", path: "b.md")
        let third = document("第三节", path: "c.md")
        let result = StudyRecommendationEngine.make(.init(
            documents: [first, second, third],
            now: Date(),
            currentDocumentKey: second.key), limit: 1)
        XCTAssertEqual(result.first?.action, .openDocument(third))
    }

    func testNextDocumentDisappearsWhenEverythingWasRead() {
        let first = document("第一节", path: "a.md")
        let second = document("第二节", path: "b.md")
        let result = StudyRecommendationEngine.make(.init(
            documents: [first, second],
            recentDocumentKeys: [first.key, second.key],
            now: Date(),
            currentDocumentKey: second.key), limit: 3)
        XCTAssertFalse(result.contains { recommendation in
            if case .openDocument = recommendation.action { return true }
            return false
        })
    }

    func testReviewEstimateUsesRecordedMinutes() throws {
        let store = try store()
        let now = Date()
        let id = try dueItem(store, title: "计时题", due: now.addingTimeInterval(-100))
        let card = try XCTUnwrap(store.items.first { $0.id == id }?.card)
        try store.update(id) { item in
            item.reviews = [
                PracticeReview(date: now.addingTimeInterval(-300), grade: 3, previous: card,
                               evidence: .init(minutes: 12)),
                PracticeReview(date: now.addingTimeInterval(-200), grade: 3, previous: card,
                               evidence: .init(minutes: 14)),
                PracticeReview(date: now.addingTimeInterval(-100), grade: 3, previous: card,
                               evidence: .init(minutes: 20))
            ]
        }
        let result = StudyRecommendationEngine.make(.init(items: store.items, now: now), limit: 1)
        XCTAssertEqual(result.first?.minutes, 14)
    }

    func testFallbackSkipsRemovedItems() throws {
        let store = try store()
        let active = try store.capture(title: "保留题", question: "保留题问", answer: "答", source: nil)
        let removed = try store.capture(title: "已移除", question: "已移除问", answer: "答", source: nil)
        try store.update(removed) { $0.removed = true }
        let result = StudyRecommendationEngine.make(.init(items: store.items, documents: [document("长章节")],
                                                          chaptersDue: [document("长章节")],
                                                          availableMinutes: 5, now: Date()), limit: 1)
        XCTAssertEqual(result.first?.action, .review(active))
    }

    func testTimeFilterChoosesShortDueItemBeforeRotation() throws {
        let store = try store()
        let now = Date()
        let long = try dueItem(store, title: "长题", due: now.addingTimeInterval(-200))
        let short = try dueItem(store, title: "短题", due: now.addingTimeInterval(-100))
        try setMinutes(store, id: long, minutes: 20)
        try setMinutes(store, id: short, minutes: 3)
        let result = StudyRecommendationEngine.make(.init(items: store.items, documents: [document("讲义")],
                                                          availableMinutes: 5, now: now), limit: 1)
        XCTAssertEqual(result.first?.action, .review(short))
        XCTAssertEqual(result.first?.minutes, 3)
    }

    func testEstimateClampsHugeMinutes() throws {
        let store = try store()
        let now = Date()
        let id = try dueItem(store, title: "异常计时", due: now.addingTimeInterval(-100))
        try setMinutes(store, id: id, minutes: 1e19)
        let result = StudyRecommendationEngine.make(.init(items: store.items, now: now), limit: 1)
        XCTAssertEqual(result.first?.action, .review(id))
        XCTAssertEqual(result.first?.minutes, 30)
    }

    func testNotesAllReadFallsBackToExercise() {
        let note = document("笔记", path: "a.md")
        let exercise = StudyDocumentRef(courseID: "course", kind: "exercise", path: "b.md", title: "练习")
        let result = StudyRecommendationEngine.make(.init(
            documents: [note, exercise],
            recentDocumentKeys: [note.key],
            now: Date()), limit: 1)
        XCTAssertEqual(result.first?.action, .openDocument(exercise))
    }

    func testChapterRotationChangesReview() {
        let first = document("第一章", path: "a.md")
        let second = document("第二章", path: "b.md")
        XCTAssertEqual(StudyRecommendationEngine.make(.init(chaptersDue: [first, second], now: Date()), limit: 1).first?.action,
                       .openDocument(first))
        XCTAssertEqual(StudyRecommendationEngine.make(.init(chaptersDue: [first, second], now: Date(), rotation: 1), limit: 1).first?.action,
                       .openDocument(second))
    }

    func testRecommendationsIncludeCourseDocumentAndQuestionContextWithoutRepeatingDueTotal() throws {
        let store = try store()
        let now = Date()
        var source = StudySource(courseID: "course", kind: "exercise",
                                 path: "exercises/ch1/01-函数极限.md", anchor: "q12", courseKey: "course")
        source.questionNumber = 12
        let first = try store.capture(title: "第 12 题",
                                      question: "12. 设函数 $f(x)$ 在区间 $[a,b]$ 上连续，证明存在一点 ξ 来源编号 N3",
                                      answer: "答", source: source)
        var secondSource = source
        secondSource.anchor = "q13"
        secondSource.questionNumber = 13
        let second = try store.capture(title: "第 13 题", question: "13. 求极限", answer: "答", source: secondSource)
        for id in [first, second] {
            try store.update(id) { item in
                item.scheduled = true
                item.card.due = now.addingTimeInterval(-3600)
            }
        }
        let titled = try store.capture(title: "函数极限计算", question: "求函数的极限", answer: "答", source: source)
        try store.update(titled) { $0.mistake = true }
        let context = StudyRecommendationContext(
            items: store.items,
            courseTitles: ["course": "大学数学"],
            documentTitles: ["course:exercise:exercises/ch1/01-函数极限.md": "函数极限"],
            now: now)
        let result = StudyRecommendationEngine.make(context, limit: 4)
        let due = try XCTUnwrap(result.first { $0.action == .review(first) })
        XCTAssertFalse(due.title.contains("大学数学"))
        XCTAssertTrue(due.title.contains("第 12 题"))
        XCTAssertTrue(due.title.contains("设函数"))
        XCTAssertFalse(due.title.contains("来源编号"))
        XCTAssertFalse(due.title.contains("$"))
        XCTAssertFalse(due.title.contains("f(x)"))
        XCTAssertTrue(due.reason.contains("大学数学"))
        XCTAssertTrue(due.reason.contains("函数极限"))
        XCTAssertFalse(due.reason.contains("第 12 题"))
        XCTAssertFalse(due.reason.contains("今天有"))
        let weak = try XCTUnwrap(result.first { $0.action == .review(titled) })
        XCTAssertFalse(weak.title.contains("大学数学"))
        XCTAssertTrue(weak.title.contains("函数极限计算"))
        XCTAssertTrue(weak.reason.contains("大学数学"))
        XCTAssertTrue(weak.reason.contains("函数极限"))
    }
}
