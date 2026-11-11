import XCTest
import LearningCore
@testable import LearningReader

final class LearningHomeTests:XCTestCase {
    func testPreviewRemovesSyntaxWithoutDeletingLiteralHashes() {
        XCTAssertEqual(NotificationPreview.text("# 题目\n\n**求导** [提示](https://example.org)\n\nC# 与 $x^2$"),"题目 求导 提示 C# 与 $x^2$")
    }
    func testDailyReadingKeepsLatestOpenPerChapter() {
        var archive=LearningArchive()
        let first=LearningLocation(courseKey:"github:1:main:",courseID:"local",kind:"note",path:"chapter.md",title:"章节")
        let second=LearningLocation(courseKey:"github:1:main:",courseID:"local",kind:"note",path:"other.md",title:"其他")
        let start=Date(timeIntervalSince1970:1000),end=Date(timeIntervalSince1970:2000)
        archive.events=[
            LearningEvent(deviceID:UUID(),kind:.opened,source:first,date:Date(timeIntervalSince1970:1100)),
            LearningEvent(deviceID:UUID(),kind:.opened,source:first,date:Date(timeIntervalSince1970:1500)),
            LearningEvent(deviceID:UUID(),kind:.opened,source:second,date:Date(timeIntervalSince1970:1200)),
            LearningEvent(deviceID:UUID(),kind:.opened,source:second,date:Date(timeIntervalSince1970:900))
        ]
        let events=archive.uniqueOpened(on:DateInterval(start:start,end:end))
        XCTAssertEqual(events.map(\.source.path),["chapter.md","other.md"])
        XCTAssertEqual(events.first?.date,Date(timeIntervalSince1970:1500))
    }
    func testCatalogVisibilityHidesExactDocumentWithoutHidingSiblings() {
        var value = CatalogVisibility()
        value.hiddenDocuments.insert("note:lessons/limits.md")
        XCTAssertTrue(value.hides(path: "lessons/limits.md", kind: "note"))
        XCTAssertFalse(value.hides(path: "lessons/derivative.md", kind: "note"))
        XCTAssertFalse(value.hides(path: "lessons/limits.md", kind: "exercise"))
    }

    func testCatalogVisibilityHidesSectionPrefixAndFolderPrefix() {
        var value = CatalogVisibility()
        value.hiddenSections.insert("note:lessons")
        XCTAssertTrue(value.hides(path: "lessons/limits.md", kind: "note"))
        XCTAssertFalse(value.hides(path: "exercises/limits.md", kind: "exercise"))
        value = CatalogVisibility()
        value.hiddenPaths.insert("lessons/chapter-1")
        XCTAssertTrue(value.hides(path: "lessons/chapter-1/limits.md", kind: "note"))
        XCTAssertFalse(value.hides(path: "lessons/chapter-2/limits.md", kind: "note"))
    }

    func testCatalogVisibilityDecodesLegacyPayload() throws {
        let data = Data(#"{"hiddenSections":["note:lessons"],"hiddenPaths":[]}"#.utf8)
        let value = try JSONDecoder().decode(CatalogVisibility.self, from: data)
        XCTAssertTrue(value.hiddenDocuments.isEmpty)
        XCTAssertTrue(value.hides(path: "lessons/limits.md", kind: "note"))
    }

    func testCatalogVisibilityFiltersNoteDocumentsAndFolders() throws {
        let data = Data(#"{"notes":[{"path":"数学笔记/概率论/a.md","label":"A"},{"path":"数学笔记/微积分/b.md","label":"B"}],"exercises":[]}"#.utf8)
        let tree = try CourseNavigationIndex(data: data).tree(kind: .note, sectionRoot: "数学笔记")
        var value = CatalogVisibility()
        value.hiddenDocuments.insert("note:数学笔记/概率论/a.md")
        XCTAssertEqual(documentPaths(value.filter(tree, kind: .note)), ["数学笔记/微积分/b.md"])
        value = CatalogVisibility()
        value.hiddenPaths.insert("数学笔记/概率论")
        XCTAssertEqual(documentPaths(value.filter(tree, kind: .note)), ["数学笔记/微积分/b.md"])
    }

    func testAIStudyItemValidatorAcceptsValidJSONAndDropsUnverifiedQuote() throws {
        let raw = #"{"items":[{"kind":"question","title":"极限","question":"求极限","answer":"答案为 1","sourceQuote":"题干"},{"kind":"knowledge","title":"定义","question":"什么是连续？","answer":"连续的定义","sourceQuote":"不存在的原文"}]}"#
        let items = try AIStudyItemValidator.parse(raw, sourceText: "这是题干和连续的定义")
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].sourceQuote, "题干")
        XCTAssertNil(items[1].sourceQuote)
    }

    func testAIStudyItemValidatorRejectsDuplicateAndEmpty() {
        let duplicate = #"{"items":[{"kind":"question","title":"A","question":"Q","answer":"A"},{"kind":"question","title":"B","question":"Q","answer":"B"}]}"#
        XCTAssertThrowsError(try AIStudyItemValidator.parse(duplicate, sourceText: ""))
        let empty = #"{"items":[{"kind":"question","title":"A","question":"","answer":"A"}]}"#
        XCTAssertThrowsError(try AIStudyItemValidator.parse(empty, sourceText: ""))
    }

    func testHomeLayoutDecodesLegacyCalendarKey() throws {
        let data = Data(#"{"order":["askAI","review"],"hidden":["review"],"showCalendar":false}"#.utf8)
        let layout = try JSONDecoder().decode(HomeLayout.self, from: data)
        XCTAssertEqual(layout.order, [.askAI, .review])
        XCTAssertEqual(layout.hidden, Set([.review]))
    }

    func testJournalRoundTripAndChapterReviewHasOneIdentity() throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:url)}
        var store=try LearningJournalStore(url:url)
        let source=LearningLocation(courseKey:"github:1:main:",courseID:"local",kind:"note",path:"chapter.md",title:"章节")
        try store.schedule(source,date:Date(timeIntervalSince1970:200))
        try store.schedule(source,date:Date(timeIntervalSince1970:300))
        store=try LearningJournalStore(url:url)
        XCTAssertEqual(store.archive.chapters.count,1)
        XCTAssertEqual(store.archive.chapters[0].due,Date(timeIntervalSince1970:300))
        try store.complete(store.archive.chapters[0].id,at:Date(timeIntervalSince1970:400))
        XCTAssertTrue(store.archive.chapters.isEmpty)
        XCTAssertEqual(try LearningJournalStore(url:url).archive.events.count,1)
    }

    private func documentPaths(_ nodes: [CourseNavigationNode]) -> [String] {
        nodes.flatMap { node in
            (node.item.map { [$0.target.path] } ?? []) + documentPaths(node.children ?? [])
        }
    }
}

extension LearningHomeTests {
    func testClassroomRoundTripRetainsSourceAndDraftSnapshot() throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:url)}
        let store=try ClassroomStore(root:url)
        var lesson=ClassroomLesson(title:"中值定理",source:nil)
        lesson.keywords="罗尔定理"
        let attachment=try store.importData(Data("课件原文".utf8),name:"lecture.txt",kind:.text)
        lesson.attachments=[attachment]
        lesson.drafts=[ClassroomDraft(text:"结论 [S1 p1]",sources:[attachment])]
        try store.save(lesson)
        let loaded=try ClassroomStore(root:url)
        XCTAssertEqual(loaded.lessons.first?.drafts.first?.sources.first?.id,attachment.id)
        XCTAssertEqual(try Data(contentsOf:loaded.file(attachment)),Data("课件原文".utf8))
    }
}
