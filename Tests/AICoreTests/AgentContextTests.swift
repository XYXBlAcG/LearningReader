import XCTest
@testable import AICore

final class AgentContextTests:XCTestCase {
    func testOnlyUnifiedCreationIsAdvertisedAndRequiresTypedDestination() throws {
        let definitions = Set(AgentToolDefinition.all.map(\.name))
        XCTAssertTrue(definitions.contains("create_content"))
        XCTAssertTrue(definitions.isDisjoint(with: ["create_note", "create_exercise", "create_flashcard", "create_course_exercise", "publish_staged_exercise"]))
        let note = ["kind": "note", "destination": "personal", "title": "代换", "body": "正文"]
        XCTAssertNoThrow(try AgentToolDefinition.validate(name: "create_content", arguments: note))
        XCTAssertThrowsError(try AgentToolDefinition.validate(name: "create_content", arguments: note.merging(["destination": "course"]) { _, new in new }))
        XCTAssertThrowsError(try AgentToolDefinition.validate(name: "create_content", arguments: note.merging(["artifactID": UUID().uuidString]) { _, new in new }))
        let old = AgentContentRequest.canonicalToolCall(.init(tool: "create_note", arguments: ["title": "笔记", "body": "正文"]))
        XCTAssertEqual(old.tool, "create_content")
        XCTAssertEqual(old.arguments["kind"], "note")
    }

