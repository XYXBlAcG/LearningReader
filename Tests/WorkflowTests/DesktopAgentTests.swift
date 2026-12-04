#if os(macOS)
import AppKit
import XCTest
import AICore
import LearningCore
@testable import LearningReader

final class DesktopAgentTests: XCTestCase {
    @MainActor
    func testDesktopToolbarKeepsFivePersistentActions() {
        let controls = ReaderToolbar()
        let identifiers = controls.toolbarDefaultItemIdentifiers(controls.toolbar)
        XCTAssertEqual(identifiers.filter { $0 != .flexibleSpace }.map(\.rawValue),
                       ["sidebar", "back", "forward", "search", "more"])
    }

    @MainActor
    func testDesktopWindowGivesTheReaderFullHeightWhenLogsAreHidden() {
        let reader = NSView()
        let logs = NSView()
        let host = DesktopWindowContent(content: reader, logs: logs)
        host.frame = NSRect(x: 0, y: 0, width: 980, height: 700)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(reader.frame.size, NSSize(width: 980, height: 700))
        host.showsLogs = true
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(reader.frame.size.height, 520)
        XCTAssertEqual(logs.frame.size.height, 180)
        host.showsLogs = false
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(reader.frame.size.height, 700)
    }

    func testResponseKeepsLatestCumulativeStreamSnapshot() async throws {
        let response = DesktopAgentResponse()
        await response.update(#"{"done":"#)
        await response.update(#"{"done":true,"message":"已完成"}"#)
        let output = await response.value
        let action = try AgentAction.decode(output)
        XCTAssertEqual(action.done, true)
        XCTAssertEqual(action.message, "已完成")
    }

    @MainActor
    func testCourseTaskResumesWithSourcesAndRequiresReviewBeforeWriting() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appendingPathComponent("Course")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("notes"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("exercises"), withIntermediateDirectories: true)
        let manifest = CourseManifest(schemaVersion: 1, title: "微积分", entry: "notes/limits.md",
                                      sections: [.init(kind: .note, path: "notes", title: "笔记"),
                                                 .init(kind: .exercise, path: "exercises", title: "练习")], assets: [])
        try JSONEncoder().encode(manifest).write(to: root.appendingPathComponent("course.json"))
        try Data("# 连续性复习".utf8).write(to: root.appendingPathComponent("exercises/existing.md"))
        try Data("# 极限\n\n## 连续性\n\n函数极限和连续性。".utf8).write(to: root.appendingPathComponent("notes/limits.md"))
        let source = CourseSource.local(root, configuration: .standard)
        let snapshot = try SnapshotStore(directory: directory.appendingPathComponent("Build"))
            .openLocal(root: root, configuration: .standard)
        let target = ReaderDocumentTarget(kind: .note, path: "notes/limits.md")
        let workspaceURL = directory.appendingPathComponent("Agent")
        let workspace = DesktopAgentWorkspace(directory: workspaceURL)
        let taskID = try XCTUnwrap(workspace.create(source: source, target: target, selection: "函数极限"))
        try workspace.prepare(taskID, command: "给本章出题")
        let tools = try DesktopAgentTools(source: source, snapshot: snapshot, staging: workspace.staging)
        let result = try tools.execute(.init(tool: "search_course", arguments: ["query": "连续性"]),
                                       task: try XCTUnwrap(workspace.task(taskID)), callID: "call_1")
        XCTAssertEqual(result.references.first?.target.path, target.path)
        XCTAssertFalse(result.references.first?.target.anchor.isEmpty ?? true)
        try workspace.record(taskID, call: .init(tool: "search_course", arguments: ["query": "连续性"]),
                             callID: "call_1", outcome: result)
        let reopened = DesktopAgentWorkspace(directory: workspaceURL)
        let recovered = try XCTUnwrap(reopened.task(taskID))
        XCTAssertEqual(recovered.context?.exchanges.count, 1)
        XCTAssertEqual(recovered.selection, "函数极限")
        XCTAssertEqual(recovered.references, result.references)
        let path = "exercises/limits-practice.md"
        let body = "# 极限练习\n\n## 题目\n\n计算 $x^2$。\n\n## 参考答案\n\n结果为 $1$。"
        let proposal = AgentToolCall(tool: "propose_exercise", arguments: ["title": "极限练习", "targetPath": path, "body": body])
        let staged = try tools.execute(proposal, task: recovered, callID: "call_2")
        try reopened.record(taskID, call: proposal, callID: "call_2", outcome: staged)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path))
        let proposalDraft = try XCTUnwrap(reopened.task(taskID)?.draft)
        XCTAssertEqual(try reopened.staging.read(proposalDraft.id).body, body)
        XCTAssertThrowsError(try tools.execute(.init(tool: "propose_exercise",
            arguments: ["title": "跨目录", "targetPath": "../blocked.md", "body": body]), task: recovered, callID: "call_3"))
        XCTAssertThrowsError(try tools.execute(.init(tool: "delete_note", arguments: ["id": "unused"]), task: recovered, callID: "call_4"))
        let model = ReaderModel(directory: directory.appendingPathComponent("Reader"))
        await model.previewLocal(root, markdown: false, excluding: [])
        let installed = await model.acceptDraft(selectAfterImport: false)
        XCTAssertEqual(installed?.id, source.id)
        let applied = await reopened.apply(taskID, model: model)
        XCTAssertEqual(applied?.path, path)
        XCTAssertTrue(try XCTUnwrap(reopened.task(taskID)?.draft).applied)
        let current = try await model.agentSnapshot(courseID: source.id)
        XCTAssertTrue(current.course.documents.contains { $0.path == path && $0.source == body })
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8), body)
        let duplicate = try await model.saveAgentCourseFile(.init(source: source, path: path), markdown: body)
        XCTAssertTrue(duplicate.duplicate)
        do {
            _ = try await model.saveAgentCourseFile(.init(source: source, path: path), markdown: body + "\n外部修改")
            XCTFail("Expected a write conflict")
        } catch {
            XCTAssertEqual(try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8), body)
        }
    }
}
#endif
