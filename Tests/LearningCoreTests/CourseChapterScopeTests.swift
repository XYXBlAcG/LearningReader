import XCTest
@testable import LearningCore

final class CourseChapterScopeTests: XCTestCase {
    private let manifest = CourseManifest(
        schemaVersion: 1, title: "课程", entry: "notes/index.md",
        sections: [
            .init(kind: .note, path: "notes", title: "讲义"),
            .init(kind: .exercise, path: "exercises", title: "练习")
        ], assets: ["."])
    private let items = [
        CourseNavigationItem(target: .init(kind: .note, path: "notes/ch1/01-基础.md"), label: "基础"),
        CourseNavigationItem(target: .init(kind: .note, path: "notes/ch1/02-进阶.md"), label: "进阶"),
        CourseNavigationItem(target: .init(kind: .note, path: "notes/ch1/deep/03-补充.md"), label: "补充"),
        CourseNavigationItem(target: .init(kind: .note, path: "notes/ch1-extra/04.md"), label: "相似前缀"),
        CourseNavigationItem(target: .init(kind: .exercise, path: "exercises/ch1/01-基础.md"), label: "基础练习"),
        CourseNavigationItem(target: .init(kind: .exercise, path: "exercises/ch1/02-进阶.exercise.md"), label: "进阶练习"),
        CourseNavigationItem(target: .init(kind: .exercise, path: "exercises/ch2/01-基础.md"), label: "第二章")
    ]

    func testDocumentScopeCrossesNoteAndExerciseSectionsAndMatchesCounterpart() throws {
        let target = ReaderDocumentTarget(kind: .note, path: "notes/ch1/01-基础.md")
        let scope = try XCTUnwrap(CourseChapterScope(manifest: manifest, items: items, target: target))
        XCTAssertEqual(scope.relativeFolder, "ch1")
        XCTAssertTrue(scope.contains(kind: .note, path: "notes/ch1/02-进阶.md"))
        XCTAssertTrue(scope.contains(kind: .exercise, path: "exercises/ch1/01-基础.md"))
        XCTAssertTrue(scope.contains(kind: .exercise, path: "exercises/ch1/02-进阶.exercise.md"))
        XCTAssertFalse(scope.contains(kind: .note, path: "notes/ch1-extra/04.md"))
        XCTAssertFalse(scope.contains(kind: .exercise, path: "exercises/ch2/01-基础.md"))
        XCTAssertEqual(scope.counterpart(of: target)?.path, "exercises/ch1/01-基础.md")
        XCTAssertEqual(scope.title, "基础")
        XCTAssertEqual(scope.label(for: "exercises/ch1/01-基础.md", kind: .exercise), "基础练习")
    }

    func testFolderScopeIncludesNestedSubfolderButRespectsPathBoundary() throws {
        let scope = try XCTUnwrap(CourseChapterScope(manifest: manifest, items: items,
                                                     folder: "exercises/ch1", kind: .exercise, title: "第一章"))
        XCTAssertEqual(scope.title, "第一章")
        XCTAssertTrue(scope.contains(kind: .note, path: "notes/ch1/deep/03-补充.md"))
        XCTAssertTrue(scope.contains(kind: .exercise, path: "exercises/ch1/01-基础.md"))
        XCTAssertFalse(scope.contains(kind: .note, path: "notes/ch1-extra/04.md"))
        XCTAssertFalse(scope.contains(kind: .exercise, path: "exercises/ch2/01-基础.md"))
    }

    func testUnknownSectionReturnsNil() {
        XCTAssertNil(CourseChapterScope(manifest: manifest, items: items,
                                        target: .init(kind: .note, path: "unknown/a.md")))
    }

    func testRootLevelDocumentOnlyIncludesPairedCounterpartAndSeparatesSiblings() throws {
        let rootManifest = CourseManifest(
            schemaVersion: 1, title: "课程", entry: "notes/00.md",
            sections: [
                .init(kind: .note, path: "notes", title: "笔记"),
                .init(kind: .exercise, path: "exercises", title: "练习")
            ], assets: ["."])
        let rootItems = [
            CourseNavigationItem(target: .init(kind: .exercise, path: "exercises/每日复盘.md"), label: "每日复盘"),
            CourseNavigationItem(target: .init(kind: .exercise, path: "exercises/收藏.md"), label: "收藏"),
            CourseNavigationItem(target: .init(kind: .exercise, path: "exercises/错题本.md"), label: "错题本"),
            CourseNavigationItem(target: .init(kind: .exercise, path: "exercises/01-基础.exercise.md"), label: "基础练习"),
            CourseNavigationItem(target: .init(kind: .note, path: "notes/01-基础.md"), label: "基础讲义"),
            CourseNavigationItem(target: .init(kind: .exercise, path: "exercises/其他/02-补充.md"), label: "补充")
        ]
        let target = ReaderDocumentTarget(kind: .exercise, path: "exercises/每日复盘.md")
        let scope = try XCTUnwrap(CourseChapterScope(manifest: rootManifest, items: rootItems, target: target))
        XCTAssertTrue(scope.isRootLevel)
        XCTAssertEqual(scope.relativeFolder, "")
        XCTAssertEqual(scope.documents.map(\.path), ["exercises/每日复盘.md"])
        XCTAssertEqual(scope.siblingDocuments.map(\.path), ["exercises/01-基础.exercise.md", "exercises/错题本.md", "exercises/收藏.md"])
        XCTAssertFalse(scope.contains(kind: .exercise, path: "exercises/收藏.md"))
        XCTAssertNil(scope.counterpart(of: target))

        let paired = try XCTUnwrap(CourseChapterScope(manifest: rootManifest, items: rootItems,
            target: .init(kind: .note, path: "notes/01-基础.md")))
        XCTAssertTrue(paired.isRootLevel)
        XCTAssertEqual(paired.documents.map(\.path), ["exercises/01-基础.exercise.md", "notes/01-基础.md"])
        XCTAssertEqual(paired.counterpart(of: .init(kind: .note, path: "notes/01-基础.md"))?.path, "exercises/01-基础.exercise.md")
        XCTAssertFalse(paired.contains(kind: .exercise, path: "exercises/其他/02-补充.md"))
    }
}
