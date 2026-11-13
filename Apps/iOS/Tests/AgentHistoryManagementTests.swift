import XCTest
import AICore
@testable import LearningReader

final class AgentHistoryManagementTests:XCTestCase {
    @MainActor func testArchiveRestoreAndDeleteDoNotResurrectCheckpoint()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let reports=root.appendingPathComponent("Reports"),id=UUID()
        let store=AgentReportStore(root:reports,checkpointDirectory:root)
        let report=AgentTaskReport(id:id,command:"旧对话",profileID:UUID(),model:"fixture",startedAt:Date(),endedAt:Date(),status:.failed,result:nil,issue:"失败",steps:[],diagnostics:[],sources:[],artifacts:[])
        store.save(report)
        XCTAssertTrue(store.setArchived(id,true))
        XCTAssertNotNil(AgentReportStore(root:reports,checkpointDirectory:root).reports.first?.archivedAt)
        store.save(report)
        XCTAssertNotNil(store.reports.first?.archivedAt)
        XCTAssertTrue(store.setArchived(id,false));XCTAssertNil(store.reports.first?.archivedAt)
        let data=try JSONSerialization.data(withJSONObject:["context":["id":id.uuidString]])
        try data.write(to:root.appendingPathComponent("latest.json"));try data.write(to:root.appendingPathComponent(id.uuidString+".json"))
        let artifact=root.appendingPathComponent("StagedOutputs/keep.json")
        try FileManager.default.createDirectory(at:artifact.deletingLastPathComponent(),withIntermediateDirectories:true);try Data("保留产物".utf8).write(to:artifact)
        XCTAssertTrue(store.delete(id))
        XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent("latest.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent(id.uuidString+".json").path))
        store.save(report)
        XCTAssertTrue(store.reports.isEmpty)
        XCTAssertTrue(AgentReportStore(root:reports,checkpointDirectory:root).reports.isEmpty)
        XCTAssertEqual(try Data(contentsOf:artifact),Data("保留产物".utf8))
    }
    @MainActor func testEvidenceModuleCanMoveHideAndSurviveReload()throws {
        let name="HomeLayoutTests-"+UUID().uuidString
        let defaults=try XCTUnwrap(UserDefaults(suiteName:name))
        defer{defaults.removePersistentDomain(forName:name)}
        let store=HomeLayoutStore(defaults:defaults)
        XCTAssertEqual(store.visibleModules.first,.evidence)
        store.move(from:IndexSet(integer:0),to:store.layout.order.count)
        XCTAssertEqual(store.visibleModules.last,.evidence)
        store.setVisible(.evidence,false)
        let restored=HomeLayoutStore(defaults:defaults)
        XCTAssertFalse(restored.visibleModules.contains(.evidence));XCTAssertEqual(restored.layout.order.last,.evidence)
    }
}
