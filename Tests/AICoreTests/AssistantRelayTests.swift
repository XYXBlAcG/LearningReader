import XCTest
import Foundation
@testable import AICore

final class AssistantRelayTests: XCTestCase {
    private var root: URL!
    private var store: AssistantRelayStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("assistant-relay-" + UUID().uuidString)
        store = AssistantRelayStore(root: root)
        try store.prepare()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testEnqueueAndLoadTaskRoundTrips() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let task = AssistantRelayTask(id: UUID(), createdAt: date, deviceID: "iphone-1",
                                      prompt: "解释特征值", document: "矩阵 A", title: "线性代数")
        try store.enqueue(task)

        let tasks = try store.loadTasks()
        XCTAssertEqual(tasks.count, 1)
        XCTAssertEqual(tasks.first?.id, task.id)
        XCTAssertEqual(tasks.first?.createdAt, date)
        XCTAssertEqual(tasks.first?.deviceID, "iphone-1")
        XCTAssertEqual(tasks.first?.prompt, "解释特征值")
        XCTAssertEqual(tasks.first?.document, "矩阵 A")
        XCTAssertEqual(tasks.first?.mode, "answer")
    }

    func testEnqueueSameTaskIDIsIdempotent() throws {
        let id = UUID()
        try store.enqueue(AssistantRelayTask(id: id, deviceID: "iphone-1", prompt: "第一版"))
        try store.enqueue(AssistantRelayTask(id: id, deviceID: "iphone-1", prompt: "第二版"))

        let tasks = try store.loadTasks()
        XCTAssertEqual(tasks.count, 1)
        XCTAssertEqual(tasks.first?.prompt, "第二版")
    }

    func testDoneResultRoundTripsAndCanBeRemoved() throws {
        let taskID = UUID()
        try store.enqueue(AssistantRelayTask(id: taskID, deviceID: "iphone-1", prompt: "问题"))
        let date = Date(timeIntervalSince1970: 1_700_000_100)
        let result = AssistantRelayResult(taskID: taskID, status: .done, markdown: "**回答**",
                                          completedAt: date, deviceID: "iphone-1",
                                          prompt: "问题", title: "标题")
        try store.writeResult(result)

        XCTAssertEqual(try store.loadResults(), [result])
        try store.removeTask(id: taskID)
        XCTAssertTrue(try store.loadTasks().isEmpty)
        try store.removeResult(id: taskID)
        XCTAssertTrue(try store.loadResults().isEmpty)
    }

    func testFailedResultKeepsError() throws {
        let taskID = UUID()
        let result = AssistantRelayResult(taskID: taskID, status: .failed, error: "缺少模型 Key",
                                          completedAt: Date(timeIntervalSince1970: 1_700_000_200))
        try store.writeResult(result)

        let loaded = try store.loadResults()
        XCTAssertEqual(loaded.first?.status, .failed)
        XCTAssertEqual(loaded.first?.error, "缺少模型 Key")
        XCTAssertNil(loaded.first?.markdown)
    }

    func testWritingSameResultIDReplacesContent() throws {
        let taskID = UUID()
        try store.writeResult(AssistantRelayResult(taskID: taskID, status: .failed, error: "第一版"))
        try store.writeResult(AssistantRelayResult(taskID: taskID, status: .done, markdown: "第二版"))

        let loaded = try store.loadResults()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.status, .done)
        XCTAssertEqual(loaded.first?.markdown, "第二版")
    }

    func testResultsAreSortedAndMalformedFilesAreIgnored() throws {
        let first = AssistantRelayResult(taskID: UUID(), status: .done, markdown: "一",
                                         completedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let second = AssistantRelayResult(taskID: UUID(), status: .done, markdown: "二",
                                          completedAt: Date(timeIntervalSince1970: 1_700_000_100))
        try store.writeResult(second)
        try store.writeResult(first)
        try Data("not json".utf8).write(to: store.resultsDirectory.appendingPathComponent("broken.json"))

        let loaded = try store.loadResults()
        XCTAssertEqual(loaded.compactMap(\.markdown), ["一", "二"])
    }
}
