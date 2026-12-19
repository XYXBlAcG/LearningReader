import XCTest
@testable import AICore

final class AIQuickTasksTests: XCTestCase {
    func testOutlineParsesFencedJSONAndSanitisesItems() {
        let raw = """
        ```json
        {"items":[
          {"title":"## 3.2 核心公式","page":"5","level":2,"summary":"推导注意力缩放"},
          {"title":"","page":2,"level":1},
          {"title":"背景","page":0,"level":1},
          {"title":"引言","page":1,"level":9,"summary":"  "},
          {"title":"3.2 核心公式","page":5,"level":2},
          {"title":"结论","page":9,"level":1}
        ]}
        ```
        """
        let items = AIQuickTasks.parseOutline(raw, pageCount: 8)
        XCTAssertEqual(items.map(\.page), [1, 5])
        XCTAssertEqual(items.map(\.title), ["引言", "3.2 核心公式"])
        XCTAssertEqual(items.first?.level, 3)
        XCTAssertNil(items.first?.summary)
        XCTAssertEqual(items.last?.level, 2)
        XCTAssertEqual(items.last?.summary, "推导注意力缩放")
    }

    func testOutlineRejectsUnreadableResponse() {
        XCTAssertTrue(AIQuickTasks.parseOutline("我无法整理这份材料。", pageCount: 3).isEmpty)
        XCTAssertTrue(AIQuickTasks.parseOutline(#"{"items":[]}"#, pageCount: 3).isEmpty)
    }

    func testSuggestionParsesStringsAndObjects() {
        let raw = #"{"questions":["1. 为什么要除以根号 d？","「什么情况下注意力会失效」",{"question":"能举个具体例子吗"}, "为什么要除以根号 d", "这个结论如何推广"]}"#
        let suggestions = AIQuickTasks.parseSuggestions(raw)
        XCTAssertEqual(suggestions, ["为什么要除以根号 d？", "什么情况下注意力会失效？", "能举个具体例子吗？", "这个结论如何推广？"])
    }

    func testSuggestionPromptOnlyUsesPlainContext() throws {
        let profile = AIProfile(name: "低推理", baseURL: "https://example.invalid/v1", model: "mini")
        let input = AIQuestionSuggestionInput(title: "Attention Is All You Need", page: 12,
                                              excerpt: String(repeating: "缩放点积注意力", count: 2_000),
                                              recentQuestions: ["这里为什么除以根号 d？", "位置编码怎么加？"],
                                              latestQuestion: "缩放点积注意力是什么？",
                                              latestAnswer: String(repeating: "先算点积", count: 1_000))
        let request = try AIQuickTasks.makeSuggestionRequest(profile: profile, key: "k", input: input)
        let user = try request.urlRequest()
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(user.httpBody)) as? [String: Any])
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        let content = try XCTUnwrap(messages.last?["content"] as? String)
        XCTAssertTrue(content.contains("页面内容"))
        XCTAssertTrue(content.contains("最近已问"))
        XCTAssertTrue(content.contains("最近一次回答"))
        XCTAssertLessThan(content.utf8.count, 40_000)
    }

    func testSuggestionProfileFallsBackToTextProfile() {
        var settings = AISettings()
        let text = AIProfile(name: "文字", model: "text")
        let quick = AIProfile(name: "快速", model: "mini")
        settings.profiles = [text, quick]
        settings.textProfileID = text.id
        XCTAssertEqual(settings.suggestionProfile()?.id, text.id)
        settings.suggestionProfileID = quick.id
        XCTAssertEqual(settings.suggestionProfile()?.id, quick.id)

        let data = try! JSONEncoder().encode(settings)
        let decoded = try! JSONDecoder().decode(AISettings.self, from: data)
        XCTAssertEqual(decoded.suggestionProfileID, quick.id)

        settings.suggestionProfileID = UUID()
        XCTAssertEqual(settings.suggestionProfile()?.id, text.id)
    }

    func testLegacySettingsWithoutSuggestionProfileStillDecode() throws {
        let data = try JSONEncoder().encode(AISettings())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "suggestionProfileID")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(AISettings.self, from: legacy)
        XCTAssertNil(decoded.suggestionProfileID)
    }

    func testOutlineUserMessageOnlyIncludesPagesWithinBounds() throws {
        let profile = AIProfile(name: "大纲", baseURL: "https://example.invalid/v1", model: "text")
        let pages = [AIOutlinePage(page: 1, text: "引言"), AIOutlinePage(page: 4, text: "越界"),
                     AIOutlinePage(page: 2, text: "方法"), AIOutlinePage(page: 3, text: "   ")]
        let request = try AIQuickTasks.makeOutlineRequest(profile: profile, key: "k", title: "论文",
                                                          pages: pages, pageCount: 3)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.urlRequest().httpBody)) as? [String: Any])
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        let content = try XCTUnwrap(messages.last?["content"] as? String)
        XCTAssertTrue(content.contains("[第 1 页]"))
        XCTAssertTrue(content.contains("引言"))
        XCTAssertTrue(content.contains("[第 2 页]"))
        XCTAssertFalse(content.contains("[第 4 页]"))
        XCTAssertFalse(content.contains("[第 3 页]"))
    }
}
