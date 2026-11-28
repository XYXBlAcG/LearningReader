import XCTest
import AICore
@testable import LearningReader

final class AgentRuntimeTests:XCTestCase {
    @MainActor func testSeventhStepTimeoutResumesWithoutRepeatingCreatedNote()async throws {
        AgentRuntimeFixture.state.reset()
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let configuration=URLSessionConfiguration.ephemeral
        configuration.protocolClasses=[AgentRuntimeFixture.self]
        let client=AIClient(session:URLSession(configuration:configuration))
        let notes=AgentNoteStore(directory:root.appendingPathComponent("notes"))
        let file=root.appendingPathComponent("run.json")
        let runner=AgentRunner(client:client,checkpointURL:file,reportStore:AgentReportStore(root:file.deletingLastPathComponent().appendingPathComponent("reports")))
        let profile=AIProfile(name:"OpenCode",provider:.openCodeGo,baseURL:"https://agent.fixture.invalid/v1",model:"deepseek-flash-1017",contextLimit:32768)
        let goal="根据学习情况与仓库内容创建一致连续的五道难题并附答案"
        runner.start(command:goal,notes:notes,profile:profile,key:"fixture")
        for _ in 0..<1500 {if !runner.running{break};try await Task.sleep(for:.milliseconds(10))}
        XCTAssertFalse(runner.running);XCTAssertNotNil(runner.issue);XCTAssertTrue(runner.canResume)
        XCTAssertEqual(notes.notes.count,1)
        XCTAssertEqual(AgentRuntimeFixture.state.requests.count,8)
        let restored=AgentRunner(client:client,checkpointURL:file,reportStore:AgentReportStore(root:file.deletingLastPathComponent().appendingPathComponent("reports")))
        XCTAssertEqual(restored.command,goal)
        restored.start(command:goal,notes:notes,profile:profile,key:"fixture",resume:true)
        for _ in 0..<1500 {if !restored.running{break};try await Task.sleep(for:.milliseconds(10))}
        XCTAssertFalse(restored.running);XCTAssertNil(restored.issue);XCTAssertEqual(restored.result,"完成")
        XCTAssertFalse(restored.canResume)
        XCTAssertEqual(notes.notes.count,1)
        let requests=AgentRuntimeFixture.state.requests
        XCTAssertEqual(requests.count,14)
        XCTAssertEqual(Set(requests.compactMap{$0.value(forHTTPHeaderField:"x-opencode-session")}).count,1)
        XCTAssertTrue(requests.allSatisfy{($0.httpBody?.count ?? 0)<100000})
        XCTAssertEqual(restored.diagnostics.count,14)
        let connected=restored.diagnostics.filter{$0.status==200}
        XCTAssertTrue(connected.allSatisfy{$0.connectedAfter != nil && $0.firstTextAfter != nil && $0.lastKeepAliveAfter != nil})
    }
}

private final class AgentRuntimeFixtureState:@unchecked Sendable {
    private let lock=NSLock()
    private var values:[URLRequest]=[]
    var requests:[URLRequest]{lock.withLock{values}}
    func reset(){lock.withLock{values=[]}}
    func append(_ request:URLRequest)->Int{lock.withLock{values.append(request);return values.count}}
}
private final class AgentRuntimeFixture:URLProtocol {
    static let state=AgentRuntimeFixtureState()
    override class func canInit(with request:URLRequest)->Bool{request.url?.host=="agent.fixture.invalid"}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        let count=Self.state.append(request)
        if count==7 || count==8 {client?.urlProtocol(self,didFailWithError:URLError(.timedOut));return}
        let action:[String:Any]
        if count==1 {action=["calls":[["tool":"create_note","arguments":["title":"一致连续","body":"五道难题与答案"]]]]}
        else if count>=14 {action=["done":true,"message":"完成"]}
        else {action=["calls":[["tool":"list_notes","arguments":[:]]]]}
        do{
            let text=String(decoding:try JSONSerialization.data(withJSONObject:action),as:UTF8.self)
            let data=try JSONSerialization.data(withJSONObject:["choices":[["delta":["content":text]]]])
            let response=HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"text/event-stream","x-request-id":"fixture-\(count)"])!
            client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
            client?.urlProtocol(self,didLoad:Data(": keep-alive\n\ndata: ".utf8)+data+Data("\n\ndata: [DONE]\n\n".utf8))
            client?.urlProtocolDidFinishLoading(self)
        }catch{client?.urlProtocol(self,didFailWithError:error)}
    }
    override func stopLoading(){}
}

