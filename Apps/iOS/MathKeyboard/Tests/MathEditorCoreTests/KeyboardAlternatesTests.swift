import XCTest
@testable import MathEditorCore

final class KeyboardAlternatesTests: XCTestCase {
    func testShortcutsChooseLatinOrGreekWithConfiguredOutput() {
        XCTAssertEqual(KeyboardAlternate.options(for: "α").map(\.label), ["a", "A"])
        let option = KeyboardAlternate.options(for: "a")[0]
        for (mode, expected) in [(SymbolOutput.latex, "\\alpha"), (.unicode, "α")] {
            var buffer = FormulaBuffer()
            buffer.apply(option.edit(output: mode))
            XCTAssertEqual(buffer.latex, expected)
        }
        XCTAssertTrue(KeyboardAlternate.options(for: "5").isEmpty)
    }

    func testRootCandidatesKeepRadicandAndCustomIndexSlots() {
        let options = KeyboardAlternate.roots
        XCTAssertEqual(options.map(\.label), ["√", "∛", "∜", "ⁿ√"])
        for (option, expected) in zip(options, ["\\sqrt{x}", "\\sqrt[3]{x}", "\\sqrt[4]{x}"]) {
            var buffer = FormulaBuffer()
            buffer.apply(option.edit(output: .latex))
            buffer.apply(.text("x"))
            XCTAssertEqual(buffer.latex, expected)
        }
        var custom = FormulaBuffer()
        custom.apply(options[3].edit(output: .latex))
        custom.apply(.text("7"))
        custom.apply(.nextSlot)
        custom.apply(.text("y"))
        XCTAssertEqual(custom.latex, "\\sqrt[7]{y}")
    }

    func testComparisonAndOperatorAlternates() {
        XCTAssertEqual(KeyboardAlternate.options(for: "<").map(\.label), ["≤", ">"])
        XCTAssertEqual(KeyboardAlternate.options(for: ">").map(\.label), ["≥", "<"])
        XCTAssertEqual(KeyboardAlternate.options(for: "=").map(\.label), ["≠", "≈"])
        XCTAssertEqual(KeyboardAlternate.options(for: ".").map(\.label), [","])
        XCTAssertEqual(KeyboardAlternate.options(for: "0").map(\.label), ["%"])
        XCTAssertEqual(KeyboardAlternate.options(for: "≤").map(\.label), ["<", "≥"])
    }
}
