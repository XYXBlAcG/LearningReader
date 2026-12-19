import XCTest
import AICore
import LearningCore
@testable import PracticeCore
@testable import LearningReader

final class ChapterLearningMapTests: XCTestCase {
    private let manifest = CourseManifest(
        schemaVersion: 1, title: "课程", entry: "notes/ch1/01.md",
        sections: [
            .init(kind: .note, path: "notes", title: "讲义"),
            .init(kind: .exercise, path: "exercises", title: "练习")
        ], assets: ["."])
    private let items = [
        CourseNavigationItem(target: .init(kind: .note, path: "notes/ch1/01.md"), label: "第一章"),
        CourseNavigationItem(target: .init(kind: .exercise, path: "exercises/ch1/01.md"), label: "第一章练习")
    ]

    private let noteSource = StudySource(courseID: "course", kind: "note", path: "notes/ch1/01.md", anchor: "", courseKey: "key")
    private let exerciseSource = StudySource(courseID: "course", kind: "exercise", path: "exercises/ch1/01.md", anchor: "q1", courseKey: "key")

    private func assessment(anchor: String, question: String, mastery: QuestionAssessment.Mastery,
                            obstacle: QuestionAssessment.Obstacle? = nil, date: Date) -> QuestionAssessment {
        let source = StudySource(courseID: "course", kind: "exercise",
                                 path: "exercises/ch1/01.md", anchor: anchor, courseKey: "key")
        let reference = QuestionAssessmentReference(source: source, title: "练习 \(anchor)", question: question)!
        return QuestionAssessment(reference: reference, mastery: mastery, obstacle: obstacle, date: date)
    }

    func testMapAggregatesReadingDoubtsAttemptsAndDetailsWithDeduplication() throws {
        let scope = try XCTUnwrap(CourseChapterScope(manifest: manifest, items: items,
            target: .init(kind: .note, path: "notes/ch1/01.md")))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let location = LearningLocation(courseKey: "key", courseID: "course", kind: "note",
                                        path: "notes/ch1/01.md", title: "第一章")
        let archive = LearningArchive(version: 1, deviceID: UUID(), events: [
            LearningEvent(deviceID: UUID(), kind: .opened, source: location, date: now)
        ], chapters: [])

        var weak = assessment(anchor: "q1", question: "第一题", mastery: .unable, obstacle: .method, date: now)
        weak.evidence.error = "没想到换元"
        let independent = assessment(anchor: "q2", question: "第二题", mastery: .independent, date: now)
        let assessments = QuestionAssessmentArchive(records: [weak, independent])

        let store = try PracticeStore(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json"))
        let practiceID = try store.capture(title: "第一题练习", question: "第一题", answer: "答",
                                           source: exerciseSource)
        try store.update(practiceID) {
            $0.mistake = true
            $0.favorite = true
        }
        var annotation = CourseAnnotation(source: exerciseSource, quote: "这里为什么不对？")
        annotation.note = "为什么这一步可以这样做？"
        var plain = CourseAnnotation(source: noteSource, quote: "重点")
        plain.note = "复习时看"
        let study = StudySummary(id: UUID(), title: "第一题讲解", updatedAt: now, source: noteSource,
                                 questionDigest: "digest", searchText: "第一题讲解")
        let lesson = ClassroomLesson(title: "第一节课", source: location, date: now)
        let chat = HomeChatStore.Entry(id: UUID(), title: "讨论第一题", updatedAt: now, source: noteSource)
        let runSource = QuestionAssessmentReference(source: exerciseSource, title: "第一题", question: "第一题")!
        let runItem = WeeklyPracticeQuestion(title: "第一题", question: "第一题", answer: "答", reason: "", source: runSource)
        let run = WeeklyPracticeRun(id: UUID(), taskID: UUID(), courseID: "course", period: "2026-12-14",
                                    state: .ready, mode: .variants, issue: nil, questions: [runItem],
                                    completedAt: now, questionedQuestionIDs: [runItem.id])

        let map = ChapterLearningMap(courseID: "course", courseKey: "key", scope: scope,
                                     readerTarget: ReaderDocumentTarget(kind: .note, path: "notes/ch1/01.md"),
                                     journal: archive, assessments: assessments,
                                     practiceItems: store.items, annotations: [annotation, plain],
                                     studies: [study], lessons: [lesson], weeklyRuns: [run],
                                     homeChats: [chat], questionTotal: 4)

        XCTAssertEqual(map.documents.first(where: { $0.kind == DocumentKind.note })?.state, ChapterLearningMap.ReadingState.reading)
        XCTAssertEqual(map.documents.first(where: { $0.kind == DocumentKind.exercise })?.state, ChapterLearningMap.ReadingState.unread)
        XCTAssertEqual(map.documents.first(where: { $0.kind == DocumentKind.exercise })?.doubtCount, 2)
        XCTAssertEqual(map.doubtCount, 2)
        XCTAssertEqual(map.weakCount, 1)
        XCTAssertEqual(map.weakDetails.count, map.weakCount)
        XCTAssertEqual(map.doubtDetails.count, map.doubtCount)
        XCTAssertEqual(map.attemptedCount, 2)
        XCTAssertEqual(map.questionTotal, 4)
        XCTAssertEqual(map.documents.first(where: { $0.kind == DocumentKind.exercise })?.attemptedCount, 2)

        let kinds = Set(map.details.map(\.kind))
        XCTAssertTrue(kinds.contains(.annotation))
        XCTAssertTrue(kinds.contains(.study))
        XCTAssertTrue(kinds.contains(.aiChat))
        XCTAssertTrue(kinds.contains(.classroom))
        XCTAssertTrue(kinds.contains(.weekly))
        XCTAssertTrue(kinds.contains(.assessment))
        XCTAssertTrue(kinds.contains(.favorite))
        XCTAssertTrue(kinds.contains(.mistake))
        XCTAssertTrue(kinds.contains(.doubt))
        XCTAssertEqual(map.details(of: .annotation).count, 2)
        XCTAssertEqual(map.details(of: .assessment).map(\.title), ["练习 q1"])
        XCTAssertEqual(map.weakDetails.count, 1)
        XCTAssertTrue(map.details(of: .assessment).first?.subtitle?.contains("选方法") == true)
        XCTAssertNotNil(map.details.first { $0.kind == .study }?.route)
        XCTAssertEqual(map.details.first { $0.kind == .study }?.route, .study(study.id))
        XCTAssertEqual(map.details.first { $0.kind == .aiChat }?.route, .homeChat(chat.id))
    }

    func testHomeChatSourcePersistsAndOldIndexWithoutSourceDecodes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        struct LegacyEntry: Codable { let id: UUID; let title: String; let updatedAt: Date }
        let legacy = LegacyEntry(id: UUID(), title: "旧讨论", updatedAt: Date(timeIntervalSince1970: 1_800_000_000))
        struct LegacyIndex: Codable { let selected: UUID?; let entries: [LegacyEntry] }
        let data = try JSONEncoder().encode(LegacyIndex(selected: nil, entries: [legacy]))
        try data.write(to: root.appendingPathComponent("home-chats.json"))
        let store = HomeChatStore(root: root)
        var index = try store.loadIndex()
        XCTAssertEqual(index.entries.map(\.id), [legacy.id])
        XCTAssertNil(index.entries.first?.source)

        let material = AIMaterial(title: "新问题", text: "新问题正文", source: noteSource)
        let record = StudyRecord(material: material, initial: try material.message(), system: "助教", action: .home)
        let draft = AIConversationDraft(profileID: UUID(), record: record)
        try store.save(draft, in: &index)
        try store.select(index)
        let reloaded = try store.loadIndex()
        XCTAssertEqual(reloaded.entries.first { $0.id == record.id }?.source, noteSource)
    }
}