extension AgentRuntimeTests {
    @MainActor func testCancelledRequestCannotChangeNewTask()async throws {
        AgentCancellationFixture.state.reset()
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let configuration=URLSessionConfiguration.ephemeral
        configuration.protocolClasses=[AgentCancellationFixture.self]
        let runner=AgentRunner(client:AIClient(session:URLSession(configuration:configuration)),checkpointURL:root.appendingPathComponent("run.json"),reportStore:AgentReportStore(root:root.appendingPathComponent("reports")))
        let notes=AgentNoteStore(directory:root.appendingPathComponent("notes"))
        let profile=AIProfile(baseURL:"https://cancel.fixture.invalid",model:"fixture")
        runner.start(command:"旧任务",notes:notes,profile:profile,key:"fixture")
        for _ in 0..<100 {if !AgentCancellationFixture.state.requests.isEmpty{break};try await Task.sleep(for:.milliseconds(10))}
        runner.stop()
        runner.start(command:"新任务",notes:notes,profile:profile,key:"fixture")
        for _ in 0..<500 {if !runner.running{break};try await Task.sleep(for:.milliseconds(10))}
        XCTAssertEqual(runner.command,"新任务");XCTAssertEqual(runner.result,"新任务完成");XCTAssertNil(runner.issue)
        XCTAssertEqual(runner.diagnostics.count,1)
    }
}
private final class AgentCancellationFixture:URLProtocol {
    static let state=AgentRuntimeFixtureState()
    override class func canInit(with request:URLRequest)->Bool{request.url?.host=="cancel.fixture.invalid"}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        let count=Self.state.append(request)
        guard count>1 else{return}
        do{
            let action=String(decoding:try JSONSerialization.data(withJSONObject:["done":true,"message":"新任务完成"]),as:UTF8.self)
            let data=try JSONSerialization.data(withJSONObject:["choices":[["delta":["content":action]]]])
            let response=HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"text/event-stream"])!
            client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
            client?.urlProtocol(self,didLoad:Data("data: ".utf8)+data+Data("\n\ndata: [DONE]\n\n".utf8))
            client?.urlProtocolDidFinishLoading(self)
        }catch{client?.urlProtocol(self,didFailWithError:error)}
    }
    override func stopLoading(){}
}

extension AgentRuntimeTests {
    @MainActor func testNarrativeResponseIsRetainedAndDiagnosedAsActionDecodeFailure()async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let configuration=URLSessionConfiguration.ephemeral
        configuration.protocolClasses=[AgentNarrativeFixture.self]
        let client=AIClient(session:URLSession(configuration:configuration))
        let file=root.appendingPathComponent("run.json")
        let runner=AgentRunner(client:client,checkpointURL:file,reportStore:AgentReportStore(root:file.deletingLastPathComponent().appendingPathComponent("reports")))
        let notes=AgentNoteStore(directory:root.appendingPathComponent("notes"))
        let profile=AIProfile(name:"OpenCode",provider:.openCodeGo,baseURL:"https://narrative.fixture.invalid",model:"deepseek-v4.1-flash")
        runner.start(command:"创建一致连续练习",notes:notes,profile:profile,key:"fixture")
        for _ in 0..<500 {if !runner.running{break};try await Task.sleep(for:.milliseconds(10))}
        XCTAssertEqual(runner.invalidResponse,"我会先查看你的学习情况，再创建习题。")
        XCTAssertEqual(runner.diagnostics.last?.stage,"action_decode")
        XCTAssertEqual(runner.diagnostics.last?.formatError,"invalidJSON")
        XCTAssertEqual(runner.diagnostics.last?.status,200)
        XCTAssertNil(runner.diagnostics.last?.errorCode)
        XCTAssertNil(runner.result);XCTAssertTrue(notes.notes.isEmpty)
        let restored=AgentRunner(client:client,checkpointURL:file,reportStore:AgentReportStore(root:file.deletingLastPathComponent().appendingPathComponent("reports")))
        XCTAssertEqual(restored.invalidResponse,runner.invalidResponse)
        XCTAssertFalse(String(decoding:try JSONEncoder().encode(runner.diagnostics),as:UTF8.self).contains("查看你的学习情况"))
    }
}
private final class AgentNarrativeFixture:URLProtocol {
    override class func canInit(with request:URLRequest)->Bool{request.url?.host=="narrative.fixture.invalid"}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        do{
            let data=try JSONSerialization.data(withJSONObject:["choices":[["delta":["content":"我会先查看你的学习情况，再创建习题。"]]]])
            let response=HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"text/event-stream"])!
            client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
            client?.urlProtocol(self,didLoad:Data("data: ".utf8)+data+Data("\n\ndata: [DONE]\n\n".utf8))
            client?.urlProtocolDidFinishLoading(self)
        }catch{client?.urlProtocol(self,didFailWithError:error)}
    }
    override func stopLoading(){}
}

