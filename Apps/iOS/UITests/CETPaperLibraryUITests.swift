import XCTest

final class CETPaperLibraryUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-openCETLibrary"]
        app.launch()
        let consent = app.buttons["同意并继续"].firstMatch
        if consent.waitForExistence(timeout: 20) { consent.tap() }
        let skipProfile = app.buttons["跳过"].firstMatch
        if skipProfile.waitForExistence(timeout: 2) { skipProfile.tap() }
        for _ in 0..<3 {
            let alert = app.alerts.buttons["知道了"].firstMatch
            if !alert.waitForExistence(timeout: 2) { break }
            alert.tap()
        }
        return app
    }

    func testCETLibraryShowsRecentSets() {
        let app = launch()
        XCTAssertTrue(app.navigationBars["四六级真题库"].waitForExistence(timeout: 15))
        selectPublicCatalog(app)
        XCTAssertTrue(app.buttons["四级"].exists)
        let row = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "2026 年 6 月 CET-4 第一套")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
    }

    private func selectPublicCatalog(_ app: XCUIApplication) {
        let publicTab = app.buttons["公开题库"].firstMatch
        if publicTab.waitForExistence(timeout: 5) { publicTab.tap() }
    }

    func testPrivateCatalogEntryIsAvailable() {
        let app = launch()
        XCTAssertTrue(app.navigationBars["四六级真题库"].waitForExistence(timeout: 15))
        let privateTab = app.buttons["我的题库"].firstMatch
        XCTAssertTrue(privateTab.waitForExistence(timeout: 5))
        privateTab.tap()

        let signIn = app.buttons["登录 GitHub"].firstMatch
        let repository = app.staticTexts["题库仓库"].firstMatch
        let privateHint = app.staticTexts
            .containing(NSPredicate(format: "label CONTAINS %@", "我的题库保存在你的私有 GitHub 仓库里"))
            .firstMatch
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if signIn.exists || repository.exists || privateHint.exists { break }
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTAssertTrue(signIn.exists || repository.exists || privateHint.exists,
                      "切换到我的题库后没有显示登录或仓库信息：\(app.debugDescription)")
    }

    private func scrollToRow(_ app: XCUIApplication, label: String) -> XCUIElement {
        let row = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
        for _ in 0..<10 where !(row.exists && row.isHittable) {
            app.swipeDown()
        }
        for _ in 0..<16 {
            if row.exists && row.isHittable { break }
            app.swipeUp()
        }
        return row
    }

    func testCETLibraryDownloadsAndPreviews() {
        let app = launch()
        XCTAssertTrue(app.navigationBars["四六级真题库"].waitForExistence(timeout: 30))
        selectPublicCatalog(app)
        let row = scrollToRow(app, label: "2024 年 12 月 CET-4 第一套")
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 0.8)
        row.tap()

        // Download + OCR + answer extraction can take a while on first run.
        let result = app.staticTexts["解析结果"].firstMatch
        if !result.waitForExistence(timeout: 5) {
            // A tap that lands while the list is still decelerating is dropped.
            row.tap()
        }
        XCTAssertTrue(result.waitForExistence(timeout: 240),
                      "没有出现解析结果：\(app.debugDescription)")
        let importButton = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "导入到")).firstMatch
        XCTAssertTrue(importButton.waitForExistence(timeout: 5))
    }
}
