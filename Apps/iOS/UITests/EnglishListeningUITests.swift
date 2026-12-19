import XCTest

final class EnglishListeningUITests: XCTestCase {
    func testListeningPanelBindsMissingAudioAndAllowsBlankFinish() {
        let app = XCUIApplication()
        app.launchArguments = ["-openEnglishListening"]
        app.launch()
        let consent = app.buttons["同意并继续"].firstMatch
        if consent.waitForExistence(timeout: 5) { consent.tap() }
        let skipProfile = app.buttons["跳过"].firstMatch
        if skipProfile.waitForExistence(timeout: 2) { skipProfile.tap() }

        let end = app.buttons["结束听力"].firstMatch
        XCTAssertTrue(end.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["听力"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["共 3 段，按顺序播放。"].exists)

        let start = app.buttons["开始播放听力"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        let pause = app.buttons["暂停"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        pause.tap()
        let resume = app.buttons["继续"].firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 3))
        resume.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 3))
        app.buttons["停止"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["本部分已开始播放，按当前规则不能重播。"].waitForExistence(timeout: 3))

        end.tap()
        let confirm = app.buttons["确认交卷"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["本部分听力已结束"].waitForExistence(timeout: 5))
    }
}
