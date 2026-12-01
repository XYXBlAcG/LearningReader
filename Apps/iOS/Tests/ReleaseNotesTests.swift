import XCTest
@testable import LearningReader

final class ReleaseNotesTests: XCTestCase {
    func testReleasesAreOrderedAndComplete() {
        XCTAssertFalse(ReleaseNotes.all.isEmpty)
        XCTAssertEqual(Set(ReleaseNotes.all.map(\.version)).count, ReleaseNotes.all.count)
        XCTAssertTrue(ReleaseNotes.all.allSatisfy { !$0.version.isEmpty && !$0.date.isEmpty && !$0.title.isEmpty && !$0.notes.isEmpty })
        let versions = ReleaseNotes.all.map { $0.version.split(separator: ".").compactMap { Int($0) } }
        XCTAssertEqual(versions, versions.sorted { $0.lexicographicallyPrecedes($1) == false })
    }

    func testCurrentVersionHasAnEntry() {
        XCTAssertNotNil(ReleaseNotes.current)
    }
}