extension AgentRuntimeTests {
    @MainActor func testBothProtocolsReadFragmentedJSONActions()async throws {
        for api in [AIProtocol.chatCompletions,.responses] {
            let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer{try? FileManager.default.removeItem(at:root)}
            let configuration=URLSessionConfiguration.ephemeral
            configuration.protocolClasses=[AgentDualProtocolFixture.self]
            let client=AIClient(session:URLSession(configuration:configuration))
            let runner=AgentRunner(client:client,checkpointURL:root.appendingPathComponent("run.json"),reportStore:AgentReportStore(root:root.appendingPathComponent("reports")))
            let profile=AIProfile(name:"OpenCode",provider:.openCodeGo,api:api,baseURL:"https://dual.fixture.invalid/v1",model:"deepseek-v4.1-flash")
            runner.start(command:"列出能力",notes:AgentNoteStore(directory:root.appendingPathComponent("notes")),profile:profile,key:"fixture")
            for _ in 0..<500 {if !runner.running{break};try await Task.sleep(for:.milliseconds(10))}
            XCTAssertEqual(runner.result,"可以读取课程并生成习题",api.rawValue)
            XCTAssertNil(runner.issue);XCTAssertNil(runner.invalidResponse)
            XCTAssertEqual(runner.diagnostics.last?.status,200)
        }
    }
}
private final class AgentDualProtocolFixture:URLProtocol {
    override class func canInit(with request:URLRequest)->Bool{request.url?.host=="dual.fixture.invalid"}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        do{
            let responses=request.url!.path.hasSuffix("/responses")
            let action=String(decoding:try JSONSerialization.data(withJSONObject:["done":true,"message":"可以读取课程并生成习题"]),as:UTF8.self)
            let split=action.index(action.startIndex,offsetBy:action.count/2)
            let chunks=[String(action[..<split]),String(action[split...])]
            var data=Data()
            for chunk in chunks {
                let object:[String:Any]=responses ? ["type":"response.output_text.delta","delta":chunk]:["choices":[["delta":["content":chunk]]]]
                data+=Data("data: ".utf8)+(try JSONSerialization.data(withJSONObject:object))+Data("\n\n".utf8)
            }
            if responses {data+=Data("data: {\"type\":\"response.completed\",\"response\":{\"status\":\"completed\"}}\n\n".utf8)}
            else{data+=Data("data: [DONE]\n\n".utf8)}
            let response=HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"text/event-stream"])!
            client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
            for byte in data{client?.urlProtocol(self,didLoad:Data([byte]))}
            client?.urlProtocolDidFinishLoading(self)
        }catch{client?.urlProtocol(self,didFailWithError:error)}
    }
    override func stopLoading(){}
}

