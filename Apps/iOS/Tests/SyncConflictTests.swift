import XCTest
import AICore
import LearningCore
import PracticeCore
@testable import LearningReader

final class SyncConflictTests: XCTestCase {
    private func annotation(note: String, updated: TimeInterval) -> CourseAnnotation {
        var item = CourseAnnotation(source: StudySource(courseID: "course", kind: "note", path: "a.md"), quote: "quote")
        item.note = note
        item.updatedAt = Date(timeIntervalSince1970: updated)
        return item
    }

    func testBothSidesEditedDifferentlyIsOneConflict() {
        let base = annotation(note: "base", updated: 10)
        var baseline = SyncPayload(); baseline.annotations = [base]
        var local = SyncPayload(); local.annotations = [annotation(note: "local", updated: 20)]
        var remote = SyncPayload(); remote.annotations = [annotation(note: "remote", updated: 30)]
        local.annotations[0].id = base.id
        remote.annotations[0].id = base.id
        baseline.annotations[0].id = base.id
        let merged = local.merged(with: remote)
        let conflicts = local.conflicts(against: remote, baseline: baseline, merged: merged)
        XCTAssertEqual(conflicts.count, 1)
        XCTAssertEqual(conflicts[0].winner, .remote)
        XCTAssertNotNil(conflicts[0].localJSON)
        XCTAssertNotNil(conflicts[0].remoteJSON)
    }

    func testOnlyOneSideEditedIsNotAConflict() {
        let base = annotation(note: "base", updated: 10)
        var baseline = SyncPayload(); baseline.annotations = [base]
        var local = SyncPayload(); local.annotations = [annotation(note: "local", updated: 20)]
        var remote = SyncPayload(); remote.annotations = [base]
        local.annotations[0].id = base.id
        remote.annotations[0].id = base.id
        baseline.annotations[0].id = base.id
        let merged = local.merged(with: remote)
        XCTAssertTrue(local.conflicts(against: remote, baseline: baseline, merged: merged).isEmpty)
    }

    func testSameEditOnBothSidesIsNotAConflict() {
        let base = annotation(note: "base", updated: 10)
        var baseline = SyncPayload(); baseline.annotations = [base]
        var local = SyncPayload(); local.annotations = [annotation(note: "same", updated: 20)]
        var remote = SyncPayload(); remote.annotations = [annotation(note: "same", updated: 20)]
        local.annotations[0].id = base.id
        remote.annotations[0].id = base.id
        baseline.annotations[0].id = base.id
        let merged = local.merged(with: remote)
        XCTAssertTrue(local.conflicts(against: remote, baseline: baseline, merged: merged).isEmpty)
    }

    func testNoBaselineSkipsConflictDetection() {
        var local = SyncPayload(); local.annotations = [annotation(note: "local", updated: 20)]
        var remote = SyncPayload(); remote.annotations = [annotation(note: "remote", updated: 30)]
        remote.annotations[0].id = local.annotations[0].id
        let merged = local.merged(with: remote)
        XCTAssertTrue(local.conflicts(against: remote, baseline: nil, merged: merged).isEmpty)
    }

    func testLocalDeletionAgainstRemoteEditKeepsDeletionAndArchivesRemote() {
        let base = annotation(note: "base", updated: 10)
        let key = "annotation:" + base.id.uuidString
        var baseline = SyncPayload(); baseline.annotations = [base]
        var local = SyncPayload()
        local.deletedKeys = [key: Date(timeIntervalSince1970: 40)]
        var remote = SyncPayload(); remote.annotations = [annotation(note: "remote", updated: 20)]
        remote.annotations[0].id = base.id
        let merged = local.merged(with: remote)
        let conflicts = local.conflicts(against: remote, baseline: baseline, merged: merged)
        XCTAssertEqual(conflicts.count, 1)
        XCTAssertEqual(conflicts[0].winner, .local)
        XCTAssertNil(conflicts[0].localJSON)
        XCTAssertNotNil(conflicts[0].remoteJSON)
        XCTAssertNil(merged.annotations.first)
    }

    func testLessonCanonicalComparisonIgnoresNoteOrder() {
        let noteA = ClassroomNote(id: UUID(), date: Date(timeIntervalSince1970: 1), text: "A")
        let noteB = ClassroomNote(id: UUID(), date: Date(timeIntervalSince1970: 2), text: "B")
        var baseLesson = ClassroomLesson(title: "base")
        baseLesson.notes = [noteA, noteB]
        var baseline = SyncPayload(); baseline.lessons = [baseLesson]
        var localLesson = baseLesson
        localLesson.title = "same"
        localLesson.notes = [noteB, noteA]
        localLesson.updatedAt = Date(timeIntervalSince1970: 20)
        var remoteLesson = baseLesson
        remoteLesson.title = "same"
        remoteLesson.notes = [noteA, noteB]
        remoteLesson.updatedAt = Date(timeIntervalSince1970: 20)
        var local = SyncPayload(); local.lessons = [localLesson]
        var remote = SyncPayload(); remote.lessons = [remoteLesson]
        let merged = local.merged(with: remote)
        XCTAssertTrue(local.conflicts(against: remote, baseline: baseline, merged: merged).isEmpty)
    }

    func testArchiveWritesReportToRequestedRoot() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SyncConflictTests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let report = SyncConflictReport(target: "github:repo:zhixu", detectedAt: Date(timeIntervalSince1970: 100),
                                        conflicts: [
                                            .init(key: "annotation:" + UUID().uuidString, kind: "annotation",
                                                  localJSON: Data("local".utf8), remoteJSON: Data("remote".utf8),
                                                  winner: .remote, updatedAt: Date(timeIntervalSince1970: 90))
                                        ], archivePath: nil)
        let url = try SyncConflictArchive.save(report, root: root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(SyncConflictReport.self, from: Data(contentsOf: url))
        XCTAssertEqual(decoded.conflicts.count, 1)
        XCTAssertEqual(decoded.target, report.target)
    }

    @MainActor
    func testSelectTransportRejectsUnconfiguredTarget() {
        let suite = "SyncConflictTests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let coordinator = PersonalSyncCoordinator(defaults: defaults)
        XCTAssertFalse(coordinator.selectTransport(.iCloud))
        XCTAssertFalse(coordinator.selectTransport(.github))
        XCTAssertEqual(coordinator.transport, .github)
    }
}
