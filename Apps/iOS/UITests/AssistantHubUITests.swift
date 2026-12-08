import XCTest

final class AssistantHubUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    func testHubTapsAndSwipes() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-openAssistantHub"]
        app.launch()
        let consent = app.buttons["同意并继续"].firstMatch
        if consent.waitForExistence(timeout: 3) { consent.tap() }

        let ask = app.buttons["问 AI"].firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 12), "Hub 未打开")
        Thread.sleep(forTimeInterval: 0.6)
        snap(app, "01-ask")
        let askFrame = ask.frame
        let closeFrame = app.buttons["完成"].firstMatch.frame

        app.buttons["Agent"].firstMatch.tap()
        snap(app, "02-tap-agent-start")
        Thread.sleep(forTimeInterval: 0.1)
        snap(app, "03-tap-agent-mid")
        Thread.sleep(forTimeInterval: 0.8)
        snap(app, "04-tap-agent-end")
        XCTAssertTrue(app.staticTexts["今天想让 Agent 做什么？"].waitForExistence(timeout: 4), "点击 Agent 没有切换页面")
        let agentFrame = app.buttons["问 AI"].firstMatch.frame

        app.buttons["任务"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.8)
        snap(app, "05-tap-tasks")
        XCTAssertTrue(app.staticTexts["暂无 AI 任务"].waitForExistence(timeout: 4), "点击任务没有切换页面")
        let tasksFrame = app.buttons["问 AI"].firstMatch.frame

        app.swipeRight()
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(app.staticTexts["今天想让 Agent 做什么？"].waitForExistence(timeout: 4), "任务页右滑没有回到 Agent")
        app.swipeRight()
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(app.textFields["输入问题"].waitForExistence(timeout: 4), "Agent 页右滑没有回到问 AI")

        app.swipeRight()
        Thread.sleep(forTimeInterval: 0.8)
        snap(app, "06-list")
        XCTAssertTrue(app.textFields["搜索所有对话"].waitForExistence(timeout: 4), "问 AI 右滑没有进入对话列表")
        app.swipeLeft()
        Thread.sleep(forTimeInterval: 0.8)
        snap(app, "07-chat")
        XCTAssertTrue(app.textFields["输入问题"].waitForExistence(timeout: 4), "列表左滑没有回到对话")

        XCTAssertEqual(askFrame.origin.x, agentFrame.origin.x, accuracy: 1.5, "切换按钮在切换时移动")
        XCTAssertEqual(agentFrame.origin.x, tasksFrame.origin.x, accuracy: 1.5, "切换按钮在切换时移动")
        XCTAssertEqual(closeFrame.origin.x, app.buttons["完成"].firstMatch.frame.origin.x, accuracy: 1.5, "关闭按钮在切换时移动")
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

extension AssistantHubUITests {
    func testChatComposerWithKeyboard() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-openAssistantHub"]
        app.launch()
        let consent = app.buttons["同意并继续"].firstMatch
        if consent.waitForExistence(timeout: 3) { consent.tap() }
        let field = app.textFields["输入问题"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 12), "输入框没有出现")
        field.tap()
        Thread.sleep(forTimeInterval: 1.5)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "chat-keyboard"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue(app.keyboards.firstMatch.exists, "键盘没有出现")
    }

    func testHistoryListLayout() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-openAssistantHub"]
        app.launch()
        let consent = app.buttons["同意并继续"].firstMatch
        if consent.waitForExistence(timeout: 3) { consent.tap() }
        XCTAssertTrue(app.buttons["问 AI"].firstMatch.waitForExistence(timeout: 12))
        app.swipeRight()
        Thread.sleep(forTimeInterval: 1)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "history-list"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue(app.textFields["搜索所有对话"].exists)
    }
}
