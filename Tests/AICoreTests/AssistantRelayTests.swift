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

    func testLegacyTaskAndResultJSONWithoutNewFieldsDecode() throws {
        let taskID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        let taskJSON = """
        {"id":"\(taskID.uuidString)","createdAt":"2026-01-02T03:04:05Z","deviceID":"iphone-1","prompt":"旧问题","mode":"answer"}
        """
        try Data(taskJSON.utf8).write(to: store.tasksDirectory.appendingPathComponent(taskID.uuidString.lowercased() + ".json"))
        let task = try XCTUnwrap(try store.loadTasks().first)
        XCTAssertEqual(task.id, taskID)
        XCTAssertEqual(task.prompt, "旧问题")
        XCTAssertNil(task.conversationID)
        XCTAssertNil(task.hintTier)
        XCTAssertNil(task.history)
        XCTAssertNil(task.courseID)
        XCTAssertNil(task.cli)

        let resultID = UUID(uuidString: "66666666-7777-8888-9999-AAAAAAAAAAAA")!
        let resultJSON = """
        {"taskID":"\(resultID.uuidString)","status":"done","markdown":"旧回答","completedAt":"2026-01-02T03:05:05Z","deviceID":"iphone-1","prompt":"旧问题","title":"标题"}
        """
        try Data(resultJSON.utf8).write(to: store.resultsDirectory.appendingPathComponent(resultID.uuidString.lowercased() + ".json"))
        let result = try XCTUnwrap(try store.loadResults().first)
        XCTAssertEqual(result.taskID, resultID)
        XCTAssertEqual(result.status, .done)
        XCTAssertEqual(result.markdown, "旧回答")
        XCTAssertNil(result.conversationID)
        XCTAssertNil(result.mode)
        XCTAssertNil(result.changedFiles)
        XCTAssertNil(result.history)
    }

    func testNewTaskAndResultFieldsRoundTripIncludingCancelled() throws {
        let date = Date(timeIntervalSince1970: 1_700_100_000)
        let taskID = UUID()
        let task = AssistantRelayTask(
            id: taskID, createdAt: date, deviceID: "iphone-1", prompt: "请解释",
            document: "原始文档", title: "线性代数", mode: "answer",
            conversationID: "conv-1", hintTier: AIHintTier.step.rawValue,
            history: [AssistantRelayMessage(role: "user", text: "上一问"),
                      AssistantRelayMessage(role: "assistant", text: "上一答")]
        )
        try store.enqueue(task)
        XCTAssertEqual(try store.loadTasks(), [task])

        let courseTask = AssistantRelayTask(
            deviceID: "iphone-1", prompt: "整理笔记", title: "课程任务：数学",
            mode: "course-task", courseID: "course-1", courseTitle: "数学", cli: "codex"
        )
        try store.enqueue(courseTask)
        XCTAssertEqual(try store.loadTasks().first(where: { $0.id == courseTask.id })?.courseID, "course-1")

        let result = AssistantRelayResult(
            taskID: taskID, status: .cancelled, markdown: "部分内容", error: "已取消",
            completedAt: date.addingTimeInterval(10), deviceID: "iphone-1",
            prompt: "请解释", title: "线性代数", artifacts: nil, summary: "已停止",
            payload: ["courseID": "course-1"], requiresApproval: false,
            conversationID: "conv-1", hintTier: AIHintTier.step.rawValue,
            cli: "Codex", changedFiles: ["notes/a.md"], log: "运行日志",
            mode: "course-task", document: "原始文档",
            history: [AssistantRelayMessage(role: "user", text: "上一问")]
        )
        try store.writeResult(result)
        let loaded = try XCTUnwrap(try store.loadResults().first(where: { $0.taskID == taskID }))
        XCTAssertEqual(loaded, result)
        XCTAssertEqual(loaded.status, .cancelled)
        XCTAssertEqual(loaded.history?.first?.text, "上一问")
    }

    func testProgressCancelAndPresenceRoundTripAtomically() throws {
        let taskID = UUID()
        let progress = AssistantRelayProgress(
            taskID: taskID, phase: .running, partialMarkdown: "部分",
            steps: ["开始", "修改文件"], summary: "进行中", changedFiles: ["a.md"],
            log: "日志", updatedAt: Date(timeIntervalSince1970: 1_700_200_000)
        )
        try store.writeProgress(progress)
        XCTAssertEqual(try store.loadProgress(), [progress])
        let progressData = try Data(contentsOf: store.progressDirectory.appendingPathComponent(taskID.uuidString.lowercased() + ".json"))
        let progressText = String(decoding: progressData, as: UTF8.self)
        XCTAssertFalse(progressText.contains("\n"))
        XCTAssertTrue(progressText.contains("2023-11-17T"))
        XCTAssertNotNil(try? JSONDecoder.iso8601.decode(AssistantRelayProgress.self, from: progressData))
        try store.removeProgress(id: taskID)
        XCTAssertTrue(try store.loadProgress().isEmpty)

        let cancelURL = try store.requestCancel(taskID: taskID, deviceID: "iphone-1",
                                               at: Date(timeIntervalSince1970: 1_700_200_010))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cancelURL.path))
        XCTAssertTrue(store.isCancellationRequested(for: taskID))
        XCTAssertEqual(store.cancellation(for: taskID)?.deviceID, "iphone-1")
        try store.removeCancel(id: taskID)
        XCTAssertFalse(store.isCancellationRequested(for: taskID))

        let deviceID = "mac/../evil"
        let presence = AssistantRelayPresence(
            deviceID: deviceID, kind: AssistantRelayPresence.macKind,
            updatedAt: Date(timeIntervalSince1970: 1_700_200_020), version: "0.1.0 (1)",
            supportedModes: ["answer", "course-task", "cet-import"],
            courses: [AssistantRelayCourse(id: "c1", title: "数学")],
            clis: [AssistantRelayCLI(id: "codex", name: "Codex", version: "0.168.0", available: true)]
        )
        let presenceURL = try store.writePresence(presence)
        XCTAssertEqual(presenceURL.deletingLastPathComponent().standardizedFileURL, store.presenceDirectory.standardizedFileURL)
        XCTAssertFalse(presenceURL.lastPathComponent.contains("/"))
        let loadedPresence = try XCTUnwrap(try store.loadPresences().first(where: { $0.deviceID == deviceID }))
        XCTAssertEqual(loadedPresence, presence)
        XCTAssertEqual(loadedPresence.id, deviceID)
    }

    func testRelayFolderLocationDistinguishesICloudLocalAndOther() {
        let cloud = AssistantRelayFolder.locate(
            URL(fileURLWithPath: "/Users/x/Library/Mobile Documents/com~apple~CloudDocs/zhixurally/")
        )
        XCTAssertEqual(cloud.storage, .iCloudDrive)
        XCTAssertTrue(cloud.isICloudDrive)
        XCTAssertFalse(cloud.isOnDeviceOnly)
        XCTAssertEqual(cloud.relativePath, "zhixurally")
        XCTAssertEqual(cloud.displayName, "iCloud 云盘 › zhixurally")

        let nested = AssistantRelayFolder.locate(
            URL(fileURLWithPath: "/private/var/mobile/Library/Mobile Documents/com~apple~CloudDocs/课程/接力")
        )
        XCTAssertEqual(nested.storage, .iCloudDrive)
        XCTAssertEqual(nested.displayName, "iCloud 云盘 › 课程 › 接力")

        let container = URL(fileURLWithPath: "/private/var/mobile/Containers/Data/Application/ABC-123")
        let local = AssistantRelayFolder.locate(
            container.appendingPathComponent("Documents/接力"),
            localContainer: container
        )
        XCTAssertEqual(local.storage, .localDevice)
        XCTAssertTrue(local.isOnDeviceOnly)
        XCTAssertEqual(local.relativePath, "Documents/接力")
        XCTAssertEqual(local.displayName, "此设备本机 › 接力")

        let otherApp = AssistantRelayFolder.locate(
            URL(fileURLWithPath: "/private/var/mobile/Containers/Shared/AppGroup/X/File Provider Storage/资料/接力")
        )
        XCTAssertEqual(otherApp.storage, .localDevice)
        XCTAssertTrue(otherApp.isOnDeviceOnly)
        XCTAssertEqual(otherApp.displayName, "此设备本机 › 接力")

        let other = AssistantRelayFolder.locate(URL(fileURLWithPath: "/tmp/zhixu relay/"))
        XCTAssertEqual(other.storage, .other)
        XCTAssertFalse(other.isOnDeviceOnly)
        XCTAssertEqual(other.displayName, "其他位置 › zhixu relay")
    }

    func testPresenceOnlineWindowAndArtifactPathValidation() throws {
        let presence = AssistantRelayPresence(deviceID: "mac-1", kind: AssistantRelayPresence.macKind,
                                              updatedAt: Date(timeIntervalSince1970: 1_000))
        XCTAssertTrue(presence.isOnline(at: Date(timeIntervalSince1970: 1_010)))
        XCTAssertFalse(presence.isOnline(at: Date(timeIntervalSince1970: 1_016)))

        let taskID = UUID()
        for name in ["", "../evil", "a/b", "a\\b", ".", ".."] {
            XCTAssertNil(store.artifactURL(taskID: taskID, name: name), name)
            XCTAssertThrowsError(try store.writeArtifact(data: Data("x".utf8), name: name, taskID: taskID), name)
        }
        let url = try XCTUnwrap(store.artifactURL(taskID: taskID, name: "paper.pdf"))
        let written = try store.writeArtifact(data: Data("%PDF".utf8), name: "paper.pdf", taskID: taskID)
        XCTAssertEqual(written.standardizedFileURL, url.standardizedFileURL)
        XCTAssertEqual(try Data(contentsOf: written), Data("%PDF".utf8))
        let directory = try FileManager.default.attributesOfItem(atPath: store.artifactDirectory(taskID: taskID).path)[.posixPermissions] as? NSNumber
        XCTAssertNotNil(directory)
    }
}

private extension JSONDecoder {
    static var iso8601: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
