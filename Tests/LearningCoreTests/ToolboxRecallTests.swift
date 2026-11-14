import XCTest
@testable import LearningCore
final class ToolboxRecallTests:XCTestCase {
    func testFieldsKeepMathAndSeparatePrerequisitesFromOutput()throws {
        let body="### 调用签名\n- 前置条件：$x>0$\n- 输出：结果\n- 否决条件：不连续\n### 识别信号\n看结构\n### 报错清单\n错误 → 原因\n### 例子\n其他"
        let fields=ToolboxRecall.fields(body)
        XCTAssertTrue(fields[.conditions]?.contains("$x>0$")==true)
        XCTAssertTrue(fields[.conditions]?.contains("不连续")==true)
        XCTAssertFalse(fields[.conditions]?.contains("输出")==true)
        XCTAssertEqual(fields[.signals],"看结构")
        XCTAssertEqual(fields[.mistakes],"错误 → 原因")
        let multiline=ToolboxRecall.fields("### 调用签名\n- 前置条件：\n$$\nx>0\n$$\n- 输出：值\n### 报错清单\n错误")
        XCTAssertTrue(multiline[.conditions]?.contains("$$\nx>0\n$$")==true)
    }
    func testBoldFieldsAndFences() {
        let fields=ToolboxRecall.fields("**前置条件**：\n条件\n**否决条件**：否决\n**识别信号**：识别\n```\n### 伪标题\n```\n**报错清单**：错误")
        XCTAssertTrue(fields[.conditions]?.contains("条件")==true)
        XCTAssertTrue(fields[.conditions]?.contains("### 否决条件")==true)
        XCTAssertTrue(fields[.signals]?.contains("伪标题")==true)
        XCTAssertEqual(fields[.mistakes],"错误")
    }
}
