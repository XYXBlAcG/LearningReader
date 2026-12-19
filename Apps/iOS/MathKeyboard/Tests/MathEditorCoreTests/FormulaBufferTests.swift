import XCTest
@testable import MathEditorCore

final class FormulaBufferTests: XCTestCase {
    func testNestedFormulaReturnsToParentSlots() {
        var buffer = FormulaBuffer()
        buffer.apply(.template(.fraction))
        buffer.apply(.text("x"))
        buffer.apply(.template(.superscript))
        buffer.apply(.text("2"))
        buffer.apply(.nextSlot)
        buffer.apply(.text("+1"))
        buffer.apply(.nextSlot)
        buffer.apply(.template(.squareRoot))
        buffer.apply(.text("x"))
        buffer.apply(.nextSlot)
        buffer.apply(.nextSlot)
        XCTAssertEqual(buffer.latex, "\\frac{x^{2}+1}{\\sqrt{x}}")
        XCTAssertEqual(buffer.caretOffset, buffer.latex.count)
    }

    func testMatrixVisitsEveryCellAndExits() throws {
        var buffer = FormulaBuffer()
        buffer.apply(.matrix(try MatrixConfiguration(rows: 3, columns: 3, environment: .pmatrix)))
        for value in 1...9 { buffer.apply(.text(String(value))); buffer.apply(.nextSlot) }
        XCTAssertEqual(buffer.latex, "\\begin{pmatrix}\n1 & 2 & 3 \\\\\n4 & 5 & 6 \\\\\n7 & 8 & 9\n\\end{pmatrix}")
        XCTAssertEqual(buffer.caretOffset, buffer.latex.count)
    }

    func testMatrixBoundsAreRejected() {
        XCTAssertThrowsError(try MatrixConfiguration(rows: 0, columns: 2, environment: .bmatrix))
        XCTAssertThrowsError(try MatrixConfiguration(rows: 7, columns: 2, environment: .bmatrix))
    }

    func testUnicodeAndMoveUseWholeGraphemes() {
        var buffer = FormulaBuffer()
        buffer.apply(.text("中👨‍👩‍👧‍👦e\u{301}"))
        buffer.apply(.move(-1))
        buffer.apply(.deleteBackward)
        XCTAssertEqual(buffer.latex, "中e\u{301}")
        XCTAssertEqual(buffer.caretOffset, 1)
    }

    func testUndoRedoIncludesCursorAndNestedStructure() {
        var buffer = FormulaBuffer()
        buffer.apply(.template(.fraction))
        let first = buffer.document
        buffer.apply(.text("a"))
        buffer.undo()
        XCTAssertEqual(buffer.document, first)
        buffer.redo()
        XCTAssertEqual(buffer.latex, "\\frac{a}{}")
        buffer.undo()
        buffer.apply(.text("b"))
        XCTAssertFalse(buffer.canRedo)
    }

    func testPreviousCellAndStructuralDeleteAreReversible() {
        var buffer = FormulaBuffer()
        buffer.apply(.template(.fraction))
        buffer.apply(.text("a"))
        buffer.apply(.nextSlot)
        buffer.apply(.text("b"))
        buffer.apply(.previousSlot)
        XCTAssertEqual(buffer.activeSlot, "分子")
        buffer.apply(.nextSlot)
        buffer.apply(.nextSlot)
        buffer.apply(.deleteBackward)
        XCTAssertEqual(buffer.latex, "")
        buffer.undo()
        XCTAssertEqual(buffer.latex, "\\frac{a}{b}")
    }

    func testEveryTemplateSerializesThroughSameTree() {
        for template in FormulaTemplate.allCases {
            var buffer = FormulaBuffer()
            buffer.apply(.template(template))
            XCTAssertEqual(buffer.latex, template.generated.text)
            XCTAssertTrue(buffer.document.isValid)
        }
    }

    func testCommandBoundariesAndOutputWrappers() {
        var buffer = FormulaBuffer()
        buffer.apply(.text("\\alpha"))
        buffer.apply(.text("x"))
        XCTAssertEqual(buffer.latex, "\\alpha x")
        XCTAssertEqual(FormulaOutput.inline.wrap(buffer.latex), "$\\alpha x$")
        XCTAssertEqual(FormulaOutput.display.wrap("x"), "$$\nx\n$$")
    }

    func testTransposePreservesCellContents() throws {
        var buffer = FormulaBuffer()
        buffer.apply(.matrix(try MatrixConfiguration(rows: 2, columns: 3, environment: .bmatrix)))
        for value in 1...6 { buffer.apply(.text(String(value))); if value < 6 { buffer.apply(.nextSlot) } }
        buffer.apply(.transposeMatrix)
        XCTAssertEqual(buffer.latex, "\\begin{bmatrix}\n1 & 4 \\\\\n2 & 5 \\\\\n3 & 6\n\\end{bmatrix}")
        XCTAssertTrue(buffer.document.isValid)
    }

