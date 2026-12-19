import XCTest
import AICore
import PracticeCore
@testable import PracticeCore

final class PersonalDataSyncTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("zhixu-personal-sync-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func annotation(_ quote: String, updated: TimeInterval, id: UUID = UUID()) -> CourseAnnotation {
        var item = CourseAnnotation(source: StudySource(courseID: "course", kind: "note", path: "a.md", anchor: "x"), quote: quote)
        item.id = id
        item.updatedAt = Date(timeIntervalSince1970: updated)
        return item
    }

    private func study(_ title: String, updated: TimeInterval, answer: String = "回答") -> StudyRecord {
        var record = StudyRecord(material: .init(title: title, text: title, question: "问题"), initial: .init(role: .user, text: "上下文"),
                                 system: "教学", action: .explain)
        var version = StudyVersion(input: [], model: "model", service: "service")
        version.answer = answer
        version.status = .complete
        version.date = Date(timeIntervalSince1970: updated)
        record.versions = [version]
        record.updatedAt = Date(timeIntervalSince1970: updated)
        return record
    }

    func testEncodedPayloadKeepsIOSCompatibleKeys() throws {
        var payload = PortableSyncPayload()
        payload.annotations = [annotation("笔记", updated: 10)]
        payload.studies = [study("讲解", updated: 10)]
        let data = try PersonalDataSyncEncoding.data(payload)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(object["lessons"] as? [Any])
        let journal = try XCTUnwrap(object["journal"] as? [String: Any])
        XCTAssertEqual(journal["version"] as? Int, 1)
        XCTAssertNotNil(journal["deviceID"] as? String)
        XCTAssertNotNil(journal["events"] as? [Any])
        XCTAssertNotNil(journal["chapters"] as? [Any])

        let decoded = try JSONDecoder().decode(PortableSyncPayload.self, from: data)
        XCTAssertEqual(decoded.annotations.first?.quote, "笔记")
        XCTAssertEqual(decoded.studies.first?.title, "讲解")
    }

    func testDecodesIOSPayloadIgnoringClassroomAndJournalContent() throws {
        let json = """
        {"schema":1,"updatedAt":0,"courseKey":"","lessons":[{"id":"\(UUID().uuidString)","title":"课堂","drafts":[]}],
         "journal":{"version":1,"deviceID":"\(UUID().uuidString)","events":[],"chapters":[]},"annotations":[],"studies":[]}
        """
        let payload = try PortableSyncDecoding.payload(Data(json.utf8))
        XCTAssertTrue(payload.annotations.isEmpty)
        XCTAssertTrue(payload.studies.isEmpty)
    }

    func testTombsoneWinsOverOlderItemAndFirstSyncCreatesNoTombstones() throws {
        let item = annotation("旧笔记", updated: 10)
        var local = PortableSyncPayload()
        local.annotations = [item]
        XCTAssertTrue((local.recordingDeletions(since: nil).deletedKeys ?? [:]).isEmpty)

        var baseline = PortableSyncPayload()
        baseline.annotations = [item]
        var localAfterDelete = PortableSyncPayload()
        let localWithTombstone = localAfterDelete.recordingDeletions(since: baseline)
        let key = "annotation:" + item.id.uuidString
        XCTAssertNotNil(localWithTombstone.deletedKeys?[key])
        localAfterDelete = localWithTombstone
        localAfterDelete.updatedAt = Date()

        var remote = PortableSyncPayload()
        remote.annotations = [annotation("远程旧版", updated: 10, id: item.id)]
        remote.deletedKeys = localAfterDelete.deletedKeys
        XCTAssertTrue(localAfterDelete.merged(with: remote).annotations.isEmpty)
    }

    func testTombstoneSurvivesNextSyncWithoutBeingRegeneratedFromBaseline() throws {
        let item = annotation("旧笔记", updated: 10)
        var baseline = PortableSyncPayload()
        baseline.annotations = [item]
        let deleted = PortableSyncPayload().recordingDeletions(since: baseline)
        let key = "annotation:" + item.id.uuidString
        XCTAssertNotNil(deleted.deletedKeys?[key])
        try PortableICloudSyncStore.write(deleted, deviceID: "mac", in: root)

        var stale = PortableSyncPayload()
        stale.annotations = [annotation("旧笔记", updated: 10, id: item.id)]
        try PortableICloudSyncStore.write(stale, deviceID: "iphone", in: root)

        var remote = PortableSyncPayload()
        for payload in try PortableICloudSyncStore.readPayloads(in: root) { remote = remote.merged(with: payload) }
        let nextBaseline = deleted.merged(with: stale)
        let nextLocal = PortableSyncPayload().recordingDeletions(since: nextBaseline)
        let merged = nextLocal.merged(with: remote)
        XCTAssertTrue(merged.annotations.isEmpty)
        XCTAssertNotNil(merged.deletedKeys?[key])
    }

    func testStoresDevicesAndMergesAnnotationsAndStudies() throws {
        var a = PortableSyncPayload()
        let sharedAnnotation = annotation("共享", updated: 10)
        let localStudy = study("Mac 讲解", updated: 20)
        a.annotations = [sharedAnnotation]
        a.studies = [localStudy]
        try PortableICloudSyncStore.write(a, deviceID: "mac", in: root)

        var b = PortableSyncPayload()
        b.annotations = [annotation("iPhone 笔记", updated: 15)]
        var edited = sharedAnnotation
        edited.note = "iPhone 修改"
        edited.updatedAt = Date(timeIntervalSince1970: 30)
        b.annotations.append(edited)
        try PortableICloudSyncStore.write(b, deviceID: "iphone", in: root)

        let directory = PortableICloudSyncStore.deviceDirectory(in: root)
        try Data("ignored".utf8).write(to: directory.appendingPathComponent("notes.txt"))
        let payloads = try PortableICloudSyncStore.readPayloads(in: root)
        XCTAssertEqual(payloads.count, 2)
        var merged = PortableSyncPayload()
        for payload in payloads { merged = merged.merged(with: payload) }
        XCTAssertEqual(Set(merged.annotations.map(\.quote)), ["共享", "iPhone 笔记"])
        XCTAssertEqual(merged.annotations.first(where: { $0.id == sharedAnnotation.id })?.note, "iPhone 修改")
        XCTAssertEqual(merged.studies.map(\.title), ["Mac 讲解"])
    }
}
