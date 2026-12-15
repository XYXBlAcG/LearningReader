import XCTest
import AICore
import LearningCore
import PencilKit
import PDFKit
import SwiftUI
import UIKit
@testable import LearningReader

final class LearningHomeTests:XCTestCase {
    func testAskReasoningDefaultsToMaximumAndFallsBackWithinModelSupport() {
        let openAI = AIProfile(name: "OpenAI", api: .chatCompletions, model: "m")
        XCTAssertEqual(AIAskReasoning.resolved(rawValue: "", for: openAI), .max)
        XCTAssertEqual(AIAskReasoning.max.reasoning(for: openAI)?.effort, .max)
        XCTAssertEqual(AIAskReasoning.resolved(rawValue: AIAskReasoning.max.rawValue,
                                               for: AIProfile(name: "Gemini", api: .gemini, model: "m")), .high)
        var deepSeek = AIProfile(name: "DeepSeek", api: .chatCompletions, model: "m")
        deepSeek.reasoning = AIReasoning(mode: .deepSeek, effort: .max)
        XCTAssertEqual(AIAskReasoning.options(for: deepSeek), [.service, .none, .low, .high, .max])
        XCTAssertEqual(AIAskReasoning.low.reasoning(for: deepSeek)?.mode, .deepSeek)
        XCTAssertEqual(AIAskReasoning.low.reasoning(for: deepSeek)?.effort, .low)
        XCTAssertNil(AIAskReasoning.service.reasoning(for: deepSeek))
    }

    func testHomeDestinationsAvoidDuplicateCourseAndFilterCourseTools() {
        XCTAssertEqual(HomeDestination.shortcuts(nil), [.assistant, .englishReview, .records, .tools])
        XCTAssertEqual(HomeDestination.shortcuts("courses,englishReview,courses"), [.courses, .englishReview])
        XCTAssertEqual(HomeDestination.courseTools(hasGlossary: false, hasToolbox: false), [])
        XCTAssertEqual(HomeDestination.courseTools(hasGlossary: true, hasToolbox: false), [.glossary])
        XCTAssertEqual(HomeDestination.courseTools(hasGlossary: false, hasToolbox: true), [.toolbox])
    }

    func testHomeAssistantSurfacesApprovalsAndKeepsRunningTasksVisible() {
        let destination = AssistantTaskDestination(kind: .agent, id: UUID())
        let older = AssistantBackgroundTasks.Activity(id: UUID(), destination: destination,
            state: .approval, detail: nil, startedAt: .distantPast, seen: true)
        let newer = AssistantBackgroundTasks.Activity(id: UUID(), destination: destination,
            state: .running, detail: nil, startedAt: .now, seen: true)
        let complete = AssistantBackgroundTasks.Activity(id: UUID(), destination: destination,
            state: .complete, detail: nil, startedAt: .now, seen: true)
        XCTAssertEqual(HomeAssistantSummary.activity(in: [complete, newer, older])?.id, older.id)
        XCTAssertEqual(HomeAssistantSummary.activity(in: [complete, newer])?.id, newer.id)
        XCTAssertNil(HomeAssistantSummary.activity(in: [complete]))
    }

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

    func testHomeReadingSummaryFiltersChaptersByCourse() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var store = try LearningJournalStore(url: url)
        let math = LearningLocation(courseKey: "github:1", courseID: "math", kind: "note", path: "a.md", title: "数学")
        let english = LearningLocation(courseKey: "github:2", courseID: "english", kind: "note", path: "b.md", title: "英语")
        try store.schedule(math, date: Date(timeIntervalSince1970: 100))
        try store.schedule(english, date: Date(timeIntervalSince1970: 200))

        let summary = HomeReadingSummary(archive: store.archive, courseID: "math",
                                         now: Date(timeIntervalSince1970: 300))
        XCTAssertEqual(summary.chapters.map(\.source.courseID), ["math"])
    }

    private func documentPaths(_ nodes: [CourseNavigationNode]) -> [String] {
        nodes.flatMap { node in
            (node.item.map { [$0.target.path] } ?? []) + documentPaths(node.children ?? [])
        }
    }
}

