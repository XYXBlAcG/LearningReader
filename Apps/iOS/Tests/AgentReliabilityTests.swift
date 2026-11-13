import XCTest
import AICore
import PencilKit
@testable import LearningReader

final class AgentReliabilityTests:XCTestCase {
    @MainActor func testCorruptNotesCannotBeOverwrittenByCreate()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:root)}
        let url=root.appendingPathComponent("notes.json"),data=Data("broken".utf8)
        try data.write(to:url)
        let store=AgentNoteStore(directory:root)
        XCTAssertNil(store.create(title:"新笔记",body:"正文"))
        XCTAssertEqual(try Data(contentsOf:url),data)
        XCTAssertNotNil(store.issue)
    }
    @MainActor func testFailedSaveDoesNotPublishUnsavedNote()throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:url)}
        try Data().write(to:url)
        let store=AgentNoteStore(directory:url.appendingPathComponent("child"))
        XCTAssertNil(store.create(title:"未保存",body:"正文"));XCTAssertTrue(store.notes.isEmpty)
    }
    func testMalformedRemoteIsNotAnEmptyLibrary()throws {
        XCTAssertThrowsError(try SyncDecoding.payload(Data("{".utf8)))
        XCTAssertThrowsError(try SyncDecoding.manifest(Data("{}".utf8)))
        XCTAssertTrue(try SyncDecoding.payload(nil).annotations.isEmpty)
    }
    func testDeletedChapterDoesNotReappearFromRemote()throws {
        let source=LearningLocation(courseKey:"c",courseID:"c",kind:"note",path:"a.md",title:"章节")
        var old=SyncPayload();old.journal.chapters=[ChapterReview(source:source,due:Date())]
        let local=SyncPayload().recordingDeletions(since:old)
        XCTAssertTrue(local.merged(with:old).journal.chapters.isEmpty)
        XCTAssertTrue(old.merged(with:local).journal.chapters.isEmpty)
    }
}

extension AgentReliabilityTests {
    @MainActor func testAgentListsExactEmptyCourseCountAndRejectsInventedPaths() async throws {
        let tools=AgentToolWorkspace(),model=ReaderModel(),ai=AIWorkspace()
        let classroom=ClassroomWorkspace(),journal=LearningJournal()
        tools.connect(model:model,ai:ai,classroom:classroom,journal:journal)
        let value=await tools.execute(tool:"list_courses",arguments:[:])
        let result=try XCTUnwrap(value)
        let json=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(result.utf8)) as? [String:Any])
        XCTAssertEqual(json["total"] as? Int,0)
        XCTAssertTrue(json["nextOffset"] is NSNull)
        let missing=await tools.execute(tool:"read_file",arguments:["courseID":"invented","path":"lesson.md"])
        XCTAssertTrue(missing?.contains("失败")==true)
    }
}

extension AgentReliabilityTests {
    func testNumericToolPaginationArgumentsAreAccepted(){
        let action=AgentAction.parse(#"{"tool":"list_files","arguments":{"offset":20,"limit":10}}"#)
        XCTAssertEqual(action?.arguments?["offset"],"20")
        XCTAssertNil(AgentAction.parse(#"{"tool":"list_files","arguments":{"offset":[]}}"#))
    }
    @MainActor func testCorruptHandwrittenLibraryIsNotReplaced()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:root)}
        let file=root.appendingPathComponent("notes.json"),data=Data("bad".utf8);try data.write(to:file)
        let store=HandwrittenNoteStore(directory:root)
        XCTAssertNil(store.create());XCTAssertNotNil(store.issue)
        XCTAssertEqual(try Data(contentsOf:file),data)
    }
}


extension AgentReliabilityTests {
    func testClassroomMergeKeepsNewerDraftInBothDirections(){
        var lesson=ClassroomLesson(title:"课堂")
        lesson.updatedAt=Date(timeIntervalSince1970:10)
        lesson.drafts=[ClassroomDraft(text:"旧内容",sources:[])]
        var newer=lesson
        newer.updatedAt=Date(timeIntervalSince1970:20)
        newer.drafts[0].text="已核对内容"
        newer.drafts[0].confirmed=true
        var local=SyncPayload(),remote=SyncPayload()
        local.lessons=[lesson];remote.lessons=[newer]
        XCTAssertEqual(local.merged(with:remote).lessons.first?.drafts.first?.text,"已核对内容")
        XCTAssertEqual(remote.merged(with:local).lessons.first?.drafts.first?.text,"已核对内容")
        XCTAssertEqual(local.merged(with:remote).lessons.first?.drafts.first?.confirmed,true)
    }
}


extension AgentReliabilityTests {
    @MainActor func testCorruptPDFInkCannotBeOverwritten()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:root)}
        let file=root.appendingPathComponent("0.drawing"),data=Data("bad ink".utf8)
        try data.write(to:file)
        let store=PDFInkStore(pdfID:UUID(),directory:root)
        _=store.drawing(page:0)
        store.save(PKDrawing(),page:0)
        XCTAssertEqual(try Data(contentsOf:file),data)
        XCTAssertNotNil(store.issue)
    }
}
