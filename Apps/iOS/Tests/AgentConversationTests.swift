import XCTest
@testable import LearningReader
final class AgentConversationTests:XCTestCase {
    @MainActor func testIndependentDraftsRenameArchiveAndRestart()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=AgentConversationStore(directory:root)
        let first=try XCTUnwrap(store.selectedID)
        store.updateDraft(first,"第一个草稿")
        store.create()
        let second=try XCTUnwrap(store.selectedID)
        XCTAssertNotEqual(first,second)
        store.updateDraft(second,"第二个草稿");store.rename(second,"新标题")
        store.select(first);XCTAssertEqual(store.selected?.draft,"第一个草稿")
        store.archive(second,true)
        let restored=AgentConversationStore(directory:root)
        XCTAssertEqual(restored.selectedID,first)
        XCTAssertEqual(restored.conversations.first{$0.id==second}?.title,"新标题")
        XCTAssertNotNil(restored.conversations.first{$0.id==second}?.archivedAt)
        restored.archive(second,false);restored.select(second)
        XCTAssertEqual(restored.selected?.draft,"第二个草稿")
        restored.delete(first)
        XCTAssertFalse(restored.conversations.contains{$0.id==first})
    }
}

import AICore
extension AgentConversationTests {
    @MainActor func testFollowUpContextIsolationAndRunningOwner()async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let configuration=URLSessionConfiguration.ephemeral;configuration.protocolClasses=[ConversationFixture.self]
        let store=AgentConversationStore(directory:root,reports:AgentReportStore(root:root.appendingPathComponent("reports")),makeClient:{AIClient(session:URLSession(configuration:configuration))})
        let first=try XCTUnwrap(store.selectedID),runner=store.runner(first)
        let notes=AgentNoteStore(directory:root.appendingPathComponent("notes"))
        let profile=AIProfile(name:"测试",provider:.custom,api:.chatCompletions,baseURL:"https://conversation.fixture.invalid/v1",model:"fixture")
        runner.start(command:"只属于第一会话",notes:notes,profile:profile,key:"fixture")
        XCTAssertEqual(store.runningID,first)
        store.create();let second=try XCTUnwrap(store.selectedID)
        XCTAssertTrue(store.blocked);XCTAssertEqual(runner.command,"只属于第一会话")
        for _ in 0..<500{if !runner.running{break};try await Task.sleep(for:.milliseconds(10))}
        XCTAssertEqual(runner.result,"完成")
        store.runner(second).start(command:"只属于第二会话",notes:notes,profile:profile,key:"fixture")
        for _ in 0..<500{if !store.runner(second).running{break};try await Task.sleep(for:.milliseconds(10))}
        store.select(first)
        runner.start(command:"接着上一轮",notes:notes,profile:profile,key:"fixture")
        for _ in 0..<500{if !runner.running{break};try await Task.sleep(for:.milliseconds(10))}
        XCTAssertNil(runner.issue)
        XCTAssertEqual(runner.previousTurns.count,1)
        XCTAssertEqual(runner.previousTurns.first?.command,"只属于第一会话")
        let inputs=ConversationFixture.inputs
        XCTAssertTrue(inputs.last?.contains("只属于第一会话")==true)
        XCTAssertFalse(inputs.last?.contains("只属于第二会话")==true)
        let restored=AgentConversationStore(directory:root,reports:AgentReportStore(root:root.appendingPathComponent("reports")))
        XCTAssertEqual(restored.runner(first).previousTurns.first?.command,"只属于第一会话")
        XCTAssertEqual(restored.runner(second).command,"只属于第二会话")
        let latest=try JSONSerialization.jsonObject(with:Data(contentsOf:root.appendingPathComponent(first.uuidString+"/latest.json"))) as? [String:Any]
        let firstTask=try XCTUnwrap(UUID(uuidString:try XCTUnwrap((latest?["context"] as? [String:Any])?["id"] as? String)))
        restored.delete(first)
        XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent(first.uuidString).path))
        XCTAssertTrue(AgentReportStore(root:root.appendingPathComponent("reports")).isDeleted(firstTask))
        let reopened=AgentConversationStore(directory:root,reports:AgentReportStore(root:root.appendingPathComponent("reports")))
        XCTAssertFalse(reopened.conversations.contains{$0.id==first})
        XCTAssertEqual(reopened.runner(second).command,"只属于第二会话")
    }
    @MainActor func testCorruptManifestIsNeverOverwritten()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let file=root.appendingPathComponent("index.json"),data=Data("broken".utf8)
        try data.write(to:file)
        let store=AgentConversationStore(directory:root)
        XCTAssertNotNil(store.issue);store.create();XCTAssertEqual(try Data(contentsOf:file),data)
    }
}
private final class ConversationFixture:URLProtocol {
    static var inputs:[String]=[]
    override class func canInit(with request:URLRequest)->Bool{request.url?.host=="conversation.fixture.invalid"}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        var data=request.httpBody ?? Data()
        if let stream=request.httpBodyStream{stream.open();defer{stream.close()};var bytes=[UInt8](repeating:0,count:4096);while stream.hasBytesAvailable{let count=stream.read(&bytes,maxLength:bytes.count);guard count>0 else{break};data.append(contentsOf:bytes.prefix(count))}}
        Self.inputs.append(String(decoding:data,as:UTF8.self))
        let chunk=#"{"choices":[{"delta":{"content":"{\"done\":true,\"message\":\"完成\"}"}}]}"#
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"text/event-stream"])!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data(("data: "+chunk+"\n\ndata: [DONE]\n\n").utf8));client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading(){}
}
