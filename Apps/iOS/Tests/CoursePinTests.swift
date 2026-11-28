import XCTest
@testable import LearningReader

@MainActor
final class CoursePinTests: XCTestCase {
    func testSeveralPinsSurviveReopenAndAreScopedToCourse() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("pins.json")
        let store = CoursePinnedStore(url: file)
        try store.toggle("note:A.md", courseID: "math")
        try store.toggle("note:B.md", courseID: "math")
        try store.toggle("note:A.md", courseID: "other")
        XCTAssertEqual(CoursePinnedStore(url: file).keys(for: "math"), ["note:B.md", "note:A.md"])
        try store.toggle("note:A.md", courseID: "math")
        XCTAssertEqual(store.keys(for: "math"), ["note:B.md"])
        XCTAssertEqual(store.keys(for: "other"), ["note:A.md"])
    }

    func testLegacyImportDoesNotRestoreAnExplicitRemovalAndResolvesMoves() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = CoursePinnedStore(url: directory.appendingPathComponent("pins.json"))
        try store.toggle("note:A.md", courseID: "math")
        try store.toggle("note:A.md", courseID: "math")
        try store.toggle("note:C.md", courseID: "math")
        try store.importLegacy(["note:A.md", "note:B.md"], courseID: "math")
        try store.importLegacy(["note:D.md"], courseID: "math")
        try store.applyAliases(["note": ["B.md": "B-new.md"]], courseID: "math")
        XCTAssertEqual(store.keys(for: "math"), ["note:C.md", "note:B-new.md"])
    }
}
