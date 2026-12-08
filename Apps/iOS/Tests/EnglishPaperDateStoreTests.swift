import XCTest
@testable import LearningReader

final class EnglishPaperDateStoreTests: XCTestCase {
    func testResolvedKeepsFirstSeenDateAndSurvivesReload() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("dates.json")
        let store = EnglishPaperDateStore(url: url)
        let first = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(store.resolved("paper-a", fallback: first), first)
        XCTAssertNil(store.resolved("paper-b", fallback: nil))
        let later = Date(timeIntervalSince1970: 9_000)
        XCTAssertEqual(store.resolved("paper-a", fallback: later), first)
        let reloaded = EnglishPaperDateStore(url: url)
        XCTAssertEqual(reloaded.date(for: "paper-a"), first)
    }

    func testRecordKeepsEarliestDate() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("dates.json")
        let store = EnglishPaperDateStore(url: url)
        store.record("paper", date: Date(timeIntervalSince1970: 500))
        store.record("paper", date: Date(timeIntervalSince1970: 800))
        XCTAssertEqual(store.date(for: "paper"), Date(timeIntervalSince1970: 500))
    }
}
