import XCTest
@testable import AICore

final class AITaskDebugTests: XCTestCase {
    private func store() -> AITaskDebugStore {
        AITaskDebugStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    func testRecordsAndReloadsWhenEnabled() {
        let suite = AITaskDebugStore.enableKey
        UserDefaults.standard.set(true, forKey: suite)
        defer { UserDefaults.standard.removeObject(forKey: suite) }
        let store = store()
        store.record(.init(kind: .request, model: "m", system: "sys", input: "in", output: "out",
                           reasoning: "think", duration: 1.5), session: "session-a")
        XCTAssertEqual(store.entries("session-a").count, 1)
        XCTAssertEqual(store.entries("session-a").first?.reasoning, "think")
        let reloaded = AITaskDebugStore(root: store.rootURL)
        XCTAssertEqual(reloaded.entries("session-a").count, 1)
    }

    func testDisabledStoreWritesNothing() {
        UserDefaults.standard.set(false, forKey: AITaskDebugStore.enableKey)
        let store = store()
        store.record(.init(kind: .request, model: "m", system: "", input: "", output: "", reasoning: "", duration: 0), session: "s")
        XCTAssertTrue(store.entries("s").isEmpty)
    }

    func testKeepsOnlyRecentEntriesAndMirrorsSessions() {
        UserDefaults.standard.set(true, forKey: AITaskDebugStore.enableKey)
        defer { UserDefaults.standard.removeObject(forKey: AITaskDebugStore.enableKey) }
        let store = store()
        for index in 0..<(AITaskDebugStore.maximumEntries + 5) {
            store.record(.init(kind: .request, model: "m\(index)", system: "", input: "", output: "", reasoning: "", duration: 0), session: "long")
        }
        XCTAssertEqual(store.entries("long").count, AITaskDebugStore.maximumEntries)
        store.mirror(from: "long", to: "task")
        XCTAssertEqual(store.entries("task").first?.model, "m\(AITaskDebugStore.maximumEntries + 4)")
    }
}
