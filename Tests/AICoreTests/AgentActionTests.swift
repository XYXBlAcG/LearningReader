import XCTest
@testable import AICore

final class AgentActionTests:XCTestCase {
    func testReportedPersonalDataSearchBatch() throws {
        let action = try AgentAction.decode(#"{"calls":[{"arguments":{"limit":"10","offset":"0"},"tool":"list_courses"},{"arguments":{"courseID":"174bced3bbc453b88558d2e4ade68d405f78e222a6b127dea624e594e58b47ef","limit":"20","offset":"0","query":"积分"},"tool":"search_course"},{"arguments":{"limit":"10","offset":"0","query":"练习"},"tool":"list_user_data"}]}"#)
        XCTAssertEqual(action.calls.map(\.tool), ["list_courses", "search_course", "list_user_data"])
        for call in action.calls { try AgentToolDefinition.validate(name: call.tool, arguments: call.arguments) }
    }

    func testValidEnvelopeKeepsPerToolValidationSeparate() throws {
        let action = try AgentAction.decode(#"{"calls":[{"tool":"list_courses"},{"tool":"create_content","arguments":{"kind":"exercise","destination":"personal","title":"题目"}}]}"#)
        XCTAssertNoThrow(try AgentToolDefinition.validate(name: action.calls[0].tool, arguments: action.calls[0].arguments))
        XCTAssertThrowsError(try AgentToolDefinition.validate(name: action.calls[1].tool, arguments: action.calls[1].arguments)) { error in
            XCTAssertTrue(error.localizedDescription.contains("question"))
        }
    }

    func testAgentRequestEnablesJSONModeWithoutChangingNormalChat()throws {
        let profile=AIProfile(name:"OpenCode",provider:.openCodeGo,baseURL:"https://opencode.ai/inference/go/openai/v1",model:"deepseek-v4.1-flash")
        let messages=[AIMessage(role:.user,text:"只输出 JSON")]
        let constrained=try AIRequest(profile:profile,key:"fixture",system:"JSON",messages:messages,responseFormat:.jsonObject).urlRequest()
        let object=try XCTUnwrap(JSONSerialization.jsonObject(with:constrained.httpBody!) as? [String:Any])
        XCTAssertEqual((object["response_format"] as? [String:String])?["type"],"json_object")
        let normal=try AIRequest(profile:profile,key:"fixture",system:"教学",messages:messages).urlRequest()
        XCTAssertNil((try JSONSerialization.jsonObject(with:normal.httpBody!) as? [String:Any])?["response_format"])
    }
    func testValidBatchAndNumericArgumentsAreDecoded()throws {
        let value=try AgentAction.decode(#"{"calls":[{"tool":"list_files","arguments":{"offset":20,"limit":10}},{"tool":"list_courses","arguments":{}}]}"#)
        XCTAssertEqual(value.calls.map(\.tool),["list_files","list_courses"])
        XCTAssertEqual(value.calls.first?.arguments["offset"],"20")
        XCTAssertEqual(try AgentAction.decode("```json\n{\"done\":true,\"message\":\"完成\"}\n```").message,"完成")
    }
    func testBatchIsLimitedAndEmptyCallsAreRejected(){
        let calls=(0..<5).map{_ in #"{"tool":"list_courses","arguments":{}}"#}.joined(separator:",")
        XCTAssertThrowsError(try AgentAction.decode("{\"calls\":[\(calls)]}")){XCTAssertEqual(($0 as? AgentActionError)?.rawValue,"tooManyCalls")}
        XCTAssertThrowsError(try AgentAction.decode(#"{"calls":[]}"#))
    }
    func testNarrativeAndMultipleObjectsAreRejectedInsteadOfGuessed(){
        for value in ["我会先了解你的学习情况。",#"{"calls":[{"tool":"list_courses"}]} {"done":true,"message":"完成"}"#,"前言 {\"done\":true,\"message\":\"完成\"} 结尾"] {
            XCTAssertThrowsError(try AgentAction.decode(value))
        }
    }
    func testInvalidActionShapeDoesNotBecomeSuccessfulCompletion(){
        for value in ["{}",#"{"done":true}"#,#"{"done":true,"message":"完成","tool":"delete_note","arguments":{"id":"a"}}"#,#"{"tool":"create_exercise","arguments":{"title":"题目"}}"#,#"{"calls":[{"tool":"list_files","arguments":{"offset":[]}}]}"#,#"{"calls":[{"tool":"list_courses"}],"tool":"list_courses"}"#,#"{"done":true,"message":"完成","calls":[{"tool":"list_courses"}]}"#] {
            XCTAssertThrowsError(try AgentAction.decode(value))
        }
    }
}

extension AgentActionTests {
    func testResponsesUsesTextFormatAndDoesNotSendChatCompletionFields()throws {
        let profile=AIProfile(name:"OpenCode",provider:.openCodeGo,api:.responses,baseURL:"https://opencode.ai/inference/go/openai/v1",model:"deepseek-v4.1-flash")
        let request=try AIRequest(profile:profile,key:"fixture",system:"只输出 JSON",messages:[.init(role:.user,text:"列出课程")],sessionID:"same-task",responseFormat:.jsonObject).urlRequest()
        let body=try XCTUnwrap(JSONSerialization.jsonObject(with:request.httpBody!) as? [String:Any])
        let text=try XCTUnwrap(body["text"] as? [String:Any])
        XCTAssertEqual((text["format"] as? [String:String])?["type"],"json_object")
        XCTAssertNil(body["response_format"]);XCTAssertNil(body["messages"])
        XCTAssertNotNil(body["input"])
        XCTAssertEqual(request.url?.path,"/inference/go/openai/v1/responses")
        XCTAssertEqual(request.value(forHTTPHeaderField:"x-opencode-session"),"ses_same-task")
    }
}
