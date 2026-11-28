import XCTest
import AICore
@testable import LearningReader

@MainActor
final class AssistantTaskLifecycleTests: XCTestCase {
    func testRetryHasDistinctLeaseAndLateFinishCannotCompleteNewAttempt() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let tasks = AssistantBackgroundTasks(directory: directory)
        let destination = AssistantTaskDestination(kind: .weeklyPaper, id: UUID())
        let first = try XCTUnwrap(tasks.begin(destination.id, destination: destination, recoverable: true, expire: {}))
        XCTAssertNil(tasks.begin(destination.id, destination: destination, recoverable: true, expire: {}))
        tasks.finish(destination.id, attempt: first, success: false, error: URLError(.networkConnectionLost))
        XCTAssertEqual(tasks.activities.first?.state, .waitingForNetwork)
        let reopened = AssistantBackgroundTasks(directory: directory)
        XCTAssertEqual(reopened.activities.first?.state, .waitingForNetwork)
        XCTAssertTrue(reopened.canResume(destination))

        let next = try XCTUnwrap(tasks.begin(destination.id, destination: destination, recoverable: true, expire: {}))
        XCTAssertNotEqual(first, next)
        tasks.finish(destination.id, attempt: first, success: true)
        XCTAssertEqual(tasks.activities.first?.state, .running)
        tasks.finish(destination.id, attempt: next, success: true)
        XCTAssertEqual(tasks.activities.first?.state, .complete)
        XCTAssertEqual(tasks.activities.count, 1)
    }

    func testResumingReloadsDurableInputAndReusesCompletedResponse() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let task = AssistantTaskDestination(kind: .report, id: UUID())
        let store = AssistantResumeStore(directory: directory)
        let tasks = AssistantBackgroundTasks(directory: directory)
        let input = AssistantModelInput(.init(profile: .init(name: "Fixture", baseURL: "https://example.invalid", model: "fixture"),
            key: "secret-fixture-key", system: "study", messages: [.init(role: .user, text: "learning evidence")], sessionID: task.id.uuidString))
        tasks.start(task, detail: "测试", input: .model(input, .report)) {
            try store.saveResponse("现有结果", id: task.id)
            throw URLError(.notConnectedToInternet)
        }
        for _ in 0..<100 where tasks.activities.first?.state.isActive == true { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(tasks.activities.first?.state, .waitingForNetwork)
        let storage = try String(contentsOf: directory.appendingPathComponent(task.id.uuidString).appendingPathExtension("input"), encoding: .utf8)
        XCTAssertFalse(storage.contains("secret-fixture-key"))

        let reopened = AssistantBackgroundTasks(directory: directory)
        var resumed = 0
        reopened.configureRecovery { activity, checkpoint in
            resumed += 1
            XCTAssertEqual(activity.id, task.id)
            guard case .model(let restored, .report) = checkpoint else { XCTFail("Missing checkpoint"); return false }
            XCTAssertEqual(restored.messages.map(\.text), ["learning evidence"])
            return reopened.start(task, detail: "测试", input: checkpoint) {
                XCTAssertEqual(try store.response(String.self, id: task.id), "现有结果")
            }
        }
        reopened.resume(task)
        reopened.resume(task)
        for _ in 0..<100 where reopened.activities.first?.state != .complete { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(resumed, 1)
        XCTAssertEqual(reopened.activities.first?.state, .complete)
    }

    func testAuthorizationFailureDoesNotWaitForNetwork() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let tasks = AssistantBackgroundTasks(directory: directory)
        let destination = AssistantTaskDestination(kind: .ask, id: UUID())
        let attempt = try XCTUnwrap(tasks.begin(destination.id, destination: destination, recoverable: true, expire: {}))
        tasks.finish(destination.id, attempt: attempt, success: false, error: AIError.service(401))
        XCTAssertEqual(tasks.activities.first?.state, .failed)
        XCTAssertTrue(tasks.canResume(destination))
    }

    func testRestoringTasksPreservesIndependentResultsAndMarksActiveWorkInterrupted() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let tasks = AssistantBackgroundTasks(directory: directory)
        let first = AssistantTaskDestination(kind: .report, id: UUID())
        let second = AssistantTaskDestination(kind: .report, id: UUID())
        let pending = AssistantTaskDestination(kind: .integralOCR, id: UUID(), selection: 1, resultID: UUID())
        let output = AssistantResultStore(directory: directory.appendingPathComponent("results"))
        tasks.start(first, detail: "报告一") { try output.save("已保存", id: first.id) }
        tasks.start(second, detail: "报告二") { try output.save("第二份", id: second.id) }
        for _ in 0..<20 where tasks.activities.contains(where: { $0.state.isActive }) { await Task.yield() }
        XCTAssertEqual(tasks.activities.filter { $0.state == .complete }.count, 2)
        tasks.acknowledge(first)
        tasks.begin(try XCTUnwrap(pending.resultID), destination: pending, expire: {})
        defer { tasks.finish(pending.resultID!, success: false, cancelled: true) }

        let reopened = AssistantBackgroundTasks(directory: directory)
        XCTAssertEqual(reopened.activities.first(where: { $0.destination == pending })?.state, .interrupted)
        XCTAssertEqual(reopened.activities.first(where: { $0.destination == first })?.seen, true)
        XCTAssertEqual(reopened.activities.first(where: { $0.destination == second })?.state, .complete)
        XCTAssertEqual(try output.load(String.self, id: first.id), "已保存")
        XCTAssertEqual(try output.load(String.self, id: second.id), "第二份")
    }
}
