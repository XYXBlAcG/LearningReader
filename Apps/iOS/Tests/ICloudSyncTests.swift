import XCTest
import AICore
import PracticeCore
import LearningCore
@testable import LearningReader

final class ICloudSyncTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("zhixu-icloud-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testWritesAndReadsDevicePayloads() throws {
        let payload = makePayload(quote: "设备 A 的笔记")
        try ICloudSyncStore.write(payload, deviceID: "device-a", in: root)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: root.appendingPathComponent(".zhixu/devices/device-a.json").path))
        let decoded = try ICloudSyncStore.readPayloads(in: root)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded.first?.annotations.first?.quote, "设备 A 的笔记")
    }

    func testDifferentDevicesMergeWithoutOverwritingEachOther() throws {
        try ICloudSyncStore.write(makePayload(quote: "A"), deviceID: "a", in: root)
        try ICloudSyncStore.write(makePayload(quote: "B"), deviceID: "b", in: root)
        let payloads = try ICloudSyncStore.readPayloads(in: root)
        var merged = SyncPayload()
        for payload in payloads { merged = merged.merged(with: payload) }
        XCTAssertEqual(Set(merged.annotations.map(\.quote)), ["A", "B"])
    }

    func testDeletionTombstoneWinsOverOlderAnnotation() throws {
        let annotation = CourseAnnotation(source: StudySource(courseID: "course", kind: "note", path: "a.md", anchor: "x"),
                                          quote: "旧笔记")
        var local = SyncPayload()
        local.annotations = [annotation]
        var remote = SyncPayload()
        remote.deletedKeys = ["annotation:" + annotation.id.uuidString: annotation.updatedAt.addingTimeInterval(60)]
        let merged = local.merged(with: remote)
        XCTAssertTrue(merged.annotations.isEmpty)
    }

    func testFirstSyncDoesNotCreateTombstones() {
        let captured = makePayload(quote: "第一次同步")
        let value = captured.recordingDeletions(since: nil)
        XCTAssertTrue((value.deletedKeys ?? [:]).isEmpty)
    }

    func testIgnoresUnrelatedFilesInDeviceDirectory() throws {
        let directory = ICloudSyncStore.deviceDirectory(in: root)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not a payload".utf8).write(to: directory.appendingPathComponent("notes.txt"))
        try ICloudSyncStore.write(makePayload(quote: "有效"), deviceID: "a", in: root)
        let payloads = try ICloudSyncStore.readPayloads(in: root)
        XCTAssertEqual(payloads.count, 1)
        XCTAssertEqual(payloads.first?.annotations.first?.quote, "有效")
    }

    private func makePayload(quote: String) -> SyncPayload {
        var payload = SyncPayload()
        payload.annotations = [CourseAnnotation(source: StudySource(courseID: "course", kind: "note", path: "a.md", anchor: "x"),
                                                quote: quote)]
        return payload
    }
}