    func testTwelveLargeReadsStayWithinBudgetAndKeepGoalAndReferences()throws {
        var context=AgentContext(command:"根据学习记录创建一致连续的五道难题与答案")
        for index in 0..<12 {
            context.append(tool:"read_file",arguments:["path":"lesson-\(index).md","offset":"0"],outcome:.ok("{\"content\":\""+String(repeating:"一致连续",count:4000)+"\",\"nextOffset\":12000}"))
            let messages=try context.messages(system:"system",maximumBytes:16000)
            XCTAssertLessThanOrEqual(messages.reduce(6){$0+$1.text.utf8.count},16000)
            XCTAssertEqual(messages.first?.role,.user)
            XCTAssertEqual(messages.last?.role,.user)
            XCTAssertTrue(messages.first?.text.contains("五道难题")==true)
        }
        let messages=try context.messages(system:"system",maximumBytes:16000)
        XCTAssertTrue(messages.map(\.text).joined().contains("lesson-0.md"))
        XCTAssertEqual(context.exchanges.count,12)
        XCTAssertTrue(try context.readResult(id:context.exchanges[0].id,offset:12000,limit:100).contains("一致连续"))
    }
    func testCheckpointRetainsCreatedIDAndDoesNotReplayWritingArguments()throws {
        var context=AgentContext(command:"创建习题")
        context.append(tool:"create_exercise",arguments:["title":"难题","question":String(repeating:"题目",count:5000),"answer":"答案"],outcome:.ok(#"{"id":"created-uuid","verification":"unverified"}"#))
        for i in 0..<12{context.append(tool:"list_files",arguments:[:],outcome:.ok("{\"total\":\(i)}"))}
        let text=try context.messages(system:"",maximumBytes:10000).map(\.text).joined()
        XCTAssertTrue(text.contains("created-uuid"));XCTAssertFalse(text.contains(String(repeating:"题目",count:100)))
        let restored=try JSONDecoder().decode(AgentContext.self,from:JSONEncoder().encode(context))
        XCTAssertEqual(restored.id,context.id);XCTAssertEqual(restored.exchanges.count,13)
    }
    func testResumeSkipsSuccessfulWritesButAllowsFailedWrites() throws {
        let applied = AgentToolCall(tool: "append_note", arguments: ["id": "note-id", "text": "新推导"])
        let failed = AgentToolCall(tool: "append_note", arguments: ["id": "note-id", "text": "未保存的推导"])
        var context = AgentContext(command: "补充笔记")
        context.append(tool: applied.tool, arguments: applied.arguments, outcome: .ok("已追加"))
        context.append(tool: failed.tool, arguments: failed.arguments, outcome: .error("保存失败"))
        let restored = try JSONDecoder().decode(AgentContext.self, from: JSONEncoder().encode(context))
        XCTAssertEqual(restored.writeAlreadyResolved(applied, skipCompleted: true), .ok)
        XCTAssertNil(restored.writeAlreadyResolved(failed, skipCompleted: true))
        XCTAssertNil(restored.writeAlreadyResolved(applied, skipCompleted: false))
    }
    func testGoalTooLargeFailsInsteadOfSilentlyDiscardingIt(){
        XCTAssertThrowsError(try AgentContext(command:String(repeating:"目标",count:10000)).messages(system:"system",maximumBytes:1000))
    }
    func testErrorOutcomeStaysFailedInCheckpoint()throws{
        var context=AgentContext(command:"读取")
        context.append(tool:"read_file",arguments:["path":"missing.md"],outcome:.error("未找到该文件"))
        XCTAssertEqual(context.exchanges.first?.status,.error)
        let text=try context.messages(system:"",maximumBytes:10000).map(\.text).joined()
        XCTAssertTrue(text.contains("\"ok\":false"))
        XCTAssertTrue(text.contains("未找到该文件"))
    }
    func testOperationIDIsStableForTaskAndCall(){
        let taskID=UUID()
        XCTAssertEqual(AgentOperationID.uuid(taskID:taskID,callID:"call_1"),AgentOperationID.uuid(taskID:taskID,callID:"call_1"))
        XCTAssertNotEqual(AgentOperationID.uuid(taskID:taskID,callID:"call_1"),AgentOperationID.uuid(taskID:taskID,callID:"call_2"))
    }
    func testRequestSessionHeaderIsStableWhenSerializedAgain()throws {
        let profile=AIProfile(name:"OpenCode",provider:.openCodeGo,baseURL:"https://opencode.ai/zen/go/v1",model:"deepseek-flash-1017")
        let request=AIRequest(profile:profile,key:"fixture",system:"",messages:[.init(role:.user,text:"hi")])
        XCTAssertEqual(try request.urlRequest().value(forHTTPHeaderField:"x-opencode-session"),try request.urlRequest().value(forHTTPHeaderField:"x-opencode-session"))
        XCTAssertTrue(try request.urlRequest().value(forHTTPHeaderField:"User-Agent")?.hasPrefix("Zhixu/")==true)
    }
}

extension AgentContextTests {
    func testToolRegistryRejectsInvalidPaginationAndKeepsRequiredArguments(){
        XCTAssertThrowsError(try AgentToolDefinition.validate(name:"read_file",arguments:[:]))
        XCTAssertThrowsError(try AgentToolDefinition.validate(name:"list_files",arguments:["offset":"-1"]))
        XCTAssertThrowsError(try AgentToolDefinition.validate(name:"create_exercise",arguments:["title":"题目"]))
        XCTAssertNoThrow(try AgentToolDefinition.validate(name:"read_file",arguments:["path":"a.md","offset":"2000"]))
    }
    func testRetryIsLimitedAndDoesNotRetryAuthorizationOrCancellation(){
        XCTAssertTrue(AgentRetryPolicy.permits(URLError(.timedOut),attempt:0))
        XCTAssertFalse(AgentRetryPolicy.permits(URLError(.timedOut),attempt:1))
        XCTAssertFalse(AgentRetryPolicy.permits(URLError(.cancelled),attempt:0))
        XCTAssertFalse(AgentRetryPolicy.permits(AIError.service(401),attempt:0))
        XCTAssertFalse(AgentRetryPolicy.permits(AIError.service(429),attempt:0))
    }
}
extension AgentContextTests {
    func testConversationHistoryRespectsMessageAndByteLimits()throws {
        var context=AgentContext(command:"本轮目标")
        for i in 0..<24{context.append(tool:"list_notes",arguments:[:],outcome:.ok("结果 \(i)"))}
        let history=(0..<12).map{AIMessage(role:.user,text:"历史 \($0) "+String(repeating:"上下文",count:1000))}
        let messages=try context.messages(system:"规则",maximumBytes:20_000,history:history)
        XCTAssertLessThanOrEqual(messages.count,AIInputBudget.maximumMessages)
        XCTAssertLessThanOrEqual(messages.reduce(0){$0+$1.text.utf8.count}+"规则".utf8.count,20_000)
        XCTAssertTrue(messages.contains{$0.text.contains("本轮目标")})
        XCTAssertFalse(try AgentContext(command:"另一个会话").messages(system:"规则",maximumBytes:20_000).contains{$0.text.contains("历史")})
    }
}
