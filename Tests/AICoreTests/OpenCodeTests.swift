import XCTest
@testable import AICore

final class OpenCodeTests: XCTestCase {
    func testCatalogMapsProtocolBaseURLVisionLimitsAndPrice() throws {
        let data = Data(#"""
        {"object":"list","data":[
          {"id":"deepseek-v4.1-flash","name":"DeepSeek V4.1 Flash","modalities":{"input":["text","image/png"]},"limit":{"context":1000000,"output":384000},"cost":{"text":{"input":{"price":0.3},"output":{"price":1.2}}},"api":{"chat-completions":{"base_url":"https://opencode.ai/inference/go/openai/v1"}}},
          {"id":"gpt-5.5","name":"GPT-5.5","modalities":{"input":["text"]},"limit":{"context":1050000,"output":128000},"api":{"responses":{"base_url":"https://opencode.ai/inference/go/openai/v1"}}}
        ]}
        """#.utf8)
        let catalog = try JSONDecoder().decode(OpenCodeCatalog.self, from: data)
        let deepSeek = try XCTUnwrap(catalog.model(id: "deepseek-v4.1-flash"))
        XCTAssertTrue(deepSeek.supportsImages)
        XCTAssertEqual(deepSeek.inputPrice, 0.3)
        XCTAssertEqual(deepSeek.outputPrice, 1.2)
        let profile = try XCTUnwrap(deepSeek.profile())
        XCTAssertEqual(profile.provider, .openCodeGo)
        XCTAssertEqual(profile.api, .chatCompletions)
        XCTAssertEqual(profile.baseURL, "https://opencode.ai/inference/go/openai/v1")
        XCTAssertEqual(profile.model, "deepseek-v4.1-flash")
        XCTAssertTrue(profile.supportsImages)
        XCTAssertEqual(profile.contextLimit, 1_000_000)
        XCTAssertEqual(profile.outputLimit, 384_000)
        let gpt = try XCTUnwrap(catalog.model(id: "gpt-5.5"))
        XCTAssertEqual(gpt.profile()?.api, .responses)
        XCTAssertFalse(gpt.supportsImages)
    }

    func testQuotaDecodesWindowsAndFractionalResetDates() throws {
        let data = Data(#"{"usage":{"rolling":{"status":"ok","percent":1,"resetsAt":"2026-09-30T17:15:45.084Z"},"weekly":{"status":"ok","percent":25,"resetsAt":"2026-10-05T00:00:00.000Z"},"monthly":{"status":"ok","percent":29,"resetsAt":"2026-10-21T07:45:46.000Z"}}}"#.utf8)
        struct Envelope: Decodable { let usage: OpenCodeQuota }
        let quota = try JSONDecoder().decode(Envelope.self, from: data).usage
        XCTAssertEqual(quota.rolling.percent, 1)
        XCTAssertEqual(quota.weekly.percent, 25)
        XCTAssertEqual(quota.monthly.percent, 29)
        XCTAssertNotNil(quota.rolling.resetsAt)
        XCTAssertEqual(quota.monthly.resetsAt?.timeIntervalSince1970 ?? 0, 1792568746, accuracy: 1)
    }

    func testOpenCodeRequestAddsSessionHeaderAndStripsModelPrefix() throws {
        let profile = AIProfile(name: "OpenCode", provider: .openCodeGo, api: .chatCompletions, baseURL: "https://opencode.ai/zen/go/v1", model: "opencode-go/deepseek-v4.1-flash")
        let request = try AIRequest(profile: profile, key: "secret", system: "teach", messages: [.init(role: .user, text: "hi")], sessionID: "abc").urlRequest()
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-opencode-session"), "ses_abc")
        XCTAssertEqual(request.url?.absoluteString, "https://opencode.ai/zen/go/v1/chat/completions")
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any]
        XCTAssertEqual(body?["model"] as? String, "deepseek-v4.1-flash")
    }

    func testOldProfileWithoutProviderDecodesAsCustomAndNewProfileRoundTrips() throws {
        let old = Data(#"{"id":"00000000-0000-0000-0000-000000000001","name":"saved","api":"chatCompletions","baseURL":"https://example.com/v1","model":"m","supportsImages":false}"#.utf8)
        let profile = try JSONDecoder().decode(AIProfile.self, from: old)
        XCTAssertEqual(profile.providerKind, .custom)
        var openCode = try XCTUnwrap(OpenCodeModel(id: "deepseek-v4.1-flash", name: "DeepSeek", modalities: .init(input: ["text"]), capabilities: nil, limit: .init(context: 1_000_000, output: 384_000), cost: nil, api: ["chat-completions": .init(baseURL: "https://opencode.ai/inference/go/openai/v1")]).profile())
        openCode.reasoning = .init(mode: .effort, effort: .high, budget: 4096)
        let restored = try JSONDecoder().decode(AIProfile.self, from: JSONEncoder().encode(openCode))
        XCTAssertEqual(restored, openCode)
        XCTAssertEqual(restored.providerKind, .openCodeGo)
    }
}