extension AgentRuntimeTests {
    @MainActor func testBatchReadsUseOneModelRequest()async throws {
        AgentBatchFixture.state.reset()
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let configuration=URLSessionConfiguration.ephemeral
        configuration.protocolClasses=[AgentBatchFixture.self]
        let reports=AgentReportStore(root:root.appendingPathComponent("reports"))
        let runner=AgentRunner(client:AIClient(session:URLSession(configuration:configuration)),checkpointURL:root.appendingPathComponent("run.json"),reportStore:reports)
        let notes=AgentNoteStore(directory:root.appendingPathComponent("notes"))
        let profile=AIProfile(baseURL:"https://batch.fixture.invalid",model:"fixture")
        runner.start(command:"列出两页笔记",notes:notes,profile:profile,key:"fixture")
        for _ in 0..<500 {if !runner.running{break};try await Task.sleep(for:.milliseconds(10))}
        XCTAssertFalse(runner.running);XCTAssertNil(runner.issue)
        XCTAssertEqual(runner.result,"完成")
        XCTAssertEqual(runner.milestones, ["已完成第一阶段，可用 $x^2$ 检查。"])
        XCTAssertEqual(AgentBatchFixture.state.requests.count,2)
        XCTAssertEqual(runner.steps.map(\.title),["list_notes","list_notes"])
        XCTAssertEqual(runner.diagnostics.count,2)
        XCTAssertEqual(runner.diagnostics.last?.inputTokens,10)
        XCTAssertEqual(runner.diagnostics.last?.totalTokens,15)
        XCTAssertEqual(runner.summary.toolCalls,2)
        XCTAssertEqual(runner.summary.totalTokens,30)
        XCTAssertTrue(runner.summary.text.contains("2 次工具调用"))
        XCTAssertEqual(reports.reports.count,1)
        XCTAssertEqual(reports.reports.first?.status.rawValue,"completed")
        XCTAssertEqual(reports.reports.first?.toolCalls,2)
        XCTAssertEqual(reports.reports.first?.totalTokens,30)
        let backfilled=AgentReportStore(root:root.appendingPathComponent("backfilled"))
        let restored = AgentRunner(client:AIClient(),checkpointURL:root.appendingPathComponent("run.json"),reportStore:backfilled)
        XCTAssertEqual(restored.milestones, runner.milestones)
        XCTAssertEqual(backfilled.reports.count,1)
        XCTAssertEqual(backfilled.reports.first?.status.rawValue,"completed")
    }
}

private final class AgentBatchFixture:URLProtocol {
    static let state=AgentRuntimeFixtureState()
    override class func canInit(with request:URLRequest)->Bool{request.url?.host=="batch.fixture.invalid"}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        let count=Self.state.append(request)
        let action:[String:Any]
        if count==1 {action=["message":"已完成第一阶段，可用 $x^2$ 检查。","calls":[["tool":"list_notes","arguments":[:]],["tool":"list_notes","arguments":[:]]]]}
        else {action=["done":true,"message":"完成"]}
        do{
            let text=String(decoding:try JSONSerialization.data(withJSONObject:action),as:UTF8.self)
            let data=try JSONSerialization.data(withJSONObject:["choices":[["delta":["content":text]]],"usage":["prompt_tokens":10,"completion_tokens":5,"total_tokens":15]])
            let response=HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"text/event-stream"])!
            client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
            client?.urlProtocol(self,didLoad:Data("data: ".utf8)+data+Data("\n\ndata: [DONE]\n\n".utf8))
            client?.urlProtocolDidFinishLoading(self)
        }catch{client?.urlProtocol(self,didFailWithError:error)}
    }
    override func stopLoading(){}
}

extension AgentRuntimeTests {
    @MainActor func testBatchReadFailureContinuesWithOtherReads()async throws {
        AgentBatchFailureFixture.state.reset()
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let configuration=URLSessionConfiguration.ephemeral
        configuration.protocolClasses=[AgentBatchFailureFixture.self]
        let runner=AgentRunner(client:AIClient(session:URLSession(configuration:configuration)),checkpointURL:root.appendingPathComponent("run.json"),reportStore:AgentReportStore(root:root.appendingPathComponent("reports")))
        let notes=AgentNoteStore(directory:root.appendingPathComponent("notes"))
        let profile=AIProfile(baseURL:"https://batch-failure.fixture.invalid",model:"fixture")
        runner.start(command:"先读失败再列笔记",notes:notes,profile:profile,key:"fixture")
        for _ in 0..<500 {if !runner.running{break};try await Task.sleep(for:.milliseconds(10))}
        XCTAssertFalse(runner.running);XCTAssertNil(runner.issue);XCTAssertEqual(runner.result,"完成")
        XCTAssertEqual(AgentBatchFailureFixture.state.requests.count,2)
        XCTAssertEqual(runner.steps.map(\.title),["read_file","list_notes"])
        XCTAssertEqual(runner.steps.first?.kind,.error)
        XCTAssertEqual(runner.steps.last?.kind,.tool)
        XCTAssertEqual(runner.summary.failures,1)
    }
}

