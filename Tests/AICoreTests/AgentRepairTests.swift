import XCTest
@testable import AICore

final class AgentRepairTests: XCTestCase {
    func testMissingToolKeepsLargeArgumentsAndValidSiblings() throws {
        let body = String(repeating: "原文与公式 $\\int x\\,dx$\n", count: 400)
        let payload: [String: Any] = ["done": false, "calls": [
            ["tool": "list_courses"], ["arguments": ["id": "note-id", "title": "新标题", "body": body]]
        ]]
        let data = try JSONSerialization.data(withJSONObject: payload)
        let inspected = try AgentAction.inspect(String(decoding: data, as: UTF8.self))
        XCTAssertEqual(inspected.action.calls.map(\.tool), ["list_courses"])
        let fault = try XCTUnwrap(inspected.issues.first)
        XCTAssertEqual(fault.path, "calls[1].tool")
        var context = AgentContext(command: "修改笔记")
        let reference = context.recordRepair(fault)
        let messages = try context.messages(system: "", maximumBytes: 8000)
        let content = messages.map(\.text).joined()
        XCTAssertTrue(content.contains(reference))
        XCTAssertFalse(content.contains(body))
        let repaired = try AgentAction.decode("{\"calls\":[{\"tool\":\"update_note\",\"repairID\":\"\(reference)\",\"arguments\":{\"title\":\"精确标题\"}}]}")
        let call = try context.resolveRepair(try XCTUnwrap(repaired.calls.first))
        XCTAssertEqual(call.arguments, ["id": "note-id", "title": "精确标题", "body": body])
        XCTAssertThrowsError(try context.resolveRepair(.init(tool: "delete_note", repairID: "foreign")))
    }

    func testWrongValueTypeReportsFieldAndKeepsOtherArguments() throws {
        let inspected = try AgentAction.inspect(#"{"calls":[{"tool":"list_files","arguments":{"offset":[],"query":"极限"}}]}"#)
        XCTAssertEqual(inspected.issues.first?.path, "calls[0].arguments.offset")
        XCTAssertEqual(inspected.issues.first?.arguments, ["query": "极限"])
    }
}
