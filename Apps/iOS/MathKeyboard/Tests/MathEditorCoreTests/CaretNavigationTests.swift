import XCTest
@testable import MathEditorCore
final class CaretNavigationTests:XCTestCase {
    func testLinesPreserveColumnAndClampUnicode(){
        XCTAssertEqual(CaretNavigation.verticalOffset(before:"abc\nxy",after:"z\n😀q",direction:-1),-4)
        XCTAssertEqual(CaretNavigation.verticalOffset(before:"abc\nxy",after:"z\n😀q",direction:1),4)
        XCTAssertEqual(CaretNavigation.verticalOffset(before:"ab",after:"c",direction:1),0)
    }
}