private final class AgentBatchFailureFixture:URLProtocol {
    static let state=AgentRuntimeFixtureState()
    override class func canInit(with request:URLRequest)->Bool{request.url?.host=="batch-failure.fixture.invalid"}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        let count=Self.state.append(request)
        let action:[String:Any]
        if count==1 {action=["calls":[["tool":"read_file","arguments":["courseID":"missing","path":"lesson.md"]],["tool":"list_notes","arguments":[:]]]]}
        else {action=["done":true,"message":"完成"]}
        do{
            let text=String(decoding:try JSONSerialization.data(withJSONObject:action),as:UTF8.self)
            let data=try JSONSerialization.data(withJSONObject:["choices":[["delta":["content":text]]]])
            let response=HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"text/event-stream"])!
            client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
            client?.urlProtocol(self,didLoad:Data("data: ".utf8)+data+Data("\n\ndata: [DONE]\n\n".utf8))
            client?.urlProtocolDidFinishLoading(self)
        }catch{client?.urlProtocol(self,didFailWithError:error)}
    }
    override func stopLoading(){}
}

extension AgentRuntimeTests {
    @MainActor func testToolBudgetResumesAfterLimit()async throws {
        AgentBudgetFixture.state.reset()
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let configuration=URLSessionConfiguration.ephemeral
        configuration.protocolClasses=[AgentBudgetFixture.self]
        let runner=AgentRunner(client:AIClient(session:URLSession(configuration:configuration)),checkpointURL:root.appendingPathComponent("run.json"),reportStore:AgentReportStore(root:root.appendingPathComponent("reports")))
        let notes=AgentNoteStore(directory:root.appendingPathComponent("notes"))
        let profile=AIProfile(baseURL:"https://budget.fixture.invalid",model:"fixture")
        runner.start(command:"持续列笔记",notes:notes,profile:profile,key:"fixture")
        for _ in 0..<2000 {if !runner.running{break};try await Task.sleep(for:.milliseconds(10))}
        XCTAssertFalse(runner.running);XCTAssertNotNil(runner.issue);XCTAssertTrue(runner.canResume)
        XCTAssertEqual(AgentBudgetFixture.state.requests.count,AgentLimits.toolCalls)
        runner.start(command:"持续列笔记",notes:notes,profile:profile,key:"fixture",resume:true)
        for _ in 0..<500 {if !runner.running{break};try await Task.sleep(for:.milliseconds(10))}
        XCTAssertFalse(runner.running);XCTAssertNil(runner.issue);XCTAssertEqual(runner.result,"完成")
        XCTAssertEqual(AgentBudgetFixture.state.requests.count,AgentLimits.toolCalls+1)
        XCTAssertFalse(runner.canResume)
    }
}

private final class AgentBudgetFixture:URLProtocol {
    static let state=AgentRuntimeFixtureState()
    override class func canInit(with request:URLRequest)->Bool{request.url?.host=="budget.fixture.invalid"}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        let count=Self.state.append(request)
        let action:[String:Any]
        if count<=AgentLimits.toolCalls {action=["calls":[["tool":"list_notes","arguments":[:]]]]}
        else {action=["done":true,"message":"完成"]}
        do{
            let text=String(decoding:try JSONSerialization.data(withJSONObject:action),as:UTF8.self)
            let data=try JSONSerialization.data(withJSONObject:["choices":[["delta":["content":text]]]])
            let response=HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"text/event-stream"])!
            client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
            client?.urlProtocol(self,didLoad:Data("data: ".utf8)+data+Data("\n\ndata: [DONE]\n\n".utf8))
            client?.urlProtocolDidFinishLoading(self)
        }catch{client?.urlProtocol(self,didFailWithError:error)}
    }
    override func stopLoading(){}
}

extension AgentRuntimeTests {
    @MainActor func testWriteFailureRecordsSkippedCalls()async throws {
        AgentWriteFailureFixture.state.reset()
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let blocked=root.appendingPathComponent("blocked")
        try Data().write(to:blocked)
        let notes=AgentNoteStore(directory:blocked)
        let configuration=URLSessionConfiguration.ephemeral
        configuration.protocolClasses=[AgentWriteFailureFixture.self]
        let runner=AgentRunner(client:AIClient(session:URLSession(configuration:configuration)),checkpointURL:root.appendingPathComponent("run.json"),reportStore:AgentReportStore(root:root.appendingPathComponent("reports")))
        let profile=AIProfile(baseURL:"https://write-failure.fixture.invalid",model:"fixture")
        runner.start(command:"连续创建两篇笔记",notes:notes,profile:profile,key:"fixture")
        for _ in 0..<500 {if !runner.running{break};try await Task.sleep(for:.milliseconds(10))}
        XCTAssertFalse(runner.running);XCTAssertNil(runner.issue);XCTAssertEqual(runner.result,"完成")
        XCTAssertTrue(notes.notes.isEmpty)
        XCTAssertEqual(runner.steps.map(\.title),["create_content","create_content"])
        XCTAssertEqual(runner.steps.map(\.kind),[.error,.error])
        XCTAssertTrue(runner.steps.last?.detail.contains("前一个写入未成功")==true)
        XCTAssertEqual(runner.summary.failures,2)
    }
}

