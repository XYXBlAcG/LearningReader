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
        XCTAssertEqual(result.status,.ok)
        let json=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(result.output.utf8)) as? [String:Any])
        XCTAssertEqual(json["total"] as? Int,0)
        XCTAssertTrue(json["nextOffset"] is NSNull)
        let missing=await tools.execute(tool:"read_file",arguments:["courseID":"invented","path":"lesson.md"])
        XCTAssertEqual(missing?.status,.error)
    }
}

extension AgentReliabilityTests {
    @MainActor func testToolboxDispatchesEveryScope()async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let notes=AgentNoteStore(directory:root)
        XCTAssertNotNil(notes.create(title:"第一篇",body:"正文"))
        var history=AgentContext(command:"测试")
        history.append(id:"call_1",tool:"list_notes",arguments:[:],outcome:.ok("result-call_1"))
        let toolbox=AgentToolbox(taskID:UUID(),notes:notes,state:AgentRunState(),workspace:AgentToolWorkspace(),context:{history},setPhase:{_ in})
        XCTAssertEqual(toolbox.toolCount,AgentToolDefinition.all.count)
        let listed=await toolbox.execute(tool:"list_notes",arguments:[:],callID:"call_0")
        XCTAssertEqual(listed.status,.ok)
        let created=await toolbox.execute(tool:"create_note",arguments:["title":"第二篇","body":"正文"],callID:"call_1")
        XCTAssertEqual(created.status,.ok);XCTAssertEqual(notes.notes.count,2)
        let repeated=await toolbox.execute(tool:"create_note",arguments:["title":"第二篇","body":"正文"],callID:"call_1")
        XCTAssertEqual(repeated.status,.ok);XCTAssertEqual(notes.notes.count,2)
        let replayed=await toolbox.execute(tool:"create_note",arguments:["title":"第二篇","body":"正文"],callID:"call_2")
        XCTAssertEqual(replayed.status,.ok);XCTAssertEqual(notes.notes.count,2)
        let context=await toolbox.execute(tool:"read_tool_result",arguments:["id":"call_1"],callID:"call_2")
        XCTAssertEqual(context.status,.ok);XCTAssertTrue(context.output.contains("result-call_1"))
        let workspace=await toolbox.execute(tool:"get_library_overview",arguments:[:],callID:"call_3")
        XCTAssertEqual(workspace.status,.error);XCTAssertTrue(workspace.output.contains("资料工作区"))
        let missing=await toolbox.execute(tool:"missing",arguments:[:],callID:"call_4")
        XCTAssertEqual(missing.status,.error)
    }

    @MainActor func testNoteAppendIsIdempotentForOperation()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=AgentNoteStore(directory:root)
        let note=try XCTUnwrap(store.create(title:"笔记",body:"正文"))
        let taskA=UUID(),taskB=UUID()
        let operationA=AgentOperationID.uuid(taskID:taskA,callID:"call_1").uuidString
        let operationB=AgentOperationID.uuid(taskID:taskB,callID:"call_1").uuidString
        XCTAssertNotNil(store.append(id:note.id,text:"追加",operationID:operationA))
        XCTAssertNotNil(store.append(id:note.id,text:"追加",operationID:operationA))
        XCTAssertNotNil(store.append(id:note.id,text:"另一任务",operationID:operationB))
        XCTAssertEqual(store.notes.first?.body,"正文\n\n追加\n\n另一任务")
    }

    @MainActor func testExerciseDraftIsIdempotentForOperation()async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let previous=UserDefaults.standard.string(forKey:"agentApprovalMode")
        UserDefaults.standard.set(ApprovalMode.all.rawValue,forKey:"agentApprovalMode")
        defer{
            if let previous {UserDefaults.standard.set(previous,forKey:"agentApprovalMode")}
            else {UserDefaults.standard.removeObject(forKey:"agentApprovalMode")}
        }
        let tools=AgentToolWorkspace(draftsURL:root.appendingPathComponent("exercises.json"))
        let model=ReaderModel(),ai=AIWorkspace(),classroom=ClassroomWorkspace(),journal=LearningJournal()
        tools.connect(model:model,ai:ai,classroom:classroom,journal:journal)
        let operationID=UUID(),arguments=["title":"题目","question":"问题","answer":"答案"]
        let first=await tools.execute(tool:"create_exercise",arguments:arguments,operationID:operationID)
        let second=await tools.execute(tool:"create_exercise",arguments:arguments,operationID:operationID)
        XCTAssertEqual(first?.status,.ok);XCTAssertEqual(second?.status,.ok)
        XCTAssertEqual(try tools.drafts().count,1)
        let flashcard = await tools.execute(tool: "create_content", arguments: [
            "kind": "flashcard", "destination": "personal", "title": "概念",
            "question": "什么是一致连续？", "answer": "在整个定义域上使用同一个控制量。",
        ])
        XCTAssertEqual(flashcard?.status, .ok)
        XCTAssertEqual(Set(try tools.drafts().map(\.kind)), ["knowledge", "question"])
    }

    func testNumericToolPaginationArgumentsAreAccepted(){
        let action=AgentAction.parse(#"{"calls":[{"tool":"list_files","arguments":{"offset":20,"limit":10}}]}"#)
        XCTAssertEqual(action?.calls.first?.arguments["offset"],"20")
        XCTAssertNil(AgentAction.parse(#"{"calls":[{"tool":"list_files","arguments":{"offset":[]}}]}"#))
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
