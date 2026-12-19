import XCTest
@testable import MathEditorCore

final class HostEditorTests: XCTestCase {
    func testFractionCanBeFilledAndExited() {
        let host = MemoryHost(text: "题目😀：")
        let editor = HostEditor(port: host)
        editor.insert(.fraction)
        XCTAssertEqual(host.before, "题目😀：\\frac{")
        XCTAssertEqual(editor.activeSlot, "分子")
        editor.insert("a+1")
        editor.nextSlot()
        XCTAssertEqual(host.before, "题目😀：\\frac{a+1}{")
        editor.insert("b")
        editor.nextSlot()
        XCTAssertEqual(host.text, "题目😀：\\frac{a+1}{b}")
        XCTAssertEqual(host.cursor, host.text.count)
        XCTAssertNil(editor.activeSlot)
    }

    func testDeletingEnteredTextMovesRemainingStops() {
        let host = MemoryHost()
        let editor = HostEditor(port: host)
        editor.insert(.fraction)
        editor.insert("abc")
        editor.deleteBackward()
        editor.nextSlot()
        editor.insert("z")
        editor.previousSlot()
        XCTAssertEqual(host.before, "\\frac{")
        XCTAssertEqual(host.text, "\\frac{ab}{z}")
    }

    func testExternalMoveInvalidatesSessionWithoutJumping() {
        let host = MemoryHost()
        let editor = HostEditor(port: host)
        editor.insert(.fraction)
        host.cursor = 0
        editor.nextSlot()
        XCTAssertEqual(host.cursor, 0)
        XCTAssertNil(editor.activeSlot)
    }

    func testHostRewriteAndDocumentChangeInvalidateSession() {
        for change in 0...1 {
            let host = MemoryHost()
            let editor = HostEditor(port: host)
            editor.insert(.fraction)
            if change == 0 { host.text = "rewritten"; host.cursor = 3 }
            else { host.identifier = UUID() }
            let cursor = host.cursor
            editor.nextSlot()
            XCTAssertEqual(host.cursor, cursor)
            XCTAssertNil(editor.activeSlot)
        }
    }

    func testUnavailableContextInsertsTextWithoutGuessingCaret() {
        let host = MemoryHost()
        host.exposesContext = false
        let editor = HostEditor(port: host)
        editor.insert(.fraction)
        XCTAssertEqual(host.text, "\\frac{}{}")
        XCTAssertEqual(host.cursor, host.text.count)
        XCTAssertNil(editor.activeSlot)
    }

    func testUnicodeEntryEndsAsciiOnlySessionAndKeepsInput() {
        let host = MemoryHost()
        let editor = HostEditor(port: host)
        editor.insert(.fraction)
        editor.insert("👨‍👩‍👧‍👦")
        let cursor = host.cursor
        editor.nextSlot()
        XCTAssertEqual(host.cursor, cursor)
        XCTAssertEqual(host.text, "\\frac{👨‍👩‍👧‍👦}{}")
        XCTAssertNil(editor.activeSlot)
    }

    func testManualArrowAndSelectionEndSession() {
        let host = MemoryHost()
        let editor = HostEditor(port: host)
        editor.insert(.fraction)
        editor.moveCaret(by: 1)
        XCTAssertNil(editor.activeSlot)
        host.selection = "x"
        editor.insert(.squareRoot)
        XCTAssertNil(editor.activeSlot)
    }

    func testStructuralDeletionDoesNotLeaveOldAnchors() {
        let host = MemoryHost()
        let editor = HostEditor(port: host)
        editor.insert(.fraction)
        editor.deleteBackward()
        XCTAssertEqual(host.text, "\\frac}{}")
        XCTAssertNil(editor.activeSlot)
    }

    func testHostRefusingCaretMoveCannotLeaveValidSession() {
        let host = MemoryHost()
        host.acceptsMove = false
        let editor = HostEditor(port: host)
        editor.insert(.fraction)
        XCTAssertEqual(host.cursor, host.text.count)
        XCTAssertNil(editor.activeSlot)
    }

    func testControlWordBoundaryUsesRealHostContext() {
        let host = MemoryHost(text: "\\alpha")
        let editor = HostEditor(port: host)
        editor.insert("x")
        XCTAssertEqual(host.text, "\\alpha x")
    }

    func testMatrixCellSelectionTracksCellsAndJumpTargets() throws {
        let host = MemoryHost(text: "答：")
        let editor = HostEditor(port: host)
        let matrix = try MatrixConfiguration(rows: 2, columns: 3, environment: .bmatrix)
        editor.insert(matrix)
        XCTAssertEqual(editor.activeSlot, "第 1 行 1 列")
        XCTAssertEqual(editor.matrixEditingState?.cells, ["", "", "", "", "", ""])
        editor.insert("1")
        XCTAssertEqual(editor.matrixEditingState?.cells, ["1", "", "", "", "", ""])
        XCTAssertTrue(editor.selectMatrixCell(row: 1, column: 2))
        XCTAssertEqual(editor.activeSlot, "第 2 行 3 列")
        editor.insert("6")
        XCTAssertEqual(editor.matrixEditingState?.activeRow, 1)
        XCTAssertEqual(editor.matrixEditingState?.activeColumn, 2)
        XCTAssertEqual(editor.matrixEditingState?.cells, ["1", "", "", "", "", "6"])
        XCTAssertTrue(editor.selectMatrixCell(row: 0, column: 0))
        editor.insert("0")
        XCTAssertEqual(editor.matrixEditingState?.cells, ["10", "", "", "", "", "6"])
        XCTAssertEqual(host.text, "答：\\begin{bmatrix}\n10 &  &  \\\\\n &  & 6\n\\end{bmatrix}")
        XCTAssertTrue(host.text.hasSuffix("\\end{bmatrix}"))
    }
}

final class MemoryHost: HostTextPort {
    var identifier = UUID()
    var text: String
    var cursor: Int
    var selection: String?
    var exposesContext = true
    var acceptsMove = true
    var before: String { String(text.prefix(cursor)) }
    var after: String { String(text.dropFirst(cursor)) }
    var snapshot: HostSnapshot {
        HostSnapshot(documentID: identifier, before: exposesContext ? before : nil,
                     after: exposesContext ? after : nil, selected: selection)
    }
    init(text: String = "") { self.text = text; cursor = text.count }
    func insert(_ value: String) {
        text.insert(contentsOf: value, at: text.index(text.startIndex, offsetBy: cursor))
        cursor += value.count
    }
    func deleteBackward() {
        guard cursor > 0 else { return }
        cursor -= 1
        text.remove(at: text.index(text.startIndex, offsetBy: cursor))
    }
    func moveCaret(by offset: Int) {
        if acceptsMove { cursor = min(text.count, max(0, cursor + offset)) }
    }
}
