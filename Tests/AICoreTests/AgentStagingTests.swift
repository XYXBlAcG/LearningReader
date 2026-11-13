import XCTest
@testable import AICore

final class AgentStagingTests:XCTestCase {
    func testStagedOutputSurvivesRestartAndCannotBeReplacedByRetry()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=AgentStagingStore(root:root),id=UUID(),body=String(repeating:"题目与完整答案\n",count:1000)
        let staged=try store.stage(id:id,title:"一致连续",body:body)
        XCTAssertEqual(try AgentStagingStore(root:root).read(id).body,body)
        XCTAssertEqual(try store.stage(id:id,title:"一致连续",body:body).id,staged.id)
        XCTAssertThrowsError(try store.stage(id:id,title:"一致连续",body:"另一份内容"))
        XCTAssertEqual(try store.list().count,1)
    }
}

extension AgentStagingTests {
    func testStagedBodyIsReplacedByReceiptInNextModelContext()throws {
        let body=String(repeating:"完整长篇答案",count:2000),id=UUID().uuidString
        var context=AgentContext(command:"生成并发布习题")
        context.append(tool:"stage_output",arguments:["title":"题目","body":body],outcome:.ok("{\"artifactID\":\"\(id)\",\"id\":\"\(id)\"}"))
        let text=try context.messages(system:"JSON",maximumBytes:8000).map(\.text).joined()
        XCTAssertTrue(text.contains(id));XCTAssertFalse(text.contains(String(body.prefix(100))))
        XCTAssertEqual(context.exchanges.first?.arguments["body"],body)
    }
}
