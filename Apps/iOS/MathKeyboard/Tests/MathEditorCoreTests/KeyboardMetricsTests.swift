import XCTest
@testable import MathEditorCore

final class KeyboardMetricsTests: XCTestCase {
    func testPortraitPanelMatchesMetricSums() {
        let height = KeyboardMetrics.panelHeight(compact: false, showsFavorites: true, showsSymbols: true, showsNavigation: true)
        let expected = KeyboardMetrics.categoryHeight
            + KeyboardMetrics.bodyNormalHeight
            + KeyboardMetrics.bottomHeight
            + KeyboardMetrics.favoritesHeight
            + KeyboardMetrics.symbolsHeight
            + KeyboardMetrics.navigationHeight
            + 5 * KeyboardMetrics.spacing
        XCTAssertEqual(height, expected, accuracy: 0.001)
    }

    func testCompactPanelStaysWithinLandscapeHeight() {
        let height = KeyboardMetrics.panelHeight(compact: true, showsFavorites: false, showsSymbols: false, showsNavigation: false)
        XCTAssertLessThanOrEqual(height, 260)
    }

    func testKeyHeightFillsBodyWithoutOverflow() {
        for rows in 3...5 {
            let keyHeight = KeyboardMetrics.keyHeight(rows: rows, compact: false)
            let occupied = CGFloat(rows) * keyHeight + CGFloat(rows - 1) * KeyboardMetrics.rowSpacing(compact: false)
            XCTAssertEqual(occupied, KeyboardMetrics.bodyNormalHeight, accuracy: 0.001)
        }
    }

    func testCompactKeyHeightIsNotTiny() {
        XCTAssertGreaterThanOrEqual(KeyboardMetrics.keyHeight(rows: 4, compact: true), 30)
    }

    func testCompactRowsUseTighterSpacing() {
        XCTAssertLessThan(KeyboardMetrics.rowSpacing(compact: true), KeyboardMetrics.rowSpacing(compact: false))
    }

    func testBodyHeightIsTallerInPortrait() {
        XCTAssertGreaterThan(KeyboardMetrics.bodyNormalHeight, KeyboardMetrics.bodyCompactHeight)
    }
}