extension LearningHomeTests {
    @MainActor
    func testHandwrittenNotesPersistRenameAndDelete() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=HandwrittenNoteStore(directory:root)
        let note=try XCTUnwrap(store.create())
        store.rename(note.id,title:"我的手写笔记")
        let page=try XCTUnwrap(note.pages.first)
        store.saveDrawing(PKDrawing(),for:note.id,page:page.id)
        let loaded=HandwrittenNoteStore(directory:root)
        XCTAssertEqual(loaded.notes.first?.id,note.id)
        XCTAssertEqual(loaded.notes.first?.title,"我的手写笔记")
        loaded.delete(try XCTUnwrap(loaded.notes.first))
        XCTAssertTrue(HandwrittenNoteStore(directory:root).notes.isEmpty)
    }

    @MainActor
    func testHandwrittenNotePagesKeepTemplatesAndDrawings() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=HandwrittenNoteStore(directory:root)
        let note=try XCTUnwrap(store.create(template:.lined,size:.a4,color:.cream))
        let first=try XCTUnwrap(note.pages.first)
        let second=try XCTUnwrap(store.addPage(to:note.id,after:first.id,template:.grid,width:first.width,height:first.height,color:.white))
        store.updatePage(noteID:note.id,pageID:second.id,template:.cornell,color:.dark)
        store.saveDrawing(PKDrawing(),for:note.id,page:second.id)
        let loaded=try XCTUnwrap(HandwrittenNoteStore(directory:root).notes.first)
        XCTAssertEqual(loaded.pages.count,2)
        XCTAssertEqual(loaded.pages[0].template,.lined)
        XCTAssertEqual(loaded.pages[0].color,.cream)
        XCTAssertEqual(loaded.pages[1].template,.cornell)
        XCTAssertEqual(loaded.pages[1].color,.dark)
        XCTAssertEqual(loaded.pages[1].width,first.width)
        XCTAssertEqual(loaded.pages[1].height,first.height)
    }

    @MainActor
    func testHandwrittenNoteEditorBuildsCanvas() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=HandwrittenNoteStore(directory:root)
        let note=try XCTUnwrap(store.create())
        let controller=UIHostingController(rootView:HandwrittenNoteEditor(noteID:note.id,store:store,onClose:{},onDelete:{}))
        let window=UIWindow(frame:CGRect(x:0,y:0,width:1024,height:1366))
        window.rootViewController=controller
        window.isHidden=false
        controller.view.frame=window.bounds
        controller.view.layoutIfNeeded()
        RunLoop.main.run(until:Date().addingTimeInterval(0.3))
        XCTAssertNotNil(controller.view)
        window.isHidden=true
    }

    @MainActor
    func testAgentNotesPersistUpdateAppendAndSearch() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=AgentNoteStore(directory:root)
        let note=try XCTUnwrap(store.create(title:"极限",body:"定义"))
        store.append(id:note.id,text:"例题")
        store.update(id:note.id,title:"极限笔记")
        let loaded=AgentNoteStore(directory:root)
        XCTAssertEqual(loaded.notes.first?.title,"极限笔记")
        XCTAssertTrue(loaded.notes.first?.body.contains("例题") == true)
        XCTAssertEqual(loaded.search("极限").count,1)
        loaded.delete(try XCTUnwrap(loaded.notes.first))
        XCTAssertTrue(AgentNoteStore(directory:root).notes.isEmpty)
    }

    @MainActor
    func testAgentWorkspaceRenders() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let notes=AgentNoteStore(directory:root)
        _=notes.create(title:"极限笔记",body:"## 定义")
        let controller=UIHostingController(rootView:AgentWorkspaceView(notes:notes).environmentObject(AIWorkspace()))
        let window=UIWindow(frame:CGRect(x:0,y:0,width:1024,height:1366))
        window.rootViewController=controller
        window.isHidden=false
        controller.view.frame=window.bounds
        controller.view.layoutIfNeeded()
        RunLoop.main.run(until:Date().addingTimeInterval(0.3))
        XCTAssertNotNil(controller.view)
        window.isHidden=true
    }

    @MainActor
    func testLocalCoursePreviewCreatesSecurityBookmark() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        try Data("# 本地课程\n\n正文".utf8).write(to:root.appendingPathComponent("lesson.md"))
        let model=ReaderModel()
        await model.previewLocal(root,markdown:true,excluding:[])
        let draft=try XCTUnwrap(model.draft)
        XCTAssertEqual(draft.source.localPath,root.standardizedFileURL.resolvingSymlinksInPath().path)
        XCTAssertNotNil(draft.source.localBookmark)
        model.discardDraft()
    }

    @MainActor
    func testHandwrittenNoteExportsPDF() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=HandwrittenNoteStore(directory:root)
        let note=try XCTUnwrap(store.create(template:.grid,size:.a4,color:.white))
        let output=try HandwrittenNoteExporter.export(note:note,store:store)
        let document=try XCTUnwrap(PDFDocument(url:output))
        XCTAssertEqual(document.pageCount,1)
        try? FileManager.default.removeItem(at:output)
    }

    @MainActor
    func testPDFInkExporterProducesAnnotatedPDF() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let document=PDFDocument()
        document.insert(PDFPage(),at:0)
        let store=PDFInkStore(pdfID:UUID(),directory:root)
        let output=try PDFInkExporter.export(document:document,store:store)
        let loaded=try XCTUnwrap(PDFDocument(url:output))
        XCTAssertEqual(loaded.pageCount,1)
        try? FileManager.default.removeItem(at:output)
    }

    func testApprovalRulePolicyBoundaries() {
        XCTAssertTrue(ApprovalRulePolicy.approves(.init(kind:.modify,title:"修改",detail:"",count:1)))
        XCTAssertTrue(ApprovalRulePolicy.approves(.init(kind:.delete,title:"删除",detail:"",count:1)))
        XCTAssertFalse(ApprovalRulePolicy.approves(.init(kind:.delete,title:"批量删除",detail:"",count:2)))
        XCTAssertTrue(ApprovalRulePolicy.approves(.init(kind:.bulkCreate,title:"批量创建",detail:"",count:20)))
        XCTAssertFalse(ApprovalRulePolicy.approves(.init(kind:.bulkCreate,title:"批量创建",detail:"",count:21)))
    }

    func testStoredApprovalModeKeepsRuleBasedSetting() {
        XCTAssertEqual(ApprovalMode(rawValue:"ai"),.rules)
        XCTAssertEqual(ApprovalMode.rules.title,"按规则自动批准")
    }

    func testIntentRouteBridgeRoundTrip() {
        UserDefaults.standard.set(ZhixuIntentRoute.review.rawValue, forKey: ZhixuIntentBridge.routeKey)
        XCTAssertEqual(ZhixuIntentBridge.takePendingRoute(), .review)
        XCTAssertNil(ZhixuIntentBridge.takePendingRoute())
        UserDefaults.standard.set(ZhixuIntentRoute.classroomOrganize.rawValue, forKey: ZhixuIntentBridge.routeKey)
        XCTAssertEqual(ZhixuIntentBridge.takePendingRoute(), .classroomOrganize)
    }

    func testZhixuURLRoutesParseQueries() throws {
        let create=try XCTUnwrap(ZhixuURLRoute(URL(string:"zhixu://note/create?title=A%20B&body=Hello")!))
        guard case .createNote(let title,let body)=create else{return XCTFail("create route")}
        XCTAssertEqual(title,"A B")
        XCTAssertEqual(body,"Hello")
        let run=try XCTUnwrap(ZhixuURLRoute(URL(string:"zhixu://agent/run?command=整理笔记")!))
        guard case .runAgent(let command)=run else{return XCTFail("agent route")}
        XCTAssertEqual(command,"整理笔记")
        XCTAssertNil(ZhixuURLRoute(URL(string:"zhixu://note/append")!))
        XCTAssertNil(ZhixuURLRoute(URL(string:"https://example.org")!))
    }

    func testAgentActionParsesToolCallAndFinish() {
        let call=AgentAction.parse("```json\n{\"thought\":\"先搜索\",\"calls\":[{\"tool\":\"search_notes\",\"arguments\":{\"query\":\"极限\"}}]}\n```")
        XCTAssertEqual(call?.calls.first?.tool,"search_notes")
        XCTAssertEqual(call?.calls.first?.arguments["query"],"极限")
        let finish=AgentAction.parse("{\"done\":true,\"message\":\"完成\"}")
        XCTAssertEqual(finish?.done,true)
        XCTAssertEqual(finish?.message,"完成")
    }

    func testClassroomRoundTripRetainsSourceAndDraftSnapshot() throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:url)}
        let store=try ClassroomStore(root:url)
        var lesson=ClassroomLesson(title:"中值定理",source:nil)
        lesson.keywords="罗尔定理"
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let source = url.appendingPathComponent("lecture.txt")
        try Data("课件原文".utf8).write(to: source)
        let files: [ClassroomCaptureFile] = [.init(url: source, name: "lecture.txt", kind: .text)]
        let packet = try ClassroomInboxPacket(course: nil, date: .now, notes: "", files: files)
        lesson = try store.receive(packet, files: files, in: lesson)
        let attachment = try XCTUnwrap(lesson.attachments.first)
        lesson.drafts=[ClassroomDraft(text:"结论 [S1 p1]",sources:[attachment])]
        try store.save(lesson)
        let loaded=try ClassroomStore(root:url)
        XCTAssertEqual(loaded.lessons.first?.drafts.first?.sources.first?.id,attachment.id)
        XCTAssertEqual(try Data(contentsOf:loaded.file(attachment)),Data("课件原文".utf8))
    }

    func testChapterHideKeyMatchesRecommendationAndKeepsLegacyKey() {
        let source = LearningLocation(courseKey: "github:1", courseID: "course", kind: "note", path: "A.md", title: "极限")
        let review = ChapterReview(source: source, due: .now)
        XCTAssertEqual(review.homeHideKey, "chapter:course:note:A.md")
        XCTAssertEqual(review.legacyHomeHideKey, "chapter:" + review.id.uuidString)
    }
}
