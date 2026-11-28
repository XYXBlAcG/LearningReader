import XCTest
@testable import MathEditorCore

final class KeyboardCaseStateTests: XCTestCase {
    func testSingleTapTogglesUpperAndLower() {
        var controller = KeyboardCaseController()
        controller.toggleShift(at: 1)
        XCTAssertEqual(controller.state, .upper)
        controller.toggleShift(at: 10)
        XCTAssertEqual(controller.state, .lower)
    }

    func testDoubleTapEnablesCapsLock() {
        var controller = KeyboardCaseController()
        controller.toggleShift(at: 1)
        controller.toggleShift(at: 1.2)
        XCTAssertEqual(controller.state, .capsLock)
        XCTAssertTrue(controller.isCapsLocked)
    }

    func testCapsLockEndsOnNextTap() {
        var controller = KeyboardCaseController()
        controller.toggleShift(at: 1)
        controller.toggleShift(at: 1.2)
        controller.toggleShift(at: 5)
        XCTAssertEqual(controller.state, .lower)
    }

    func testTypingLetterClearsUpperButKeepsCapsLock() {
        var controller = KeyboardCaseController()
        controller.toggleShift(at: 1)
        controller.didInsertText("A")
        XCTAssertEqual(controller.state, .lower)

        controller.toggleShift(at: 5)
        controller.toggleShift(at: 5.1)
        controller.didInsertText("B")
        XCTAssertEqual(controller.state, .capsLock)
    }

    func testSymbolsDoNotClearUpper() {
        var controller = KeyboardCaseController()
        controller.toggleShift(at: 1)
        controller.didInsertText("+")
        XCTAssertEqual(controller.state, .upper)
    }

    func testSlowSecondTapIsNotCapsLock() {
        var controller = KeyboardCaseController()
        controller.toggleShift(at: 1)
        controller.toggleShift(at: 3)
        XCTAssertEqual(controller.state, .lower)
    }
}
