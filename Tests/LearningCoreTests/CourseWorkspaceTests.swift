import XCTest
@testable import LearningCore

final class CourseWorkspaceTests:XCTestCase {
    func testConfirmedRevisionKeepsBaseUntilSubmission() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let base = try fixture(root.appendingPathComponent("base"), text: "课程")
        let workspace = CourseWorkspace(directory: root.appendingPathComponent("workspace"))
        let path = "练习/原题.md"
        let expected = Data("原题".utf8)
        let changed = Data("# 课文 Quiz 更新".utf8)
        XCTAssertThrowsError(try workspace.stageRevision(data: changed, path: path, expected: Data(), base: base))
        try workspace.stageRevision(data: changed, path: path, expected: expected, base: base)
        let staged = try XCTUnwrap(workspace.files().first)
        XCTAssertEqual(staged.replaces, expected)
        XCTAssertEqual(try Data(contentsOf: base.course.root.appendingPathComponent(path)), expected)
        let view = try workspace.snapshot(base: base, configuration: .standard)
        XCTAssertEqual(try Data(contentsOf: view.course.root.appendingPathComponent(path)), changed)
        try workspace.markSubmitted(id: staged.id, path: path, data: changed)
        let next = Data("# 下一次修订".utf8)
        try workspace.stageRevision(data: next, path: path, expected: changed, base: base)
        XCTAssertEqual(try workspace.files().first?.replaces, changed)
    }
    func testLocalCreateMoveDeleteAndReopenWithoutChangingBase()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let base=try fixture(root.appendingPathComponent("base"),text:"原始课程")
        let workspace=CourseWorkspace(directory:root.appendingPathComponent("workspace"))
        let path="练习/一致连续.md",body=Data("# 新题\n\n解答".utf8)
        XCTAssertFalse(try workspace.create(data:body,path:path,base:base))
        XCTAssertTrue(try workspace.create(data:body,path:path,base:base))
        XCTAssertThrowsError(try workspace.create(data:Data("覆盖".utf8),path:path,base:base))
        let merged=try workspace.snapshot(base:base,configuration:.standard)
        XCTAssertEqual(merged.revision,base.revision)
        XCTAssertTrue(merged.course.documents.contains{$0.path==path})
        XCTAssertEqual(try Data(contentsOf:merged.course.root.appendingPathComponent(path)),body)
        XCTAssertFalse(FileManager.default.fileExists(atPath:base.course.root.appendingPathComponent(path).path))
        let file=try XCTUnwrap(workspace.files().first)
        let moved="练习/子目录/重命名.md"
        try workspace.move(id:file.id,to:moved,base:base)
        let reopened=CourseWorkspace(directory:root.appendingPathComponent("workspace"))
        XCTAssertEqual(try reopened.files().first?.path,moved)
        let next=try fixture(root.appendingPathComponent("next"),text:"课程更新")
        let refreshed=try reopened.snapshot(base:next,configuration:.standard)
        XCTAssertEqual(try String(contentsOf:refreshed.course.root.appendingPathComponent("README.md"),encoding:.utf8),"课程更新")
        XCTAssertEqual(try Data(contentsOf:refreshed.course.root.appendingPathComponent(moved)),body)
        XCTAssertFalse(refreshed.course.documents.contains{$0.path==path})
        try reopened.delete(id:file.id)
        XCTAssertTrue(try reopened.files().isEmpty)
        XCTAssertFalse(try reopened.snapshot(base:next,configuration:.standard).course.documents.contains{$0.path==moved})
    }
    func testConflictsAndUnsafePathsDoNotLoseLocalContent()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let base=try fixture(root.appendingPathComponent("base"),text:"原始")
        let workspace=CourseWorkspace(directory:root.appendingPathComponent("workspace"))
        XCTAssertThrowsError(try workspace.create(data:Data("新题".utf8),path:"练习/原题.md",base:base))
        _=try workspace.create(data:Data("新题".utf8),path:"练习/新题.md",base:base)
        let file=try XCTUnwrap(workspace.files().first)
        XCTAssertThrowsError(try workspace.create(data:Data("嵌套".utf8),path:"练习/新题.md/子.md",base:base))
        XCTAssertThrowsError(try workspace.create(data:Data("嵌套".utf8),path:"练习/原题.md/子.md",base:base))
        for path in ["../外部.md","练习/原题.md"] {XCTAssertThrowsError(try workspace.move(id:file.id,to:path,base:base))}
        XCTAssertEqual(try workspace.files().first?.path,"练习/新题.md")
        try workspace.markSubmitted(id:file.id,path:file.path,data:file.data)
        XCTAssertTrue(try XCTUnwrap(workspace.files().first).submitted)
        try workspace.move(id:file.id,to:"练习/移动.md",base:base)
        XCTAssertFalse(try XCTUnwrap(workspace.files().first).submitted)
        XCTAssertThrowsError(try workspace.markSubmitted(id:file.id,path:file.path,data:file.data))
    }
    private func fixture(_ root:URL,text:String)throws->CourseSnapshot {
        try FileManager.default.createDirectory(at:root.appendingPathComponent("练习"),withIntermediateDirectories:true)
        try Data(text.utf8).write(to:root.appendingPathComponent("README.md"))
        try Data("原题".utf8).write(to:root.appendingPathComponent("练习/原题.md"))
        let manifest=CourseManifest(schemaVersion:1,title:"数学",entry:"README.md",sections:[.init(kind:.exercise,path:"练习",title:"习题")],assets:[])
        try JSONEncoder().encode(manifest).write(to:root.appendingPathComponent("course.json"))
        return try SnapshotStore(directory:root.appendingPathComponent("derived")).openLocal(root:root,configuration:.standard)
    }
}
