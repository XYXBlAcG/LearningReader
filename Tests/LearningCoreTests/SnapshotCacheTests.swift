import XCTest
import ZIPFoundation
@testable import LearningCore

final class SnapshotCacheTests: XCTestCase {
    func testCachedSnapshotLoadsWithoutRepositoryContent() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let zip = root.appendingPathComponent("course.zip")
        try FileManager.default.zipItem(at: root.appendingPathComponent("lessons"), to: zip)
        let store = SnapshotStore(directory: root.appendingPathComponent("store"))
        let revision = String(repeating: "a", count: 40)
        let installed = try store.install(archive: zip, revision: revision, configuration: .markdown(root: "", excluding: []))
        XCTAssertEqual(installed.course.documents.map(\.path), ["one.md"])
        let version = root.appendingPathComponent("store/versions/" + revision)
        XCTAssertTrue(FileManager.default.fileExists(atPath: version.appendingPathComponent("IndexCache.plist").path))
        try FileManager.default.removeItem(at: version.appendingPathComponent("Repository"))
        let cached = try XCTUnwrap(try store.current())
        XCTAssertEqual(cached.revision, revision)
        XCTAssertEqual(cached.course.documents.map(\.path), ["one.md"])
        XCTAssertNotNil(cached.course.indices["search-index.json"])
        XCTAssertEqual(cached.course.root.lastPathComponent, "Repository")
    }

    func testDocumentURLResolvesRepositoryRelativeDocumentPaths() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let zip = root.appendingPathComponent("course.zip")
        try FileManager.default.zipItem(at: root.appendingPathComponent("lessons"), to: zip)
        let store = SnapshotStore(directory: root.appendingPathComponent("store"))
        let revision = String(repeating: "a", count: 40)
        let snapshot = try store.install(archive: zip, revision: revision, configuration: .markdown(root: "", excluding: []))
        let path = try XCTUnwrap(snapshot.course.documents.first?.path)
        let url = try snapshot.documentURL(path: path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNotNil(try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        XCTAssertThrowsError(try snapshot.documentURL(path: "missing.md"))
    }

    func testLocalCacheInvalidatesWhenSourceChanges() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SnapshotStore(directory: root.appendingPathComponent("store"))
        let lesson = root.appendingPathComponent("lessons/one.md")
        let first = try store.openLocal(root: root, configuration: .markdown(root: "", excluding: []))
        XCTAssertTrue(try XCTUnwrap(first.course.documents.first?.source).contains("基础内容"))
        try Data("# 更新\n\n修改后的内容".utf8).write(to: lesson)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(30)], ofItemAtPath: lesson.path)
        let offline = try XCTUnwrap(store.cachedLocal(root: root, configuration: .markdown(root: "", excluding: [])))
        XCTAssertTrue(try XCTUnwrap(offline.course.documents.first?.source).contains("基础内容"))
        XCTAssertNil(store.cachedLocal(root: root, configuration: .standard))
        let second = try store.openLocal(root: root, configuration: .markdown(root: "", excluding: []))
        let source = try XCTUnwrap(second.course.documents.first?.source)
        XCTAssertTrue(source.contains("修改后的内容"))
    }

    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("lessons"), withIntermediateDirectories: true)
        try Data("# 入口\n\n基础内容".utf8).write(to: root.appendingPathComponent("lessons/one.md"))
        return root
    }
}
