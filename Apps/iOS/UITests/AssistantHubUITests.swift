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
        let skipProfile = app.buttons["跳过"].firstMatch
        if skipProfile.waitForExistence(timeout: 2) { skipProfile.tap() }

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
    func testLearnerProfileOnboardingScreens() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-zhixu.betaConsentRevision", "2026-12-19",
                               "-zhixu.learnerProfileOnboarding.v1", "NO"]
        app.launch()
        let consent = app.buttons["同意并继续"].firstMatch
        if consent.waitForExistence(timeout: 3) { consent.tap() }
        XCTAssertTrue(app.staticTexts["你现在处于哪个学习阶段？"].waitForExistence(timeout: 12), "首次画像未出现")
        let skip = app.buttons["跳过"].firstMatch
        XCTAssertTrue(skip.exists, "首次画像缺少跳过按钮")
        snap(app, "profile-01-identity")
        app.staticTexts["本科生"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.3)
        snap(app, "profile-01-selected")
        app.buttons["继续"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["你用知序主要在忙什么？"].waitForExistence(timeout: 4))
        Thread.sleep(forTimeInterval: 0.4)
        app.staticTexts["备考练习"].firstMatch.tap()
        app.staticTexts["拓展理解"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.3)
        snap(app, "profile-02-purposes")
        app.buttons["继续"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["希望 AI 讲得多细？"].waitForExistence(timeout: 4))
        Thread.sleep(forTimeInterval: 0.4)
        app.staticTexts["完整展开"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.3)
        snap(app, "profile-03-detail")
        app.buttons["保存并开启"].firstMatch.tap()
        XCTAssertTrue(app.buttons["设置"].firstMatch.waitForExistence(timeout: 8), "保存后没有进入首页")
        Thread.sleep(forTimeInterval: 0.8)
        snap(app, "profile-04-home")
        app.buttons["设置"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 4))
        Thread.sleep(forTimeInterval: 0.4)
        snap(app, "profile-05-settings")
        let ai = app.buttons["AI 服务"].firstMatch
        XCTAssertTrue(ai.waitForExistence(timeout: 4))
        ai.tap()
        let memory = app.staticTexts["学习档案与讲解偏好"].firstMatch
        for _ in 0..<5 where !memory.isHittable { app.swipeUp() }
        XCTAssertTrue(memory.waitForExistence(timeout: 4))
        let summary = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "已建立学习画像")).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 4), "设置页未显示已建立学习画像")
        Thread.sleep(forTimeInterval: 0.4)
        snap(app, "profile-06-ai-settings")
    }

    func testSettingsWarmCanvasScreens() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-zhixu.betaConsentRevision", "2026-12-19",
                               "-zhixu.learnerProfileOnboarding.v1", "YES"]
        app.launch()
        let consent = app.buttons["同意并继续"].firstMatch
        if consent.waitForExistence(timeout: 3) { consent.tap() }
        let settings = app.buttons["设置"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 12), "首页没有设置入口")
        Thread.sleep(forTimeInterval: 0.5)
        snap(app, "settings-00-home")
        settings.tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 4))
        Thread.sleep(forTimeInterval: 0.5)
        snap(app, "settings-01-root")
        let privacy = app.buttons["隐私与数据"].firstMatch
        for _ in 0..<4 where !privacy.isHittable { app.swipeUp() }
        XCTAssertTrue(privacy.waitForExistence(timeout: 4))
        privacy.tap()
        XCTAssertTrue(app.staticTexts["隐私与数据"].firstMatch.waitForExistence(timeout: 4))
        Thread.sleep(forTimeInterval: 0.5)
        snap(app, "settings-02-privacy")
    }
}

extension AssistantHubUITests {
    func testChatComposerWithKeyboard() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-openAssistantHub"]
        app.launch()
        let consent = app.buttons["同意并继续"].firstMatch
        if consent.waitForExistence(timeout: 3) { consent.tap() }
        let skipProfile = app.buttons["跳过"].firstMatch
        if skipProfile.waitForExistence(timeout: 2) { skipProfile.tap() }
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
        let skipProfile = app.buttons["跳过"].firstMatch
        if skipProfile.waitForExistence(timeout: 2) { skipProfile.tap() }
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

extension AssistantHubUITests {
    func testGlobalSearchLayout() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-zhixu.betaConsentRevision", "2026-12-19",
                               "-zhixu.learnerProfileOnboarding.v1", "YES"]
        app.launch()
        let consent = app.buttons["同意并继续"].firstMatch
        if consent.waitForExistence(timeout: 3) { consent.tap() }
        let search = app.buttons["搜索"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 12), "首页没有搜索入口")
        search.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 4), "缺少搜索输入框")
        Thread.sleep(forTimeInterval: 0.5)
        snap(app, "search-00-empty")
        field.tap()
        field.typeText("极限")
        Thread.sleep(forTimeInterval: 1.2)
        snap(app, "search-01-results")
        let close = app.buttons["关闭"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 2), "缺少关闭搜索按钮")
        close.tap()
        Thread.sleep(forTimeInterval: 0.8)
        snap(app, "search-02-closed")
        XCTAssertTrue(search.waitForExistence(timeout: 4), "关闭后没有回到首页")
    }
}
