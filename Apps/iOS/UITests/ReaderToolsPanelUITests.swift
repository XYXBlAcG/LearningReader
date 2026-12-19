import XCTest

final class ReaderToolsPanelUITests: XCTestCase {
    func testToolsPanelHeaderLayout() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-openToolsPanel"]
        app.launch()
        let consent = app.buttons["同意并继续"].firstMatch
        if consent.waitForExistence(timeout: 3) { consent.tap() }
        let skipProfile = app.buttons["跳过"].firstMatch
        if skipProfile.waitForExistence(timeout: 2) { skipProfile.tap() }
        XCTAssertTrue(app.staticTexts["本页"].waitForExistence(timeout: 12), "本页面板没有出现")
        Thread.sleep(forTimeInterval: 0.8)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "tools-panel"
        shot.lifetime = .keepAlways
        add(shot)

        let title = app.staticTexts["本页"].frame
        let close = app.buttons["关闭本页工具"].frame
        let screen = app.windows.firstMatch.frame
        XCTAssertFalse(app.buttons["本地讲解"].exists, "本页头部不应再显示本地讲解按钮")
        XCTAssertEqual(title.midX, screen.midX, accuracy: 2, "标题未居中")
        XCTAssertGreaterThan(close.minX, title.midX, "关闭按钮应位于标题右侧")
    }
}
