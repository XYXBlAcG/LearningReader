import XCTest
import AICore
@testable import LearningReader

final class AgentReportTests:XCTestCase {
    @MainActor func testStoreUpsertsAndReloads() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=AgentReportStore(root:root)
        let id=UUID(),profileID=UUID()
        let start=Date(timeIntervalSince1970:100)
        let report=AgentTaskReport(id:id,command:"整理笔记",profileID:profileID,model:"model",startedAt:start,endedAt:Date(timeIntervalSince1970:110),status:.completed,result:"完成",issue:nil,steps:[],diagnostics:[],sources:[],artifacts:[])
        store.save(report)
        XCTAssertEqual(store.reports.count,1);XCTAssertNil(store.issue)
        let reloaded=AgentReportStore(root:root)
        XCTAssertEqual(reloaded.reports.first?.result,"完成")
        var updated=report
        updated=AgentTaskReport(id:id,command:report.command,profileID:profileID,model:"model",startedAt:start,endedAt:Date(timeIntervalSince1970:120),status:.failed,result:nil,issue:"失败",steps:[],diagnostics:[],sources:[],artifacts:[])
        store.save(updated)
        XCTAssertEqual(store.reports.count,1);XCTAssertEqual(store.reports.first?.status.rawValue,"failed")
    }

    func testReportDerivesSourcesAndArtifacts() throws {
        let noteID=UUID(),exerciseID=UUID()
        var context=AgentContext(command:"整理课程")
        context.append(tool:"read_file",arguments:["courseID":"c","path":"lesson.md","kind":"note"],outcome:.ok("{}"))
        context.append(tool:"create_note",arguments:["title":"笔记"],outcome:.ok(#"{"id":"\#(noteID.uuidString)","title":"笔记"}"#))
        context.append(tool:"create_exercise",arguments:["title":"题目","courseID":"c","sourcePath":"exercise.md"],outcome:.ok(#"{"id":"\#(exerciseID.uuidString)","verification":"unverified"}"#))
        let report=AgentTaskReport.make(context:context,diagnostics:[],profileID:UUID(),model:"model",startedAt:Date(),endedAt:Date(),status:.completed,result:"完成",issue:nil)
        XCTAssertEqual(report.sources.map(\.path),["lesson.md"])
        XCTAssertEqual(report.artifacts.map(\.title),["笔记","题目"])
        XCTAssertEqual(report.artifacts.map(\.kind),["note","exercise"])
        XCTAssertEqual(report.toolCalls,3);XCTAssertEqual(report.failures,0)
    }
}
