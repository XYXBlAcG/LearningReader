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
        let runner=AgentRunner(client:client,checkpointURL:file)
        let profile=AIProfile(name:"OpenCode",provider:.openCodeGo,baseURL:"https://agent.fixture.invalid/v1",model:"deepseek-flash-1017",contextLimit:32768)
        let goal="根据学习情况与仓库内容创建一致连续的五道难题并附答案"
        runner.start(command:goal,notes:notes,profile:profile,key:"fixture")
        for _ in 0..<1500 {if !runner.running{break};try await Task.sleep(for:.milliseconds(10))}
        XCTAssertFalse(runner.running);XCTAssertNotNil(runner.issue)
        XCTAssertEqual(notes.notes.count,1)
        XCTAssertEqual(AgentRuntimeFixture.state.requests.count,8)
        let restored=AgentRunner(client:client,checkpointURL:file)
        XCTAssertEqual(restored.command,goal)
        restored.start(command:goal,notes:notes,profile:profile,key:"fixture",resume:true)
        for _ in 0..<1500 {if !restored.running{break};try await Task.sleep(for:.milliseconds(10))}
        XCTAssertFalse(restored.running);XCTAssertNil(restored.issue);XCTAssertEqual(restored.result,"完成")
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
        if count==1 {action=["tool":"create_note","arguments":["title":"一致连续","body":"五道难题与答案"]]}
        else if count>=14 {action=["done":true,"message":"完成"]}
        else {action=["tool":"list_notes","arguments":[:]]}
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
        let runner=AgentRunner(client:AIClient(session:URLSession(configuration:configuration)),checkpointURL:root.appendingPathComponent("run.json"))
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
        let runner=AgentRunner(client:client,checkpointURL:file)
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
        let restored=AgentRunner(client:client,checkpointURL:file)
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
            let runner=AgentRunner(client:client,checkpointURL:root.appendingPathComponent("run.json"))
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
