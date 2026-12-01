import XCTest
@testable import AICore

final class AIOutputMarkdownTests: XCTestCase {
    func testConvertsInlineDelimitersOnOneLine() {
        let source = "由 \\(x^2+y^2\\) 与 \\(\\frac{a}{b}\\) 可得。"
        XCTAssertEqual(AIOutputMarkdown.note(source), "由 $x^2+y^2$ 与 $\\frac{a}{b}$ 可得。\n")
    }

    func testConvertsDisplayDelimitersIntoBlockFormulas() {
        let source = "先看这个：\n\\[\nA=\\int_0^1 f(x)\\,dx\n\\]\n然后继续。"
        XCTAssertEqual(AIOutputMarkdown.note(source), "先看这个：\n\n$$\nA=\\int_0^1 f(x)\\,dx\n$$\n\n然后继续。\n")
    }

    func testConvertsSingleLineDisplayFormula() {
        let source = "结论 \\[ a+b=c \\] 成立。"
        XCTAssertEqual(AIOutputMarkdown.note(source), "结论\n\n$$\na+b=c\n$$\n\n成立。\n")
    }

    func testRemovesClassroomSourceMarkers() {
        let source = "分割越细越接近面积。[S1 p1] 达布和给出上下夹逼。[S2]"
        XCTAssertEqual(AIOutputMarkdown.note(source), "分割越细越接近面积。 达布和给出上下夹逼。\n")
    }

    func testLeavesFencedCodeUntouched() {
        let source = "示例：\n```latex\n\\(x\\)\n\\[\ny\n\\]\n[S1 p1]\n```\n正文 \\(z\\)。"
        XCTAssertEqual(AIOutputMarkdown.note(source), "示例：\n```latex\n\\(x\\)\n\\[\ny\n\\]\n[S1 p1]\n```\n正文 $z$。\n")
    }

    func testIsIdempotentAndKeepsRepositoryMarkdown() {
        let source = "行内 $x^2$ 与\n\n$$\ny^2\n$$\n\n均已符合规范。"
        let once = AIOutputMarkdown.note(source)
        XCTAssertEqual(once, source + "\n")
        XCTAssertEqual(AIOutputMarkdown.note(once), once)
    }

    func testCollapsesExtraBlankLinesAroundConvertedBlocks() {
        let source = "前文\n\n\\[\nx=1\n\\]\n\n\n后文"
        XCTAssertEqual(AIOutputMarkdown.note(source), "前文\n\n$$\nx=1\n$$\n\n后文\n")
    }
}

final class ClassroomNotePromptTests: XCTestCase {
    func testPromptRequiresRepositoryMarkdownContract() {
        let prompt = AIPrompts.classroomNote
        XCTAssertTrue(prompt.contains("学科 · 主题"))
        XCTAssertTrue(prompt.contains("$...$"))
        XCTAssertTrue(prompt.contains("$$"))
        XCTAssertTrue(prompt.contains("例一"))
        XCTAssertTrue(prompt.contains("### 直觉"))
        XCTAssertTrue(prompt.contains("### 严谨过程"))
        XCTAssertTrue(prompt.contains("阅读标记"))
        XCTAssertTrue(prompt.contains("待核实"))
        XCTAssertTrue(prompt.contains("只输出 Markdown 正文"))
    }
}
