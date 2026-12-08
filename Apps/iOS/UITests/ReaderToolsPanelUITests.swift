import XCTest

final class ReaderToolsPanelUITests: XCTestCase {
    func testToolsPanelHeaderLayout() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-openToolsPanel"]
        app.launch()
        let consent = app.buttons["同意并继续"].firstMatch
        if consent.waitForExistence(timeout: 3) { consent.tap() }
        XCTAssertTrue(app.staticTexts["本页"].waitForExistence(timeout: 12), "本页面板没有出现")
        Thread.sleep(forTimeInterval: 0.8)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "tools-panel"
        shot.lifetime = .keepAlways
        add(shot)

        let title = app.staticTexts["本页"].frame
        let library = app.buttons["本地讲解"].frame
        let close = app.buttons["关闭本页工具"].frame
        let screen = app.windows.firstMatch.frame
        XCTAssertEqual(title.midX, screen.midX, accuracy: 2, "标题未居中")
        XCTAssertEqual(library.midY, close.midY, accuracy: 1.5, "两个按钮未垂直居中对齐")
        XCTAssertGreaterThan(close.minX, library.minX, "完成应在本地讲解右侧")
    }
}
