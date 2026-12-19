import XCTest
@testable import AICore

final class AssistantRelayConversationTests: XCTestCase {
    private let profile = AIProfile(name: "测试", api: .chatCompletions,
                                     baseURL: "https://example.com/v1", model: "test-model")

    @MainActor
    private func makeSession(withAnswer: Bool = true, generating: Bool = false) throws -> (AIConversation, AIMaterial, AIMessage) {
        let material = AIMaterial(title: "问 AI", text: "原问题", document: "原始文档")
        let initial = try material.message()
        var record = StudyRecord(material: material, initial: initial, system: "teach", action: .home)
        if withAnswer || generating {
            var version = StudyVersion(input: [], model: "local", service: "local")
            version.answer = generating ? "" : "初始回答"
            version.status = generating ? .generating : .complete
            record.versions = [version]
        }
        let session = AIConversation(title: record.title, profile: profile, key: "fixture-key",
                                     system: record.system, initial: initial, restored: record)
        return (session, material, initial)
    }

    func testOldStudyVersionWithoutRelayTaskIDDecodes() throws {
        var version = StudyVersion(input: [], model: "m", service: "s")
        version.answer = "a"
        version.status = .complete
        var data = try JSONEncoder().encode(version)
        var object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "relayTaskID")
        data = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(StudyVersion.self, from: data)
        XCTAssertNil(decoded.relayTaskID)
        XCTAssertEqual(decoded.answer, "a")
    }

    @MainActor
    func testAppendRelayTurnAddsAssistantContextAndPersistsIdempotently() throws {
        let (session, _, _) = try makeSession()
        var updates: [StudyRecord] = []
        session.onUpdate = { updates.append($0) }
        let taskID = UUID()
        let date = Date(timeIntervalSince1970: 1_700_300_000)

        XCTAssertTrue(session.appendRelayTurn(prompt: "  追问  ", answer: "  Mac 回答  ",
                                              taskID: taskID, completedAt: date,
                                              model: "Codex", hintTier: .step))
        XCTAssertEqual(updates.count, 1)
        XCTAssertEqual(session.record.versions.count, 2)
        let version = try XCTUnwrap(session.record.versions.last)
        XCTAssertEqual(version.answer, "Mac 回答")
        XCTAssertEqual(version.status, .complete)
        XCTAssertEqual(version.relayTaskID, taskID)
        XCTAssertEqual(version.hintLevel, .step)
        XCTAssertEqual(version.model, "Codex")
        XCTAssertEqual(version.service, "Mac 接力")
        XCTAssertEqual(version.date, date)
        XCTAssertEqual(version.input.map(\.role), [.assistant, .user])
        XCTAssertEqual(version.input.first?.text, "初始回答")
        XCTAssertEqual(version.input.last?.text, "追问")
        XCTAssertEqual(session.chatTurns.last?.role, .assistant)
        XCTAssertEqual(session.chatTurns.last?.text, "Mac 回答")
        XCTAssertFalse(session.chatTurns.contains { $0.text.contains("当前提示层级") })

        // Repeated poll/result import must not duplicate the turn.
        XCTAssertTrue(session.appendRelayTurn(prompt: "追问", answer: "Mac 回答",
                                              taskID: taskID, completedAt: date))
        XCTAssertEqual(session.record.versions.count, 2)
        XCTAssertEqual(updates.count, 1)

        // Persisted StudyRecord keeps the relay marker for idempotency after restart.
        let data = try JSONEncoder().encode(try XCTUnwrap(updates.first))
        let restored = try JSONDecoder().decode(StudyRecord.self, from: data)
        XCTAssertEqual(restored.versions.last?.relayTaskID, taskID)
        XCTAssertEqual(restored.versions.last?.hintLevel, .step)

        // A later Mac answer has distinct task ID and extends the transcript.
        XCTAssertTrue(session.appendRelayTurn(prompt: "再追问", answer: "第二答", taskID: UUID()))
        XCTAssertEqual(session.record.versions.count, 3)
        XCTAssertEqual(session.record.versions.last?.input.map(\.text), ["初始回答", "追问", "Mac 回答", "再追问"])
    }

    @MainActor
    func testAppendRelayTurnRejectsEmptyMalformedAndRunningConversation() throws {
        let (session, _, _) = try makeSession()
        XCTAssertFalse(session.appendRelayTurn(prompt: "", answer: "答", taskID: UUID()))
        XCTAssertFalse(session.appendRelayTurn(prompt: "问", answer: "   ", taskID: UUID()))
        XCTAssertEqual(session.record.versions.count, 1)

        let (running, _, _) = try makeSession(generating: true)
        XCTAssertTrue(running.running)
        XCTAssertFalse(running.appendRelayTurn(prompt: "问", answer: "答", taskID: UUID()))
        XCTAssertEqual(running.record.versions.count, 1)
    }

    @MainActor
    func testAppendedRelayTurnBecomesCurrentVersionAfterUserSelectedOlderVersion() throws {
        let (session, _, _) = try makeSession()
        let first = try XCTUnwrap(session.record.versions.first)
        // Selecting an older version is supported via init(selectedVersionID:)
        var record = session.record
        var second = StudyVersion(input: [], model: "local", service: "local")
        second.answer = "第二答"
        second.status = .complete
        record.versions.append(second)
        let selected = AIConversation(title: record.title, profile: profile, key: "fixture-key",
                                      system: record.system, initial: record.initial,
                                      restored: record, selectedVersionID: first.id)
        XCTAssertEqual(selected.answer, "初始回答")
        let taskID = UUID()
        XCTAssertTrue(selected.appendRelayTurn(prompt: "问", answer: "Mac 答", taskID: taskID))
        XCTAssertEqual(selected.record.versions.last?.id, selected.currentVersion?.id)
        XCTAssertEqual(selected.currentVersion?.answer, "Mac 答")
        XCTAssertEqual(selected.currentVersion?.relayTaskID, taskID)
    }
}
