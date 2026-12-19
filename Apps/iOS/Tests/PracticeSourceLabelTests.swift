import XCTest
import LearningCore
import AICore
@testable import LearningReader
final class PracticeSourceLabelTests:XCTestCase {
    func testFileTitleComesFromIndexAndFallbackDoesNotExposeSandboxPath()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        try FileManager.default.createDirectory(at:root.appendingPathComponent("exercises"),withIntermediateDirectories:true)
        try Data("# 课程".utf8).write(to:root.appendingPathComponent("README.md"))
        try Data("# 一致连续综合练习\n\n## 题目\n\n### 1.\n\n证明题".utf8).write(to:root.appendingPathComponent("exercises/01.md"))
        let manifest=CourseManifest(schemaVersion:1,title:"课程",entry:"README.md",sections:[.init(kind:.exercise,path:"exercises",title:"练习")],assets:[])
        try JSONEncoder().encode(manifest).write(to:root.appendingPathComponent("course.json"))
        let snapshot=try SnapshotStore(directory:root.appendingPathComponent("derived")).openLocal(root:root,configuration:.standard)
        let source=StudySource(courseID:"A",kind:"exercise",path:"exercises/01.md",anchor:"1")
        let labels=try PracticeSourceLabels.labels(snapshot:snapshot,courseID:"A")
        XCTAssertTrue(labels[PracticeSourceLabels.key(source)]?.contains("一致连续综合练习")==true)
        XCTAssertTrue(labels[PracticeSourceLabels.key(source)]?.contains("exercises/01.md")==true)
        XCTAssertEqual(PracticeSourceLabels.fallback(.init(path:"C-LIM-01")),"C-LIM-01")
        XCTAssertEqual(PracticeSourceLabels.fallback(source),"01（exercises）")
        XCTAssertNil(labels[PracticeSourceLabels.key(.init(courseID:"B",kind:"exercise",path:"exercises/01.md"))])
        let names=try PracticeSourceLabels.displayNames(snapshot:snapshot,courseID:"A")
        XCTAssertEqual(names[PracticeSourceLabels.key(source)],"一致连续综合练习")
        XCTAssertEqual(PracticeSourceLabels.displayNameFallback(source),"01")
    }
}
