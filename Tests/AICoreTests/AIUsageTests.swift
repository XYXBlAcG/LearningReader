import XCTest
@testable import AICore

final class AIUsageTests: XCTestCase {
    func testChatCompletionsUsageIsParsedBesideCompletion() throws {
        let data = #"{"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":1200,"completion_tokens":300,"total_tokens":1500,"cost":0.00412,"opencode":{"billing_source":"balance","list_cost":0.00412,"allowance":0.001,"tokens":{"input":1200,"output":300,"reasoning":120,"cache_read":8000,"cache_write_5m":0,"cache_write_1h":0}}}}"#
        XCTAssertEqual(try AIStream.decode(data, api: .chatCompletions), [.usage(usage(cacheWrite: 0)), .completed])
    }

    func testResponsesUsageIsParsedFromCompletedEvent() throws {
        let data = #"{"type":"response.completed","response":{"usage":{"input_tokens":1200,"output_tokens":300,"total_tokens":1500,"input_tokens_details":{"cached_tokens":8000},"output_tokens_details":{"reasoning_tokens":120},"cost":0.00412,"opencode":{"billing_source":"balance","list_cost":0.00412,"allowance":0.001}}}}"#
        XCTAssertEqual(try AIStream.decode(data, api: .responses), [.usage(usage()), .completed])
    }

    func testAnthropicUsageIsParsedFromMessageDelta() throws {
        let data = #"{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"input_tokens":1200,"output_tokens":300,"cache_read_input_tokens":8000,"cache_creation_input_tokens":0,"cost":0.00412,"opencode":{"billing_source":"balance","list_cost":0.00412,"allowance":0.001}}}"#
        XCTAssertEqual(try AIStream.decode(data, api: .anthropic), [.usage(usage(reasoning: nil, cacheWrite: 0))])
    }

    func testGeminiUsageIsParsedFromFinalChunk() throws {
        let data = #"{"candidates":[{"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":1200,"candidatesTokenCount":300,"totalTokenCount":1500,"cachedContentTokenCount":8000,"thoughtsTokenCount":120,"cost":0.00412,"opencode":{"billing_source":"balance","list_cost":0.00412,"allowance":0.001}}}"#
        XCTAssertEqual(try AIStream.decode(data, api: .gemini), [.usage(usage()), .completed])
    }

    func testClientReturnsUsageAfterCompletedStream() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [UsageHTTPFixture.self]
        let client = AIClient(session: URLSession(configuration: configuration))
        let request = AIRequest(profile: AIProfile(name: "Test", baseURL: "https://usage.invalid/v1", model: "fixture"), key: "fixture-key", system: "system", messages: [.init(role: .user, text: "question")])
        let receivedUsage = try await client.generate(request) { _ in }
        XCTAssertEqual(receivedUsage, usage(cacheWrite: 0))
    }

    func testLedgerTotalsOnlyRequestedMonthAndKeepsNewestEntries() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AIUsageLedgerStore(url: directory.appendingPathComponent("usage.json"))
        var ledger = AIUsageLedger()
        let calendar = Calendar(identifier: .gregorian)
        let january = calendar.date(from: DateComponents(year: 2026, month: 1, day: 10))!
        let february = calendar.date(from: DateComponents(year: 2026, month: 2, day: 10))!
        ledger.append(.init(date: january, model: "m", service: "s", usage: .init(costUSD: 1.25)))
        ledger.append(.init(date: february, model: "m", service: "s", usage: .init(costUSD: 2.50)))
        XCTAssertEqual(ledger.total(since: calendar.date(from: DateComponents(year: 2026, month: 2, day: 1))!), 2.50, accuracy: 0.0001)
        XCTAssertEqual(ledger.total(since: january), 3.75, accuracy: 0.0001)
        for index in 0..<5 {
            ledger.append(.init(date: february, model: "m\(index)", service: "s", usage: .init(costUSD: 0.1)), limit: 3)
        }
        XCTAssertEqual(ledger.entries.count, 3)
        XCTAssertEqual(ledger.entries.last?.model, "m4")
        try store.save(ledger)
        XCTAssertEqual(try store.load(), ledger)
    }

    func testOldVersionPayloadWithoutUsageStillDecodes() throws {
        let data = Data(#"{"id":"00000000-0000-0000-0000-000000000001","date":0,"input":[],"answer":"a","status":"complete","model":"m","service":"s"}"#.utf8)
        let version = try JSONDecoder().decode(StudyVersion.self, from: data)
        XCTAssertNil(version.usage)
    }

    func testVersionRoundTripKeepsUsage() throws {
        var version = StudyVersion(input: [], model: "m", service: "s")
        version.usage = usage()
        let restored = try JSONDecoder().decode(StudyVersion.self, from: JSONEncoder().encode(version))
        XCTAssertEqual(restored.usage, usage())
    }

    private func usage(reasoning: Int? = 120, cacheWrite: Int? = nil) -> AIUsage {
        .init(inputTokens: 1200, outputTokens: 300, totalTokens: 1500, reasoningTokens: reasoning, cacheReadTokens: 8000, cacheWriteTokens: cacheWrite, costUSD: 0.00412, listCostUSD: 0.00412, allowanceUSD: 0.001, billingSource: "balance")
    }
}

private final class UsageHTTPFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "usage.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let content = """
        data: {"choices":[{"delta":{"content":"ok"},"finish_reason":null}]}

        data: {"choices":[],"usage":{"prompt_tokens":1200,"completion_tokens":300,"total_tokens":1500,"cost":0.00412,"opencode":{"billing_source":"balance","list_cost":0.00412,"allowance":0.001,"tokens":{"input":1200,"output":300,"reasoning":120,"cache_read":8000,"cache_write_5m":0,"cache_write_1h":0}}}}

        data: [DONE]

        """
        for byte in content.utf8 { client?.urlProtocol(self, didLoad: Data([byte])) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { }
}
