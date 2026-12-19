import XCTest
@testable import LearningCore

final class VocabularyTests: XCTestCase {
    private func temporaryCourse() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("# Lesson\n\nTake on the challenge and run out of time.".utf8)
            .write(to: root.appendingPathComponent("lesson.md"))
        return root
    }

    private func configuration() -> ImportConfiguration {
        .markdown(root: "", excluding: [])
    }

    func testMissingVocabularyProducesEmptySnapshotResource() throws {
        let root = try temporaryCourse()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SnapshotStore(directory: root.appendingPathComponent(".tmp/store"))
        let snapshot = try store.openLocal(root: root, configuration: configuration())
        XCTAssertNotNil(snapshot.course.indices["vocabulary.json"])
        let data = try Data(contentsOf: snapshot.resource(path: "/content/vocabulary.json"))
        let catalog = try JSONDecoder().decode(CourseVocabularyCatalog.self, from: data)
        XCTAssertEqual(catalog.schemaVersion, 1)
        XCTAssertTrue(catalog.entries.isEmpty)
    }

    func testValidVocabularyIsNormalizedAndAvailableToSnapshot() throws {
        let root = try temporaryCourse()
        defer { try? FileManager.default.removeItem(at: root) }
        let input = """
        {
          "schemaVersion": 1,
          "entries": [
            {
              "id": "take-on",
              "term": "  take on  ",
              "variants": ["take on", " takes on ", "took on"],
              "meaning": "1. 承担；2. 呈现。",
              "usage": "take on + 名词。"
            },
            {
              "id": "run-out-of",
              "term": "run out of",
              "meaning": "用完，耗尽。"
            }
          ]
        }
        """
        try Data(input.utf8).write(to: root.appendingPathComponent("vocabulary.json"))
        let store = SnapshotStore(directory: root.appendingPathComponent(".tmp/store"))
        let snapshot = try store.openLocal(root: root, configuration: configuration())
        let data = try Data(contentsOf: snapshot.resource(path: "/content/vocabulary.json"))
        let catalog = try JSONDecoder().decode(CourseVocabularyCatalog.self, from: data)
        XCTAssertEqual(catalog.schemaVersion, 1)
        XCTAssertEqual(catalog.entries.count, 2)
        let first = try XCTUnwrap(catalog.entries.first(where: { $0.id == "take-on" }))
        XCTAssertEqual(first.term, "take on")
        XCTAssertEqual(first.variants, ["take on", "takes on", "took on"])
        XCTAssertEqual(first.meaning, "1. 承担；2. 呈现。")
        XCTAssertEqual(first.usage, "take on + 名词。")
        let second = try XCTUnwrap(catalog.entries.first(where: { $0.id == "run-out-of" }))
        XCTAssertEqual(second.variants, ["run out of"])
        XCTAssertEqual(second.usage, "")
    }

    func testEmptyVariantsFallBackToTerm() throws {
        let input = #"{"schemaVersion":1,"entries":[{"id":"take-on","term":"take on","variants":[],"meaning":"承担。"}]}"#
        let catalog = try CourseVocabulary.decode(Data(input.utf8))
        XCTAssertEqual(catalog.entries.first?.variants, ["take on"])
        XCTAssertEqual(catalog.entries.first?.usage, "")
    }

    func testInvalidVocabularyRejectsBadStructuresAndBounds() {
        let cases: [(String, String)] = [
            ("{", "JSON 无法解析"),
            (#"{"schemaVersion":2,"entries":[]}"#, "schemaVersion"),
            (#"{"schemaVersion":true,"entries":[]}"#, "schemaVersion"),
            (#"{"schemaVersion":1,"entries":[],"extra":1}"#, "不支持的字段"),
            (#"{"schemaVersion":1,"entries":{}}"#, "entries 必须是数组"),
            (#"{"schemaVersion":1,"entries":[{"id":"a","term":"aa","meaning":"x","extra":1}]}"#, "不支持的字段"),
            (#"{"schemaVersion":1,"entries":[{"id":"a","term":"a","meaning":"x"}]}"#, "term 至少需要 2 个字符"),
            (#"{"schemaVersion":1,"entries":[{"id":"Bad","term":"aa","meaning":"x"}]}"#, "id 格式无效"),
            (#"{"schemaVersion":1,"entries":[{"id":"a","term":"aa","meaning":"x"},{"id":"a","term":"bb","meaning":"y"}]}"#, "id 与前面的条目重复"),
            (#"{"schemaVersion":1,"entries":[{"id":"a","term":"Take on","meaning":"x"},{"id":"b","term":"other","variants":["take on"],"meaning":"y"}]}"#, "重复"),
            (#"{"schemaVersion":1,"entries":[{"id":"a","term":"aa","meaning":"   "}]}"#, "meaning 不能为空"),
            (#"{"schemaVersion":1,"entries":[{"id":"a","term":"aa","variants":["x"],"meaning":"y"}]}"#, "至少需要 2 个字符"),
            (#"{"schemaVersion":1,"entries":[{"id":"a","term":"aa","variants":["ok","ok2","ok3","ok4","ok5","ok6","ok7","ok8","ok9","ok10","ok11","ok12","ok13"],"meaning":"y"}]}"#, "variants 不能超过 12"),
            (#"{"schemaVersion":1,"entries":[{"id":"a","term":"\#(String(repeating: "a", count: 121))","meaning":"y"}]}"#, "term 不能超过 120"),
            (#"{"schemaVersion":1,"entries":[{"id":"a","term":"\#(String(repeating: "a", count: 81))","meaning":"y"}]}"#, "不能超过 80"),
            (#"{"schemaVersion":1,"entries":[{"id":"a","term":"aa","meaning":"\#(String(repeating: "x", count: 2001))"}]}"#, "meaning 不能超过 2000"),
            (#"{"schemaVersion":1,"entries":[{"id":"a","term":"aa","meaning":"x","usage":"y"}]}"#, "usage 不能超过"),
        ]
        for (index, item) in cases.enumerated() {
            if index == cases.count - 1 {
                let usage = String(repeating: "x", count: 4001)
                let payload = #"{"schemaVersion":1,"entries":[{"id":"a","term":"aa","meaning":"x","usage":"\#(usage)"}]}"#
                XCTAssertThrowsError(try CourseVocabulary.normalize(Data(payload.utf8))) { error in
                    XCTAssertTrue(error.localizedDescription.contains(item.1), "expected \(item.1) in \(error.localizedDescription)")
                }
                continue
            }
            XCTAssertThrowsError(try CourseVocabulary.normalize(Data(item.0.utf8))) { error in
                XCTAssertTrue(error.localizedDescription.hasPrefix("vocabulary.json："), "unexpected error: \(error.localizedDescription)")
                XCTAssertTrue(error.localizedDescription.contains(item.1), "expected \(item.1) in \(error.localizedDescription) for case \(index)")
            }
        }
    }

    func testOversizedAndOverEntryLimitedVocabularyIsRejected() {
        let huge = Data(repeating: 0x20, count: 2 * 1024 * 1024 + 1)
        XCTAssertThrowsError(try CourseVocabulary.normalize(huge)) { error in
            XCTAssertTrue(error.localizedDescription.contains("2 MB"))
        }
        var entries = "[" + (0..<3001).map { #"{"id":"t\#($0)","term":"term\#($0)","meaning":"x"}"# }.joined(separator: ",") + "]"
        let payload = Data(#"{"schemaVersion":1,"entries":\#(entries)}"#.utf8)
        XCTAssertThrowsError(try CourseVocabulary.normalize(payload)) { error in
            XCTAssertTrue(error.localizedDescription.contains("不能超过 3000"))
        }
        entries = ""
    }

    func testLegacyCacheWithoutVocabularyRebuildsAndCachedLocalStaysReadable() throws {
        let root = try temporaryCourse()
        defer { try? FileManager.default.removeItem(at: root) }
        let input = #"{"schemaVersion":1,"entries":[{"id":"take-on","term":"take on","meaning":"承担。"}]}"#
        try Data(input.utf8).write(to: root.appendingPathComponent("vocabulary.json"))
        let storeDirectory = root.appendingPathComponent(".tmp/store")
        let store = SnapshotStore(directory: storeDirectory)
        let first = try store.openLocal(root: root, configuration: configuration())
        let expected = try JSONDecoder().decode(CourseVocabularyCatalog.self, from: Data(contentsOf: first.resource(path: "/content/vocabulary.json")))
        XCTAssertEqual(expected.entries.count, 1)

        let cacheURL = storeDirectory.appendingPathComponent("IndexCache-local.plist")
        var plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: try Data(contentsOf: cacheURL), options: [], format: nil) as? [String: Any])
        var course = try XCTUnwrap(plist["course"] as? [String: Any])
        var indices = try XCTUnwrap(course["indices"] as? [String: Data])
        indices.removeValue(forKey: "vocabulary.json")
        course["indices"] = indices
        plist["course"] = course
        try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0).write(to: cacheURL)
        try FileManager.default.removeItem(at: storeDirectory.appendingPathComponent("local-derived/vocabulary.json"))

        let cached = try XCTUnwrap(store.cachedLocal(root: root, configuration: configuration()))
        let cachedCatalog = try JSONDecoder().decode(CourseVocabularyCatalog.self, from: Data(contentsOf: cached.resource(path: "/content/vocabulary.json")))
        XCTAssertTrue(cachedCatalog.entries.isEmpty)

        let rebuilt = try store.openLocal(root: root, configuration: configuration())
        let rebuiltCatalog = try JSONDecoder().decode(CourseVocabularyCatalog.self, from: Data(contentsOf: rebuilt.resource(path: "/content/vocabulary.json")))
        XCTAssertEqual(rebuiltCatalog.entries.count, 1)
        XCTAssertNotEqual(cached.revision, rebuilt.revision)
        XCTAssertNotEqual(cached.id, rebuilt.id)
    }
}
