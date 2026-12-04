import XCTest

final class AssistantHubUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    func testHubHeaderStabilityAndTabSwipes() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-openAssistantHub"]
        app.launch()

        let consent = app.buttons["同意并继续"].firstMatch
        if consent.waitForExistence(timeout: 3) { consent.tap() }

        let askSwitch = app.buttons["问 AI"].firstMatch
        XCTAssertTrue(askSwitch.waitForExistence(timeout: 12), "助手 Hub 没有出现")
        Thread.sleep(forTimeInterval: 0.8)
        snap(app, "1-ask")
        let askFrame = askSwitch.frame
        let closeFrame = app.buttons["完成"].firstMatch.frame

        app.swipeLeft()
        Thread.sleep(forTimeInterval: 0.9)
        snap(app, "2-swipe-agent")
        XCTAssertTrue(app.staticTexts["今天想让 Agent 做什么？"].waitForExistence(timeout: 4), "问 AI 左滑没有进入 Agent")
        let agentFrame = app.buttons["问 AI"].firstMatch.frame
        let agentClose = app.buttons["完成"].firstMatch.frame

        app.swipeLeft()
        Thread.sleep(forTimeInterval: 0.9)
        snap(app, "3-swipe-tasks")
        let tasksFrame = app.buttons["问 AI"].firstMatch.frame
        let tasksClose = app.buttons["完成"].firstMatch.frame

        app.swipeRight()
        Thread.sleep(forTimeInterval: 0.9)
        app.swipeRight()
        Thread.sleep(forTimeInterval: 0.9)
        snap(app, "4-back-to-ask")

        app.swipeRight()
        Thread.sleep(forTimeInterval: 0.9)
        snap(app, "5-list")
        XCTAssertTrue(app.textFields["搜索所有对话"].waitForExistence(timeout: 4), "右滑没有进入对话列表")

        app.swipeLeft()
        Thread.sleep(forTimeInterval: 0.9)
        snap(app, "6-back-to-chat")
        XCTAssertFalse(app.textFields["搜索所有对话"].exists, "左滑没有回到对话")

        XCTAssertEqual(askFrame.origin.x, agentFrame.origin.x, accuracy: 1.5, "问 AI 与 Agent 的切换按钮位置不一致")
        XCTAssertEqual(askFrame.origin.y, agentFrame.origin.y, accuracy: 1.5, "问 AI 与 Agent 的切换按钮高度不一致")
        XCTAssertEqual(agentFrame.origin.x, tasksFrame.origin.x, accuracy: 1.5, "Agent 与任务的切换按钮位置不一致")
        XCTAssertEqual(askFrame.origin.y, tasksFrame.origin.y, accuracy: 1.5, "问 AI 与任务的切换按钮高度不一致")
        XCTAssertEqual(closeFrame.origin.x, agentClose.origin.x, accuracy: 1.5, "完成按钮在切换时移动")
        XCTAssertEqual(agentClose.origin.x, tasksClose.origin.x, accuracy: 1.5, "完成按钮在切换时移动")
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
