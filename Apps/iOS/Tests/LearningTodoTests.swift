import XCTest
@testable import LearningReader

@MainActor
final class LearningTodoTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func day(_ offset: Int) -> Date {
        let calendar = Calendar.current
        let base = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        return calendar.date(byAdding: .day, value: offset, to: base)!.addingTimeInterval(12 * 3600)
    }

    func testAddTrimsTitleAndPersists() {
        let store = LearningTodoStore(root: root)
        XCTAssertTrue(store.add(title: "  复习极限  ", now: day(0)))
        XCTAssertFalse(store.add(title: "   ", now: day(0)))
        XCTAssertEqual(store.active(on: day(0)).map(\.title), ["复习极限"])

        let restored = LearningTodoStore(root: root)
        XCTAssertEqual(restored.active(on: day(0)).map(\.title), ["复习极限"])
    }

    func testNewTasksStayAtTheTop() {
        let store = LearningTodoStore(root: root)
        store.add(title: "第一项", now: day(0))
        store.add(title: "第二项", now: day(0))
        XCTAssertEqual(store.active(on: day(0)).map(\.title), ["第二项", "第一项"])
    }

    func testDailyTaskResetsTheNextDay() throws {
        let store = LearningTodoStore(root: root)
        store.add(title: "背词", repeatsDaily: true, now: day(0))
        let id = try XCTUnwrap(store.active(on: day(0)).first?.id)
        store.toggle(id, now: day(0))

        XCTAssertTrue(store.active(on: day(0)).isEmpty)
        XCTAssertEqual(store.completed(on: day(0)).map(\.id), [id])
        XCTAssertEqual(store.active(on: day(1)).map(\.id), [id])
        XCTAssertTrue(store.completed(on: day(1)).isEmpty)
    }

    func testOneOffTaskCarriesOverThenDisappearsAfterCompletion() throws {
        let store = LearningTodoStore(root: root)
        store.add(title: "复习错题", now: day(0))
        let id = try XCTUnwrap(store.active(on: day(1)).first?.id)

        store.toggle(id, now: day(1))

        XCTAssertTrue(store.active(on: day(1)).isEmpty)
        XCTAssertEqual(store.completed(on: day(1)).count, 1)
        XCTAssertTrue(store.active(on: day(2)).isEmpty)
        XCTAssertTrue(store.completed(on: day(2)).isEmpty)
    }

    func testUncheckingRestoresTask() throws {
        let store = LearningTodoStore(root: root)
        store.add(title: "读一节", now: day(0))
        let id = try XCTUnwrap(store.active(on: day(0)).first?.id)
        store.toggle(id, now: day(0))
        store.toggle(id, now: day(0))

        XCTAssertEqual(store.active(on: day(0)).map(\.id), [id])
        XCTAssertTrue(store.completed(on: day(0)).isEmpty)
    }

    func testSwitchingRepeatKeepsTodayCompletionAndResetsTomorrow() throws {
        let store = LearningTodoStore(root: root)
        store.add(title: "整理笔记", now: day(0))
        let id = try XCTUnwrap(store.active(on: day(0)).first?.id)
        store.setRepeats(id, true)
        store.toggle(id, now: day(0))

        XCTAssertTrue(store.active(on: day(0)).isEmpty)
        XCTAssertEqual(store.active(on: day(1)).map(\.id), [id])
    }

    func testRenameTrimsTitleAndPersists() throws {
        let store = LearningTodoStore(root: root)
        store.add(title: "旧标题", now: day(0))
        let id = try XCTUnwrap(store.active(on: day(0)).first?.id)
        store.rename(id, title: "  新标题  ")
        store.rename(id, title: "   ")

        XCTAssertEqual(LearningTodoStore(root: root).active(on: day(0)).map(\.title), ["新标题"])
    }

    func testDeleteRemovesTask() throws {
        let store = LearningTodoStore(root: root)
        store.add(title: "待删除", now: day(0))
        let id = try XCTUnwrap(store.active(on: day(0)).first?.id)
        store.delete(id)

        XCTAssertTrue(store.active(on: day(0)).isEmpty)
        XCTAssertTrue(LearningTodoStore(root: root).active(on: day(0)).isEmpty)
    }

    func testNewerArchiveIsReadableButNotOverwritten() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let json = """
        {"version":2,"tasks":[{"id":"11111111-1111-1111-1111-111111111111","title":"保留任务","repeatsDaily":false,"createdAt":0,"completedAt":null}]}
        """
        let url = root.appendingPathComponent("tasks.json")
        try Data(json.utf8).write(to: url)

        let store = LearningTodoStore(root: root)
        XCTAssertTrue(store.isReadOnly)
        XCTAssertEqual(store.tasks.map(\.title), ["保留任务"])
        XCTAssertFalse(store.add(title: "不应写入"))
        XCTAssertEqual(store.tasks.map(\.title), ["保留任务"])
        XCTAssertTrue(String(decoding: try Data(contentsOf: url), as: UTF8.self).contains("\"version\":2"))
    }

    func testCorruptArchiveIsNotOverwritten() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("tasks.json")
        try Data("not json".utf8).write(to: url)

        let store = LearningTodoStore(root: root)
        XCTAssertTrue(store.isReadOnly)
        XCTAssertTrue(store.tasks.isEmpty)
        XCTAssertFalse(store.add(title: "不应写入"))
        XCTAssertEqual(try Data(contentsOf: url), Data("not json".utf8))
    }

    func testAddRollsBackWhenWriteFails() throws {
        try Data("blocked".utf8).write(to: root)
        let store = LearningTodoStore(root: root)
        XCTAssertFalse(store.add(title: "不会写入", now: day(0)))
        XCTAssertTrue(store.active(on: day(0)).isEmpty)
        XCTAssertNotNil(store.issue)
    }

    func testLinkedTaskPersistsAndCanOpenDifferentContent() throws {
        let location = LearningLocation(courseKey: "math", courseID: "course-math", kind: "note",
                                        path: "ch12/homework.md", title: "第十二次作业")
        let link = LearningTodoLink.document(location, detail: "数学分析")
        let store = LearningTodoStore(root: root)
        XCTAssertTrue(store.add(title: "完成第十二次作业", link: link, now: day(0)))
        let task = try XCTUnwrap(store.active(on: day(0)).first)
        XCTAssertEqual(task.link, link)
        XCTAssertEqual(task.link?.key, "document:" + location.key)

        let restored = try XCTUnwrap(LearningTodoStore(root: root).active(on: day(0)).first)
        XCTAssertEqual(restored.link, link)
        XCTAssertEqual(restored.title, "完成第十二次作业")

        let invalid = LearningTodoLink(kind: .document, title: "坏链接", detail: nil, location: nil, runID: nil)
        XCTAssertFalse(invalid.isValid)
        store.setLink(task.id, invalid)
        XCTAssertEqual(LearningTodoStore(root: root).active(on: day(0)).first?.link, link)

        store.setLink(task.id, nil)
        XCTAssertNil(LearningTodoStore(root: root).active(on: day(0)).first?.link)
    }

    func testPaperLinkPersistsWithStableIdentity() throws {
        let runID = UUID()
        let link = LearningTodoLink(kind: .paper, title: "每周练习 · 2026-12-13", detail: nil,
                                    location: nil, runID: runID)
        XCTAssertTrue(link.isValid)
        let store = LearningTodoStore(root: root)
        XCTAssertTrue(store.add(title: "做练习题", link: link, now: day(0)))
        let restored = try XCTUnwrap(LearningTodoStore(root: root).active(on: day(0)).first?.link)
        XCTAssertEqual(restored.runID, runID)
        XCTAssertEqual(restored.key, "paper:" + runID.uuidString)
    }

    func testOldTaskWithoutLinkStillDecodes() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let json = """
        {"version":1,"tasks":[{"id":"22222222-2222-2222-2222-222222222222","title":"旧任务","repeatsDaily":false,"createdAt":0,"completedAt":null}]}
        """
        let url = root.appendingPathComponent("tasks.json")
        try Data(json.utf8).write(to: url)

        let store = LearningTodoStore(root: root)
        XCTAssertFalse(store.isReadOnly)
        XCTAssertEqual(store.tasks.first?.title, "旧任务")
        XCTAssertNil(store.tasks.first?.link)
    }
}