private final class AgentWriteFailureFixture:URLProtocol {
    static let state=AgentRuntimeFixtureState()
    override class func canInit(with request:URLRequest)->Bool{request.url?.host=="write-failure.fixture.invalid"}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        let count=Self.state.append(request)
        let action:[String:Any]
        if count==1 {action=["calls":[["tool":"create_note","arguments":["title":"第一篇","body":"正文"]],["tool":"create_note","arguments":["title":"第二篇","body":"正文"]]]]}
        else {action=["done":true,"message":"完成"]}
        do{
            let text=String(decoding:try JSONSerialization.data(withJSONObject:action),as:UTF8.self)
            let data=try JSONSerialization.data(withJSONObject:["choices":[["delta":["content":text]]]])
            let response=HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"text/event-stream"])!
            client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
            client?.urlProtocol(self,didLoad:Data("data: ".utf8)+data+Data("\n\ndata: [DONE]\n\n".utf8))
            client?.urlProtocolDidFinishLoading(self)
        }catch{client?.urlProtocol(self,didFailWithError:error)}
    }
    override func stopLoading(){}
}

extension AgentRuntimeTests {
    @MainActor func testBatchBudgetMarksSkippedCalls()async throws {
        AgentBudgetBatchFixture.state.reset()
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let configuration=URLSessionConfiguration.ephemeral
        configuration.protocolClasses=[AgentBudgetBatchFixture.self]
        let runner=AgentRunner(client:AIClient(session:URLSession(configuration:configuration)),checkpointURL:root.appendingPathComponent("run.json"),reportStore:AgentReportStore(root:root.appendingPathComponent("reports")))
        let notes=AgentNoteStore(directory:root.appendingPathComponent("notes"))
        let profile=AIProfile(baseURL:"https://budget-batch.fixture.invalid",model:"fixture")
        runner.start(command:"预算边界批量",notes:notes,profile:profile,key:"fixture")
        for _ in 0..<2000 {if !runner.running{break};try await Task.sleep(for:.milliseconds(10))}
        XCTAssertFalse(runner.running);XCTAssertNotNil(runner.issue);XCTAssertTrue(runner.canResume)
        XCTAssertEqual(AgentBudgetBatchFixture.state.requests.count,AgentLimits.toolCalls-1)
        XCTAssertEqual(runner.steps.count,AgentLimits.toolCalls+2)
        XCTAssertTrue(runner.steps.suffix(2).allSatisfy{$0.detail.contains("工具预算已用完")})
        XCTAssertEqual(runner.summary.toolCalls,AgentLimits.toolCalls+2)
    }
}

private final class AgentBudgetBatchFixture:URLProtocol {
    static let state=AgentRuntimeFixtureState()
    override class func canInit(with request:URLRequest)->Bool{request.url?.host=="budget-batch.fixture.invalid"}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        let count=Self.state.append(request)
        let action:[String:Any]
        if count<AgentLimits.toolCalls-1 {action=["calls":[["tool":"list_notes","arguments":[:]]]]}
        else if count==AgentLimits.toolCalls-1 {action=["calls":(0..<4).map{_ in ["tool":"list_notes","arguments":[:]]}]}
        else {action=["done":true,"message":"完成"]}
        do{
            let text=String(decoding:try JSONSerialization.data(withJSONObject:action),as:UTF8.self)
            let data=try JSONSerialization.data(withJSONObject:["choices":[["delta":["content":text]]]])
            let response=HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"text/event-stream"])!
            client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
            client?.urlProtocol(self,didLoad:Data("data: ".utf8)+data+Data("\n\ndata: [DONE]\n\n".utf8))
            client?.urlProtocolDidFinishLoading(self)
        }catch{client?.urlProtocol(self,didFailWithError:error)}
    }
    override func stopLoading(){}
}