    func testMatrixResizePreservesExistingCells() throws {
        var buffer = FormulaBuffer()
        buffer.apply(.matrix(try MatrixConfiguration(rows: 2, columns: 2, environment: .bmatrix)))
        buffer.apply(.text("x"))
        buffer.apply(.resizeMatrix(rows: 3, columns: 2))
        XCTAssertTrue(buffer.latex.contains("x & "))
        XCTAssertTrue(buffer.document.isValid)
        buffer.undo()
        XCTAssertEqual(buffer.latex, "\\begin{bmatrix}\nx &  \\\\\n & \n\\end{bmatrix}")
    }

    func testDraftRoundTripPreservesCursorAndNodeIdentity() throws {
        var buffer = FormulaBuffer()
        buffer.apply(.template(.fraction))
        buffer.apply(.text("1"))
        let data = try JSONEncoder().encode(buffer.document)
        let loaded = try JSONDecoder().decode(FormulaDocument.self, from: data)
        XCTAssertEqual(loaded, buffer.document)
        XCTAssertTrue(loaded.isValid)
    }

    func testPreviousNavigationAfterTrailingTextCanReturnToStructure() {
        var buffer = FormulaBuffer()
        buffer.apply(.template(.squareRoot))
        buffer.apply(.text("x"))
        buffer.apply(.nextSlot)
        buffer.apply(.text("+1"))
        XCTAssertTrue(buffer.canGoPrevious)
        buffer.apply(.previousSlot)
        XCTAssertEqual(buffer.caretOffset, "\\sqrt{x}".count)
    }

    func testClearingDraftCanBeUndone() {
        var buffer = FormulaBuffer()
        buffer.apply(.template(.fraction))
        buffer.apply(.text("x"))
        let document = buffer.document
        buffer.apply(.clear)
        XCTAssertEqual(buffer.latex, "")
        buffer.undo()
        XCTAssertEqual(buffer.document, document)
    }

    func testMultiplicationAndUnicodeCatalog() {
        XCTAssertEqual(MathSymbol.multiplication.output(.latex), "\\times")
        XCTAssertEqual(MathSymbol.multiplication.output(.unicode), "×")
        XCTAssertEqual(MathSymbol.alpha.output(.latex), "\\alpha")
    }

    func testComparisonSymbolsEmitLatexAndUnicode() {
        XCTAssertEqual(MathSymbol.less.label, "<")
        XCTAssertEqual(MathSymbol.less.output(.latex), "<")
        XCTAssertEqual(MathSymbol.less.output(.unicode), "<")
        XCTAssertEqual(MathSymbol.greater.label, ">")
        XCTAssertEqual(MathSymbol.greater.output(.latex), ">")
        XCTAssertEqual(MathSymbol.greater.output(.unicode), ">")
        var buffer = FormulaBuffer()
        buffer.apply(.text(MathSymbol.less.output(.latex)))
        buffer.apply(.text("x"))
        buffer.apply(.text(MathSymbol.greater.output(.latex)))
        buffer.apply(.text("2"))
        XCTAssertEqual(buffer.latex, "<x>2")
    }

    func testMatrixEditingStateTracksCellsAndCellSelection() throws {
        var buffer = FormulaBuffer()
        buffer.apply(.matrix(try MatrixConfiguration(rows: 2, columns: 3, environment: .bmatrix)))
        XCTAssertEqual(buffer.matrixEditingState?.rows, 2)
        XCTAssertEqual(buffer.matrixEditingState?.columns, 3)
        XCTAssertEqual(buffer.matrixEditingState?.activeRow, 0)
        XCTAssertEqual(buffer.matrixEditingState?.activeColumn, 0)
        buffer.apply(.text("1"))
        buffer.apply(.matrixCell(row: 1, column: 2))
        XCTAssertEqual(buffer.matrixEditingState?.activeRow, 1)
        XCTAssertEqual(buffer.matrixEditingState?.activeColumn, 2)
        XCTAssertEqual(buffer.matrixEditingState?.cells, ["1", "", "", "", "", ""])
        buffer.apply(.text("6"))
        XCTAssertEqual(buffer.matrixEditingState?.cells, ["1", "", "", "", "", "6"])
        XCTAssertEqual(buffer.latex, "\\begin{bmatrix}\n1 &  &  \\\\\n &  & 6\n\\end{bmatrix}")
    }
}