final class GlobalSearchFormattingTests: XCTestCase {
    func testCleanRemovesMarkdownButKeepsMath() {
        let raw = "### 3(6)\n\n计算 $\\lim_{x\\to 0} \\frac{\\sin x}{x}$ 的值\n- 要点：**先化简**，`再代入`"
        let cleaned = SearchResultText.clean(raw)
        XCTAssertFalse(cleaned.contains("###"))
        XCTAssertFalse(cleaned.contains("**"))
        XCTAssertFalse(cleaned.contains("`"))
        XCTAssertTrue(cleaned.contains("$\\lim_{x\\to 0} \\frac{\\sin x}{x}$"))
        XCTAssertTrue(cleaned.contains("要点：先化简，再代入"))
    }

    func testSnippetKeepsFormulaBoundary() {
        let raw = "已知函数 $f(x)=\\frac{1}{1+x^2}$ 在区间上的单调性与极限，请说明理由。"
        let snippet = SearchResultText.snippet(raw, matching: "极限", maxLength: 18)
        XCTAssertNotNil(snippet)
        XCTAssertTrue(snippet?.contains("极限") == true)
        XCTAssertEqual(snippet?.filter { $0 == "$" }.count, 2)
    }

    func testStudyHeadlineUsesFullQuestionWhenTitleTruncatesFormula() {
        let question = "设 $A_n=\\frac{1}{n+1}+\\cdots+\\frac{1}{2n}$，证明 $A_n$ 收敛并求极限。"
        let title = "设 $A_n=\\frac{1}{n+1}+\\cdots+\\frac{1}{2n}$，证明 $"
        let record = StudySummary(id: UUID(), title: title, updatedAt: Date(), source: nil,
                                  questionDigest: "digest", searchText: question, question: question)
        XCTAssertEqual(SearchResultText.studyHeadline(record), question)
        XCTAssertTrue(SearchResultText.hasBalancedDollars(SearchResultText.studyHeadline(record)))
    }

    func testReviewSnippetSkipsTitleAndPrefersQueryMatch() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try PracticeStore(url: url)
        let id = try store.capture(title: "第 2 题", question: "### 2. 求极限\n\n计算极限",
                                   answer: "原式 $=1$", source: nil)
        try store.update(id) { $0.notes = "易错：忘记讨论符号" }
        let item = try XCTUnwrap(store.items.first)
        let title = SearchResultText.reviewTitle(item)
        XCTAssertEqual(title, "第 2 题")
        let snippet = SearchResultText.reviewSnippet(item, query: "易错", title: title)
        XCTAssertTrue(snippet?.contains("易错") == true)
        let fallback = SearchResultText.reviewSnippet(item, query: "不存在", title: title)
        XCTAssertFalse(fallback?.contains("###") == true)
        XCTAssertFalse(fallback == "第 2 题")
    }
}
