import XCTest
@testable import LearningCore
final class ToolboxTests:XCTestCase {
    func testExtractsOneCardAndIgnoresFencedHeadings()throws {
        let text="## C-ONE-01 方法\n> 一句话：先判断\n### 步骤\n```text\n## 假标题\n```\n继续\n## C-ONE-02 下一张\n其他"
        let body=try CourseToolbox.block(source:text,heading:"C-ONE-01 方法")
        XCTAssertTrue(body.contains("继续"));XCTAssertFalse(body.contains("下一张"))
        XCTAssertThrowsError(try CourseToolbox.block(source:text,heading:"不存在"))
    }
    func testResolvesRelativeLinksWithoutEscapingCourse()throws {
        XCTAssertEqual(CourseToolbox.resolve("../../数学练习/a.md#3",from:"数学笔记/工具库/a.md"),"数学练习/a.md#3")
        XCTAssertNil(CourseToolbox.resolve("../../../outside.md",from:"数学笔记/工具库/a.md"))
    }
}
extension ToolboxTests {
    func testRealCourseWhenProvided()throws {
        guard let path=ProcessInfo.processInfo.environment["TOOLBOX_COURSE"] else{throw XCTSkip("Provide TOOLBOX_COURSE for a local course check")}
        let course=try CourseIndexer.build(root:URL(fileURLWithPath:path),configuration:.standard)
        let catalog=try CourseToolbox.load(course)
        XCTAssertEqual(catalog.cards.count,66)
        XCTAssertEqual(catalog.cards.filter{$0.status=="ready"}.count,62)
        XCTAssertEqual(catalog.bindings.count,498)
        for binding in catalog.bindings{XCTAssertEqual(catalog.toolIDs(path:binding.file,number:binding.number),Set(binding.tools))}
        XCTAssertTrue(catalog.toolIDs(path:"不存在.md",number:1).isEmpty)
        XCTAssertTrue(catalog.toolIDs(path:catalog.bindings[0].file,number:nil).isEmpty)
        for card in catalog.cards where card.status=="ready"{XCTAssertEqual(ToolboxRecall.fields(card.body).count,3,card.id)}
        XCTAssertTrue(catalog.cards.filter{$0.status=="ready"}.allSatisfy{!$0.summary.isEmpty && !$0.body.isEmpty})
    }
}
extension ToolboxTests {
    func testLoadsConfiguredRegistryAndBoldSummary()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        try FileManager.default.createDirectory(at:root.appendingPathComponent("notes"),withIntermediateDirectories:true)
        try Data("# 课程".utf8).write(to:root.appendingPathComponent("README.md"))
        try Data("# 工具\n\n## M-01 方法\n\n**一句话**：先判断，再计算。\n\n**步骤**：先定型。".utf8).write(to:root.appendingPathComponent("notes/cards.md"))
        let registry=#"{"schemaVersion":1,"tools":[{"id":"M-01","name":"方法","tier":"A","subject":"数学","family":"M","card":"notes/cards.md","cardHeading":"M-01 方法","anchor":"m-01-方法","status":"ready"}]}"#
        try Data(registry.utf8).write(to:root.appendingPathComponent("registry.json"))
        let manifest=CourseManifest(schemaVersion:1,title:"课程",entry:"README.md",sections:[.init(kind:.note,path:"notes",title:"笔记")],assets:[],toolboxRegistry:"registry.json",toolboxBindings:"bindings")
        try JSONEncoder().encode(manifest).write(to:root.appendingPathComponent("course.json"))
        let course=try CourseIndexer.build(root:root,configuration:.standard)
        let catalog=try CourseToolbox.load(course)
        XCTAssertEqual(catalog.cards.first?.summary,"先判断，再计算。")
        XCTAssertEqual(catalog.documentKinds["notes/cards.md"],.note)
        XCTAssertTrue(catalog.bindings.isEmpty)
        try Data(registry.replacingOccurrences(of:"M-01 方法",with:"不存在").utf8).write(to:root.appendingPathComponent("registry.json"))
        XCTAssertThrowsError(try CourseToolbox.load(course))
    }
}
