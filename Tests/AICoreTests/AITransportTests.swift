import XCTest
@testable import AICore

final class AITransportTests: XCTestCase {
    func testURLSessionStreamsFragmentedUTF8AndSendsNativeAuthorization() async throws {
        let capture = AITextCapture()
        try await client().generate(request("complete")) { await capture.set($0) }
        let output = await capture.text
        XCTAssertEqual(output, "数学公式")
    }

    func testConnectionTerminationWithoutCompletionRetainsPartialAnswerAndFails() async throws {
        let capture = AITextCapture()
        do {
            try await client().generate(request("incomplete")) { await capture.set($0) }
            XCTFail("Expected incomplete stream")
        } catch {
            XCTAssertEqual(error as? AIError, .streamDisconnected)
            XCTAssertTrue(AIConnectivity.permitsResume(error))
        }
        let output = await capture.text
        XCTAssertEqual(output, "数学公式")
    }

    func testHTTPAndContentTypeErrorsAreNotSuccessfulConnections() async {
        for mode in ["unauthorized", "html"] {
            do {
                try await client().generate(request(mode)) { _ in }
                XCTFail("Expected protocol error")
            } catch { XCTAssertEqual(error as? AIError, mode == "html" ? .invalidStream : .service(401)) }
        }
    }

    func testCancellationStopsWaitingForNetwork() async throws {
        let client = client()
        let request = request("slow")
        let task = Task { try await client.generate(request) { _ in } }
        try await Task.sleep(nanoseconds: 50_000_000)
        task.cancel()
        do { try await task.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError || (error as NSError).code == NSURLErrorCancelled) }
    }

    @MainActor
    func testConversationKeepsFollowupTurnsAndStopsPreviousGeneration() async throws {
        let initial = try AIMaterial(title: "Question", text: "selected", document: "首条消息的全文").message()
        let session = AIConversation(title: "Question", profile: request("complete").profile, key: "fixture-key", system: "teach", initial: initial, client: client())
        session.retry()
        for _ in 0..<500 {
            if !session.running { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(session.running)
        XCTAssertNil(session.issue)
        XCTAssertEqual(session.answer, "数学公式")
        XCTAssertEqual(session.record.versions.first?.status,.complete)
        XCTAssertEqual(session.record.versions.count,1)
        session.followUp("再讲一讲")
        XCTAssertEqual(session.messages.map(\.role), [.user, .assistant, .user])
        XCTAssertEqual(session.messages[1].text, "数学公式")
        XCTAssertTrue(session.messages[0].text.contains("首条消息的全文"))
        XCTAssertFalse(session.messages[2].text.contains("首条消息的全文"))
        session.stop()
        XCTAssertEqual(session.record.versions.count,2)
        XCTAssertEqual(session.record.versions.first?.answer,"数学公式")
        XCTAssertEqual(session.record.versions.last?.status,.stopped)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertFalse(session.running)
        XCTAssertNil(session.issue)
    }

    @MainActor
    func testInterruptedGenerationPublishesARecoverableVersion() async throws {
        let session = AIConversation(title: "Question", profile: request("complete").profile, key: "fixture-key", system: "teach", initial: .init(role: .user, text: "问题"), client: client())
        var states: [StudyStatus] = []
        session.onUpdate = { record in
            if let state = record.versions.last?.status { states.append(state) }
        }
        session.retry()
        session.interrupt("系统暂停了后台任务")
        XCTAssertEqual(states, [.generating, .interrupted])
        XCTAssertFalse(session.running)
        XCTAssertEqual(session.issue, "系统暂停了后台任务")
        let version = try XCTUnwrap(session.currentVersion?.id)
        XCTAssertTrue(session.resumeInterrupted())
        for _ in 0..<500 where session.running { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(session.record.versions.count, 1)
        XCTAssertEqual(session.currentVersion?.id, version)
        XCTAssertEqual(session.currentVersion?.status, .complete)
    }

    @MainActor
    func testAnswerKeepsOnlyValidatedSourceCitations() async throws {
        let initial=try AIMaterial(title:"题目",text:"求导").message()
        let sources=[AICitationSource(id:"S1",title:"定义",path:"lesson.md"),AICitationSource(id:"S2",title:"例子",path:"lesson.md")]
        let session=AIConversation(title:"题目",profile:request("cited").profile,key:"fixture-key",system:"teach",initial:initial,client:client(),citationSources:sources)
        session.retry()
        for _ in 0..<500 {if !session.running{break};try await Task.sleep(nanoseconds:10_000_000)}
        XCTAssertEqual(session.citations.map(\.id),["S1"])
        XCTAssertEqual(session.record.versions.last?.citations?.map(\.id),["S1"])
    }

    @MainActor
    func testSocraticHintWaitsForContinueThenStoresFullVersion() async throws {
        let initial=try AIMaterial(title:"题目",text:"求导",document:"完整题干").message()
        let session=AIConversation(title:"题目",profile:request("complete").profile,key:"fixture-key",system:"teach",initial:initial,client:client(),socratic:true)
        session.retry()
        for _ in 0..<500 {if !session.running{break};try await Task.sleep(nanoseconds:10_000_000)}
        XCTAssertEqual(session.record.versions.first?.stage?.rawValue,"hint")
        XCTAssertTrue(session.canContinueHint)
        session.continueExplanation()
        for _ in 0..<500 {if !session.running{break};try await Task.sleep(nanoseconds:10_000_000)}
        XCTAssertEqual(session.record.versions.count,2)
        XCTAssertEqual(session.record.versions.last?.stage?.rawValue,"full")
        XCTAssertFalse(session.canContinueHint)
        XCTAssertEqual(session.answer,"数学公式")
    }

    @MainActor
    func testFollowUpCarriesSelectedHintTierOnlyInSystemPrompt() async throws {
        let mode = "hint-tier-followup"
        let initial = try AIMaterial(title: "题目", text: "求导").message()
        let session = AIConversation(title: "题目", profile: request(mode).profile, key: "fixture-key",
                                     system: "teach", initial: initial, client: client(), hintLevel: .nudge)
        session.retry()
        try await waitUntilIdle(session)
        XCTAssertEqual(session.record.versions.first?.stage, .hint)
        XCTAssertEqual(session.record.versions.first?.hintLevel, .nudge)
        XCTAssertFalse(session.record.initial.text.contains(AIHintTier.nudge.prompt))
        let firstSystem = try XCTUnwrap(AIHTTPFixture.lastSystem(for: mode))
        XCTAssertTrue(firstSystem.contains(AIHintTier.nudge.prompt))
        XCTAssertEqual(hintInstructionCount(in: firstSystem), 1)

        session.followUp("我猜先换元", hintLevel: .check)
        try await waitUntilIdle(session)
        XCTAssertEqual(session.record.versions.last?.stage, .hint)
        XCTAssertEqual(session.record.versions.last?.hintLevel, .check)
        let checkInput = try XCTUnwrap(session.record.versions.last?.input.last?.text)
        XCTAssertEqual(checkInput, "我猜先换元")
        XCTAssertFalse(checkInput.contains(AIHintTier.check.prompt))
        let checkSystem = try XCTUnwrap(AIHTTPFixture.lastSystem(for: mode))
        XCTAssertTrue(checkSystem.contains(AIHintTier.check.prompt))
        XCTAssertTrue(checkSystem.contains("当前提示层级：\(AIHintTier.check.title)。"))
        XCTAssertFalse(checkSystem.contains(AIHintTier.nudge.prompt))
        XCTAssertEqual(hintInstructionCount(in: checkSystem), 1)

        session.followUp("请完整讲解", hintLevel: .full)
        try await waitUntilIdle(session)
        XCTAssertEqual(session.record.versions.last?.stage, .full)
        XCTAssertEqual(session.record.versions.last?.hintLevel, .full)
        XCTAssertEqual(session.record.versions.last?.input.last?.text, "请完整讲解")
        let fullSystem = try XCTUnwrap(AIHTTPFixture.lastSystem(for: mode))
        XCTAssertTrue(fullSystem.contains(AIHintTier.full.prompt))
        XCTAssertFalse(fullSystem.contains(AIHintTier.nudge.prompt))
        XCTAssertFalse(fullSystem.contains(AIHintTier.check.prompt))
        XCTAssertEqual(hintInstructionCount(in: fullSystem), 1)
    }

    @MainActor
    func testResumeOldVersionBranchesWithoutDiscardingNewerAnswers() async throws {
        let material=AIMaterial(title:"题目",text:"原题")
        var record=StudyRecord(material:material,initial:try material.message(),system:"教学",action:.explain)
        var first=StudyVersion(input:[],model:"old",service:"s");first.answer="旧答案";first.status = .complete
        var second=StudyVersion(input:[],model:"new",service:"s");second.answer="新答案";second.status = .complete
        record.versions=[first,second]
        let session=AIConversation(title:"题目",profile:request("complete").profile,key:"fixture-key",system:record.system,initial:record.initial,client:client(),restored:record,selectedVersionID:first.id)
        XCTAssertEqual(session.answer,"旧答案")
        session.followUp("接着解释")
        for _ in 0..<500 {if !session.running {break};try await Task.sleep(nanoseconds:10_000_000)}
        XCTAssertEqual(session.record.versions.count,3)
        XCTAssertEqual(session.record.versions[1].answer,"新答案")
        XCTAssertEqual(session.messages[1].text,"旧答案")
        XCTAssertEqual(session.answer,"数学公式")
    }

    @MainActor
    func testHintTierSystemInstructionFollowsEffectiveLevelAcrossRetryUpgradeAndFollowUp() async throws {
        let mode = "hint-tier-upgrade"
        let material = AIMaterial(title: "题目", text: "求导", document: "# 定义\n内容")
        let built = AIContextBuilder.build(settings: AISettings(), material: material, action: AIHintTier.nudge.action,
                                           includeDocument: true, learningMemory: LearningMemory(),
                                           socratic: true, hintLevel: .nudge)
        XCTAssertEqual(built.system.components(separatedBy: AIHintTier.nudge.prompt).count - 1, 1)
        let session = AIConversation(title: "题目", profile: request(mode).profile, key: "fixture-key",
                                     system: built.system, initial: try material.message(), client: client(),
                                     action: AIHintTier.nudge.action, hintLevel: .nudge)
        XCTAssertEqual(session.initialHintLevel, .nudge)
        XCTAssertFalse(session.record.system.contains("当前提示层级"))
        XCTAssertFalse(session.record.system.contains(AIHintTier.nudge.prompt))

        session.retry()
        try await waitUntilIdle(session)
        XCTAssertEqual(session.record.versions.last?.hintLevel, .nudge)
        let retrySystem = try XCTUnwrap(AIHTTPFixture.lastSystem(for: mode))
        XCTAssertTrue(retrySystem.hasSuffix(AIContextBuilder.hintInstruction(for: .nudge)))
        XCTAssertFalse(retrySystem.contains(AIHintTier.full.prompt))
        XCTAssertEqual(hintInstructionCount(in: retrySystem), 1)

        session.followUp("先换元", hintLevel: .check)
        try await waitUntilIdle(session)
        XCTAssertEqual(session.record.versions.last?.hintLevel, .check)
        XCTAssertEqual(session.record.versions.last?.input.last?.text, "先换元")
        XCTAssertFalse((session.record.versions.last?.input.last?.text ?? "").contains(AIHintTier.check.prompt))
        let checkSystem = try XCTUnwrap(AIHTTPFixture.lastSystem(for: mode))
        XCTAssertTrue(checkSystem.contains(AIHintTier.check.prompt))
        XCTAssertTrue(checkSystem.contains("当前提示层级：\(AIHintTier.check.title)。"))
        XCTAssertFalse(checkSystem.contains(AIHintTier.nudge.prompt))
        XCTAssertFalse(checkSystem.contains(AIHintTier.full.prompt))
        XCTAssertEqual(hintInstructionCount(in: checkSystem), 1)

        session.followUp("请完整讲解", hintLevel: .full)
        try await waitUntilIdle(session)
        XCTAssertEqual(session.record.versions.last?.hintLevel, .full)
        XCTAssertEqual(session.record.versions.last?.input.last?.text, "请完整讲解")
        let fullSystem = try XCTUnwrap(AIHTTPFixture.lastSystem(for: mode))
        XCTAssertTrue(fullSystem.contains(AIHintTier.full.prompt))
        XCTAssertTrue(fullSystem.contains("当前提示层级：\(AIHintTier.full.title)。"))
        XCTAssertFalse(fullSystem.contains(AIHintTier.nudge.prompt))
        XCTAssertFalse(fullSystem.contains(AIHintTier.check.prompt))
        XCTAssertEqual(hintInstructionCount(in: fullSystem), 1)
        XCTAssertFalse(session.record.system.contains("当前提示层级"))

        session.followUp("再讲一讲")
        try await waitUntilIdle(session)
        XCTAssertEqual(session.record.versions.last?.hintLevel, .full)
        let followUpSystem = try XCTUnwrap(AIHTTPFixture.lastSystem(for: mode))
        XCTAssertTrue(followUpSystem.contains(AIHintTier.full.prompt))
        XCTAssertFalse(followUpSystem.contains(AIHintTier.nudge.prompt))
        XCTAssertEqual(hintInstructionCount(in: followUpSystem), 1)

        session.followUp("普通追问", hintLevel: nil)
        try await waitUntilIdle(session)
        XCTAssertNil(session.record.versions.last?.hintLevel)
        XCTAssertEqual(session.record.versions.last?.input.last?.text, "普通追问")
        let clearedSystem = try XCTUnwrap(AIHTTPFixture.lastSystem(for: mode))
        XCTAssertFalse(clearedSystem.contains("当前提示层级"))
        XCTAssertEqual(hintInstructionCount(in: clearedSystem), 0)
    }

    @MainActor
    func testRestoredLegacyRecordSanitizesEmbeddedHintInstruction() async throws {
        let mode = "hint-tier-legacy"
        let material = AIMaterial(title: "题目", text: "求导")
        let legacySystem = "教学\n\n" + AIHintTier.nudge.prompt + "\n\n默认说明"
            + AIContextBuilder.hintInstruction(for: .nudge) + "\n\n来源引用：旧引用说明"
        var record = StudyRecord(material: material, initial: try material.message(), system: legacySystem,
                                 action: AIHintTier.nudge.action)
        var version = StudyVersion(input: [], model: "old", service: "Test")
        version.answer = "旧答案"
        version.status = .complete
        version.stage = .hint
        record.versions = [version]
        let session = AIConversation(title: "题目", profile: request(mode).profile, key: "fixture-key",
                                     system: record.system, initial: record.initial, client: client(), restored: record)
        XCTAssertEqual(session.initialHintLevel, .nudge)
        XCTAssertEqual(session.record.system, "教学\n\n默认说明\n\n来源引用：旧引用说明")
        XCTAssertFalse(session.record.system.contains("当前提示层级"))
        XCTAssertFalse(session.record.system.contains(AIHintTier.nudge.prompt))

        session.retry()
        try await waitUntilIdle(session)
        XCTAssertEqual(session.record.versions.last?.hintLevel, .nudge)
        let retrySystem = try XCTUnwrap(AIHTTPFixture.lastSystem(for: mode))
        XCTAssertTrue(retrySystem.hasPrefix("教学\n\n默认说明\n\n来源引用：旧引用说明"))
        XCTAssertTrue(retrySystem.hasSuffix(AIContextBuilder.hintInstruction(for: .nudge)))
        XCTAssertFalse(retrySystem.contains(AIHintTier.full.prompt))
        XCTAssertEqual(retrySystem.components(separatedBy: AIHintTier.nudge.prompt).count - 1, 1)
        XCTAssertEqual(hintInstructionCount(in: retrySystem), 1)

        session.followUp("请完整讲解", hintLevel: .full)
        try await waitUntilIdle(session)
        let fullSystem = try XCTUnwrap(AIHTTPFixture.lastSystem(for: mode))
        XCTAssertTrue(fullSystem.hasPrefix("教学\n\n默认说明\n\n来源引用：旧引用说明"))
        XCTAssertTrue(fullSystem.contains(AIHintTier.full.prompt))
        XCTAssertFalse(fullSystem.contains(AIHintTier.nudge.prompt))
        XCTAssertEqual(hintInstructionCount(in: fullSystem), 1)
    }

    @MainActor
    func testResumeInterruptedKeepsHintTierInstruction() async throws {
        let mode = "hint-tier-resume"
        let session = AIConversation(title: "题目", profile: request(mode).profile, key: "fixture-key",
                                     system: "teach", initial: .init(role: .user, text: "问题"),
                                     client: client(), hintLevel: .step)
        session.retry()
        session.interrupt("暂停")
        XCTAssertEqual(session.record.versions.first?.hintLevel, .step)
        XCTAssertTrue(session.resumeInterrupted())
        try await waitUntilIdle(session)
        XCTAssertEqual(session.record.versions.count, 1)
        XCTAssertEqual(session.currentVersion?.hintLevel, .step)
        let system = try XCTUnwrap(AIHTTPFixture.lastSystem(for: mode))
        XCTAssertTrue(system.contains(AIHintTier.step.prompt))
        XCTAssertFalse(system.contains(AIHintTier.nudge.prompt))
        XCTAssertEqual(hintInstructionCount(in: system), 1)
    }

    @MainActor
    func testContinueExplanationReplacesHintInstructionWithFull() async throws {
        let mode = "hint-tier-continue"
        let session = AIConversation(title: "题目", profile: request(mode).profile, key: "fixture-key",
                                     system: "teach" + AIContextBuilder.hintInstruction(for: .nudge),
                                     initial: .init(role: .user, text: "求导"), client: client(),
                                     socratic: true, hintLevel: .nudge)
        XCTAssertFalse(session.record.system.contains("当前提示层级"))
        session.retry()
        try await waitUntilIdle(session)
        XCTAssertTrue(session.canContinueHint)
        let hintSystem = try XCTUnwrap(AIHTTPFixture.lastSystem(for: mode))
        XCTAssertTrue(hintSystem.contains(AIHintTier.nudge.prompt))
        XCTAssertFalse(hintSystem.contains(AIHintTier.full.prompt))
        XCTAssertEqual(hintInstructionCount(in: hintSystem), 1)

        session.continueExplanation()
        try await waitUntilIdle(session)
        XCTAssertEqual(session.record.versions.last?.stage, .full)
        XCTAssertEqual(session.record.versions.last?.hintLevel, .full)
        let fullSystem = try XCTUnwrap(AIHTTPFixture.lastSystem(for: mode))
        XCTAssertTrue(fullSystem.contains(AIHintTier.full.prompt))
        XCTAssertFalse(fullSystem.contains(AIHintTier.nudge.prompt))
        XCTAssertEqual(hintInstructionCount(in: fullSystem), 1)
    }

    @MainActor
    func testExplicitHintLevelOnHomeActionKeepsHomePromptAndUserMessageClean() async throws {
        let mode = "hint-tier-home"
        let material = AIMaterial(title: "问 AI", text: "我的问题")
        let built = AIContextBuilder.build(settings: AISettings(), material: material, action: .home,
                                           includeDocument: false, learningMemory: LearningMemory(),
                                           socratic: false, hintLevel: .nudge)
        XCTAssertTrue(built.system.contains(AISelectionAction.home.prompt))
        XCTAssertEqual(built.system.components(separatedBy: AIHintTier.nudge.prompt).count - 1, 1)

        let session = AIConversation(title: "问 AI", profile: request(mode).profile, key: "fixture-key",
                                     system: built.system, initial: try material.message(), client: client(),
                                     action: .home, hintLevel: .nudge)
        XCTAssertTrue(session.record.system.contains(AISelectionAction.home.prompt))
        XCTAssertFalse(session.record.system.contains("当前提示层级"))
        session.retry()
        try await waitUntilIdle(session)
        let firstSystem = try XCTUnwrap(AIHTTPFixture.lastSystem(for: mode))
        XCTAssertTrue(firstSystem.contains(AISelectionAction.home.prompt))
        XCTAssertTrue(firstSystem.contains(AIHintTier.nudge.prompt))
        XCTAssertFalse(session.record.initial.text.contains(AIHintTier.nudge.prompt))
        XCTAssertEqual(hintInstructionCount(in: firstSystem), 1)

        session.followUp("请继续提示", hintLevel: .step)
        try await waitUntilIdle(session)
        XCTAssertEqual(session.record.versions.last?.input.last?.text, "请继续提示")
        XCTAssertFalse((session.record.versions.last?.input.last?.text ?? "").contains(AIHintTier.step.prompt))
        let stepSystem = try XCTUnwrap(AIHTTPFixture.lastSystem(for: mode))
        XCTAssertTrue(stepSystem.contains(AISelectionAction.home.prompt))
        XCTAssertTrue(stepSystem.contains(AIHintTier.step.prompt))
        XCTAssertFalse(stepSystem.contains(AIHintTier.nudge.prompt))
        XCTAssertEqual(hintInstructionCount(in: stepSystem), 1)

        session.followUp("不用提示了，直接回答", hintLevel: nil)
        try await waitUntilIdle(session)
        XCTAssertNil(session.record.versions.last?.hintLevel)
        XCTAssertEqual(session.record.versions.last?.input.last?.text, "不用提示了，直接回答")
        let clearedSystem = try XCTUnwrap(AIHTTPFixture.lastSystem(for: mode))
        XCTAssertTrue(clearedSystem.contains(AISelectionAction.home.prompt))
        XCTAssertFalse(clearedSystem.contains("当前提示层级"))
        XCTAssertEqual(hintInstructionCount(in: clearedSystem), 0)
    }

    @MainActor
    private func waitUntilIdle(_ session: AIConversation) async throws {
        for _ in 0..<500 {
            if !session.running { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(session.running)
    }
    private func hintInstructionCount(in system: String) -> Int {
        system.components(separatedBy: "当前提示层级：").count - 1
    }

    private func client() -> AIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AIHTTPFixture.self]
        return AIClient(session: URLSession(configuration: configuration))
    }
    private func request(_ mode: String) -> AIRequest {
        AIRequest(profile: AIProfile(name: "Test", baseURL: "https://fixture.invalid/\(mode)", model: "fixture"), key: "fixture-key", system: "system", messages: [.init(role: .user, text: "question")])
    }
}

private actor AITextCapture {
    var text = ""
    func set(_ value: String) { text = value }
}

private final class AIRequestRecorder: @unchecked Sendable {
    static let shared = AIRequestRecorder()
    private let lock = NSLock()
    private var systemsByMode: [String: [String]] = [:]

    func record(mode: String, system: String) {
        lock.lock()
        defer { lock.unlock() }
        systemsByMode[mode, default: []].append(system)
    }

    func systems(for mode: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return systemsByMode[mode] ?? []
    }
}

private final class AIHTTPFixture: URLProtocol {
    private var delayed: Task<Void, Never>?
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "fixture.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    static func systems(for mode: String) -> [String] { AIRequestRecorder.shared.systems(for: mode) }
    static func lastSystem(for mode: String) -> String? { systems(for: mode).last }
    override func startLoading() {
        guard let url = request.url else { return }
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-key")
        let mode = url.pathComponents[1]
        if let body = requestBody(),
           let payload = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
           let system = systemText(in: payload) {
            AIRequestRecorder.shared.record(mode: mode, system: system)
        }
        if mode == "slow" {
            delayed = Task { try? await Task.sleep(nanoseconds: 10_000_000_000) }
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: mode == "unauthorized" ? 401 : 200, httpVersion: nil, headerFields: ["Content-Type": mode == "html" ? "text/html" : "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let answer = mode == "cited" ? "结论 [S1]，伪造 [S9]" : "数学公式"
        let content = "data: {\"choices\":[{\"delta\":{\"content\":\"\(answer)\"},\"finish_reason\":null}]}\r\n\r\n" + (mode == "incomplete" ? "" : "data: [DONE]\r\n\r\n")
        for byte in content.utf8 { client?.urlProtocol(self, didLoad: Data([byte])) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { delayed?.cancel() }

    private func systemText(in payload: [String: Any]) -> String? {
        if let system = payload["system"] as? String { return system }
        if let instructions = payload["instructions"] as? String { return instructions }
        if let messages = payload["messages"] as? [[String: Any]],
           let first = messages.first, first["role"] as? String == "system",
           let content = first["content"] as? String { return content }
        if let instruction = payload["systemInstruction"] as? [String: Any],
           let parts = instruction["parts"] as? [[String: Any]],
           let text = parts.first?["text"] as? String { return text }
        return nil
    }

    private func requestBody() -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while true {
            let read = stream.read(buffer, maxLength: bufferSize)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
