import XCTest
import AICore
import LearningCore
@testable import LearningReader

final class AgentPublicationTests:XCTestCase {
    @MainActor func testFailedPublishRetainsOutputAndRetryCreatesCourseFile()async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let course=root.appendingPathComponent("course")
        for path in ["lessons","数学练习"]{try FileManager.default.createDirectory(at:course.appendingPathComponent(path),withIntermediateDirectories:true)}
        for (path,body) in ["README.md":"# 数学","lessons/a.md":"# 一致连续\n\n定义","数学练习/a.md":"# 原有题目"] {try Data(body.utf8).write(to:course.appendingPathComponent(path))}
        let manifest=CourseManifest(schemaVersion:1,title:"数学",entry:"README.md",sections:[.init(kind:.note,path:"lessons",title:"笔记"),.init(kind:.exercise,path:"数学练习",title:"习题")],assets:[])
        try JSONEncoder().encode(manifest).write(to:course.appendingPathComponent("course.json"))
        let model=ReaderModel(directory:root.appendingPathComponent("model"))
        await model.previewLocal(course,markdown:false,excluding:[]);XCTAssertNotNil(model.draft)
        await model.acceptDraft()
        for _ in 0..<500{if !model.syncing{break};try await Task.sleep(for:.milliseconds(10))}
        let courseID=try XCTUnwrap(model.selected?.id)
        let previous=UserDefaults.standard.string(forKey:"agentApprovalMode")
        UserDefaults.standard.set(ApprovalMode.all.rawValue,forKey:"agentApprovalMode")
        defer{if let previous{UserDefaults.standard.set(previous,forKey:"agentApprovalMode")}else{UserDefaults.standard.removeObject(forKey:"agentApprovalMode")}}
        let tools=AgentToolWorkspace(draftsURL:root.appendingPathComponent("agent/exercises.json"))
        let ai=AIWorkspace(),classroom=ClassroomWorkspace(),journal=LearningJournal()
        tools.connect(model:model,ai:ai,classroom:classroom,journal:journal)
        let indexed = try tools.staging.stage(id: UUID(), title: "积分练习", body: "正文只供明确读取")
        let listing = await tools.execute(tool: "list_user_data", arguments: ["query": "练习", "limit": "50"])
        XCTAssertEqual(listing?.status, .ok)
        XCTAssertTrue(listing?.output.contains(indexed.id.uuidString) == true)
        XCTAssertFalse(listing?.output.contains(indexed.body) == true)
        let detail = await tools.execute(tool: "read_user_data", arguments: ["type": "staged_outputs", "id": indexed.id.uuidString])
        XCTAssertTrue(detail?.output.contains(indexed.body) == true)
        let search = await tools.execute(tool: "search_course", arguments: ["courseID": courseID, "query": "一致连续"])
        XCTAssertTrue(search?.output.contains("一致连续") == true)
        let operationID=UUID()
        let failure=await tools.execute(tool:"create_content",arguments:["kind":"exercise","destination":"course","courseID":courseID,"targetPath":"不存在的分组/题目.md","title":"一致连续五题","question":"求证 $f$ 一致连续。","answer":"完整答案"],operationID:operationID)
        XCTAssertEqual(failure?.status,.error)
        XCTAssertEqual(try tools.staging.read(operationID).title,"一致连续五题")
        XCTAssertTrue(failure?.output.contains(operationID.uuidString)==true)
        let target="数学练习/微积分/02-02-极限/03-连续性/一致连续较难五题.md"
        let arguments=["kind":"exercise","destination":"course","courseID":courseID,"targetPath":target,"artifactID":operationID.uuidString]
        let success=await tools.execute(tool:"create_content",arguments:arguments)
        XCTAssertEqual(success?.status,.ok,success?.output ?? "")
        XCTAssertEqual(try String(contentsOf:course.appendingPathComponent(target),encoding:.utf8),try tools.staging.read(operationID).body)
        XCTAssertTrue(model.snapshot?.course.documents.contains(where:{$0.kind == .exercise && $0.path==target})==true)
        let duplicate=await tools.execute(tool:"create_content",arguments:arguments)
        XCTAssertEqual(duplicate?.status,.ok)
        XCTAssertTrue(duplicate?.output.contains("\"duplicate\":true")==true)
        let conflict=try tools.staging.stage(id:UUID(),title:"不同",body:"不同正文")
        let blocked=await tools.execute(tool:"publish_staged_exercise",arguments:["courseID":courseID,"targetPath":target,"artifactID":conflict.id.uuidString])
        XCTAssertEqual(blocked?.status,.error)
        XCTAssertEqual(try String(contentsOf:course.appendingPathComponent(target),encoding:.utf8),try tools.staging.read(operationID).body)
        let files=try await model.localCourseFiles(try XCTUnwrap(model.selected))
        let file=try XCTUnwrap(files.first{$0.path==target})
        let renamed="数学练习/移动.md"
        try await model.moveLocalCourseFile(file,source:try XCTUnwrap(model.selected),to:renamed)
        XCTAssertTrue(FileManager.default.fileExists(atPath:course.appendingPathComponent(renamed).path))
        let movedFiles=try await model.localCourseFiles(try XCTUnwrap(model.selected))
        try await model.deleteLocalCourseFile(try XCTUnwrap(movedFiles.first{$0.path==renamed}),source:try XCTUnwrap(model.selected))
        let remaining=try await model.localCourseFiles(try XCTUnwrap(model.selected))
        do{try await model.deleteLocalCourseFile(try XCTUnwrap(remaining.first),source:try XCTUnwrap(model.selected));XCTFail("an empty required section should be rejected")}catch{}
        XCTAssertEqual(try String(contentsOf:course.appendingPathComponent("数学练习/a.md"),encoding:.utf8),"# 原有题目")
    }
}

extension AgentPublicationTests {
    @MainActor func testStageOldFailedCallWithoutRegeneratingContent()async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        var context=AgentContext(command:"恢复旧输出")
        let question=String(repeating:"一致连续难题\n",count:1000),answer="原始答案的最后一句"
        context.append(id:"failed-call",tool:"create_exercise",arguments:["title":"五道难题","question":question,"answer":answer,"path":"新文件.md"],outcome:.error("习题来源路径不存在"))
        let workspace=AgentToolWorkspace(draftsURL:root.appendingPathComponent("exercises.json"))
        let toolbox=AgentToolbox(taskID:context.id,notes:AgentNoteStore(directory:root.appendingPathComponent("notes")),state:AgentRunState(),workspace:workspace,context:{context},setPhase:{_ in})
        let output=await toolbox.execute(tool:"stage_output",arguments:["fromCallID":"failed-call"],callID:"stage-recovery")
        XCTAssertEqual(output.status,.ok)
        let result=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(output.output.utf8)) as? [String:Any])
        let id=try XCTUnwrap(UUID(uuidString:try XCTUnwrap(result["artifactID"] as? String)))
        let restored=try workspace.staging.read(id)
        XCTAssertTrue(restored.body.contains(question));XCTAssertTrue(restored.body.contains(answer))
        XCTAssertLessThan(output.output.utf8.count,1000)
    }
}
