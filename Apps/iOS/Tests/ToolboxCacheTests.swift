import XCTest
import LearningCore
@testable import LearningReader
final class ToolboxCacheTests:XCTestCase {
    @MainActor func testWarmCatalogAvoidsReadingSourceAgainAndInvalidatesByRevision()async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        try FileManager.default.createDirectory(at:root.appendingPathComponent("notes"),withIntermediateDirectories:true)
        try Data("# 课程".utf8).write(to:root.appendingPathComponent("README.md"))
        try Data("# 内容".utf8).write(to:root.appendingPathComponent("notes/a.md"))
        let manifest=CourseManifest(schemaVersion:1,title:"课程",entry:"README.md",sections:[.init(kind:.note,path:"notes",title:"笔记")],assets:[])
        try JSONEncoder().encode(manifest).write(to:root.appendingPathComponent("course.json"))
        let store=SnapshotStore(directory:root.appendingPathComponent("derived"))
        let snapshot=try store.openLocal(root:root,configuration:.standard),newSnapshot=try store.openLocal(root:root,configuration:.standard)
        let cache=ToolboxCatalogCache()
        XCTAssertNil(cache.value(for:snapshot))
        _=try await cache.catalog(snapshot)
        try FileManager.default.removeItem(at:root)
        XCTAssertNotNil(cache.value(for:snapshot))
        _=try await cache.catalog(snapshot)
        XCTAssertNil(cache.value(for:newSnapshot))
        do{_=try await cache.catalog(newSnapshot);XCTFail("new revision must read its source")}catch{}
    }
}