extension AgentRuntimeTests {
    @MainActor func testArchivedAndDeletedConversationDoNotReturnOnReopen()async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let configuration=URLSessionConfiguration.ephemeral
        configuration.protocolClasses=[AgentDualProtocolFixture.self]
        let client=AIClient(session:URLSession(configuration:configuration)),file=root.appendingPathComponent("latest.json")
        let reports=AgentReportStore(root:root.appendingPathComponent("Reports"),checkpointDirectory:root)
        let runner=AgentRunner(client:client,checkpointURL:file,reportStore:reports)
        let profile=AIProfile(baseURL:"https://dual.fixture.invalid/v1",model:"fixture")
        let notes=AgentNoteStore(directory:root.appendingPathComponent("notes"))
        runner.start(command:"旧对话",notes:notes,profile:profile,key:"fixture")
        for _ in 0..<500{if !runner.running{break};try await Task.sleep(for:.milliseconds(10))}
        let id=try XCTUnwrap(reports.reports.first?.id)
        runner.archiveConversation()
        XCTAssertTrue(reports.isArchived(id));XCTAssertTrue(runner.command.isEmpty)
        XCTAssertTrue(AgentRunner(client:client,checkpointURL:file,reportStore:reports).command.isEmpty)
        XCTAssertTrue(reports.setArchived(id,false))
        let restored=AgentRunner(client:client,checkpointURL:file,reportStore:reports)
        XCTAssertEqual(restored.command,"旧对话")
        restored.clearConversation()
        XCTAssertTrue(restored.command.isEmpty);XCTAssertTrue(reports.reports.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath:file.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent(id.uuidString+".json").path))
        XCTAssertTrue(AgentRunner(client:client,checkpointURL:file,reportStore:reports).command.isEmpty)
    }
}

extension AgentRuntimeTests {
    @MainActor func testRepairMissingToolPreservesBodyAndDoesNotRepeatSuccessfulWrite() async throws {
        AgentRepairFixture.state.reset()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notes = AgentNoteStore(directory: root.appendingPathComponent("notes"))
        let note = try XCTUnwrap(notes.create(title: "原笔记", body: "旧正文"))
        AgentRepairFixture.noteID = note.id.uuidString
        let defaults = UserDefaults.standard
        let previous = defaults.string(forKey: "agentApprovalMode")
        defaults.set(ApprovalMode.all.rawValue, forKey: "agentApprovalMode")
        defer { defaults.set(previous, forKey: "agentApprovalMode") }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AgentRepairFixture.self]
        let runner = AgentRunner(client: AIClient(session: URLSession(configuration: configuration)), checkpointURL: root.appendingPathComponent("run.json"), reportStore: AgentReportStore(root: root.appendingPathComponent("reports")))
        let profile = AIProfile(name: "测试", provider: .custom, baseURL: "https://repair.fixture.invalid/v1", model: "fixture")
        runner.start(command: "先给旧笔记追加一段，再更新它的正文", notes: notes, profile: profile, key: "fixture")
        for _ in 0..<500 { if !runner.running { break }; try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(runner.result, "完成", runner.issue ?? "")
        XCTAssertEqual(notes.find(note.id.uuidString)?.body, AgentRepairFixture.body)
        XCTAssertEqual(notes.find(note.id.uuidString)?.appliedOperations?.count, 1)
        XCTAssertEqual(runner.diagnostics.first?.formatError, "calls[1].tool")
    }
}

private final class AgentRepairFixture: URLProtocol {
    static let state = AgentRuntimeFixtureState()
    static var noteID = ""
    static let body = String(repeating: "长正文 $\\int x\\,dx$\n", count: 400)

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "repair.fixture.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let count = Self.state.append(request)
        let append: [String: Any] = ["tool": "append_note", "arguments": ["id": Self.noteID, "text": "一段已完成内容"]]
        let action: [String: Any]
        switch count {
        case 1: action = ["done": false, "calls": [append, ["arguments": ["id": Self.noteID, "title": "修复后", "body": Self.body]]]]
        case 2: action = ["calls": [append, ["tool": "update_note", "repairID": "repair_1"]]]
        default: action = ["done": true, "message": "完成"]
        }
        do {
            let text = String(decoding: try JSONSerialization.data(withJSONObject: action), as: UTF8.self)
            let data = try JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": text]]]])
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("data: ".utf8) + data + Data("\n\ndata: [DONE]\n\n".utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}
