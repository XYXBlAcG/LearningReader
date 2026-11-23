import XCTest
@testable import MathEditorCore

final class TemplateTests: XCTestCase {
    func testFractionSlotsAreDerivedFromSegments() {
        let generated = FormulaTemplate.fraction.generated
        XCTAssertEqual(generated.text, "\\frac{}{}")
        XCTAssertEqual(generated.stops.map(\.offset), [6, 8, 9])
        XCTAssertEqual(generated.stops.map(\.label), ["分子", "分母", "完成"])
    }

    func testEveryTemplateHasValidOrderedStopsAndExit() {
        for template in FormulaTemplate.allCases {
            let generated = template.generated
            XCTAssertEqual(generated.stops.last?.offset, generated.text.count)
            XCTAssertEqual(generated.stops.map(\.offset), generated.stops.map(\.offset).sorted())
            XCTAssertTrue(generated.text.utf8.allSatisfy { $0 < 128 })
        }
    }

    func testRootAndScriptEmitStandardLatex() {
        XCTAssertEqual(FormulaTemplate.squareRoot.generated.text, "\\sqrt{}")
        XCTAssertEqual(FormulaTemplate.superscript.generated.text, "^{}")
        XCTAssertEqual(FormulaTemplate.subscript.generated.text, "_{}")
    }

    func testCommandBoundarySeparatesOnlyControlWordsAndLetters() {
        XCTAssertEqual(LatexBoundary.insertion("x", after: "\\alpha"), " x")
        XCTAssertEqual(LatexBoundary.insertion("2", after: "\\alpha"), "2")
        XCTAssertEqual(LatexBoundary.insertion("\\beta", after: "\\alpha"), "\\beta")
        XCTAssertEqual(LatexBoundary.insertion("x", after: "\\alpha{}"), "x")
        XCTAssertEqual(LatexBoundary.insertion("x", after: "\\\\alpha"), "x")
        XCTAssertEqual(LatexBoundary.insertion("x", after: nil), "x")
        XCTAssertEqual(LatexBoundary.insertion("中", after: "\\alpha"), "中")
    }
}
