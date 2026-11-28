import XCTest
@testable import MathEditorCore

final class KeyboardLayoutTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "MathKeyKeyboardLayoutTests." + UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testNormalizationRemovesDuplicatesAndCapsShortcuts() {
        let layout = KeyboardLayout(
            shortcuts: [.text("x"), .text("x"), .text("1"), .text("2"), .text("3"), .text("4"), .text("5"), .text("6"), .text("7")],
            categories: [.letters, .letters, .math],
            defaultCategory: .matrix,
            hapticsEnabled: false,
            showsSymbolRow: false,
            showsNavigationRow: true
        ).normalized()
        XCTAssertEqual(layout.shortcuts.count, 6)
        XCTAssertEqual(layout.shortcuts.first, .text("x"))
        XCTAssertEqual(layout.categories, [.letters, .math])
        XCTAssertEqual(layout.defaultCategory, .letters)
        XCTAssertFalse(layout.hapticsEnabled)
        XCTAssertFalse(layout.showsSymbolRow)
    }

    func testEmptyCategoriesFallBackToAll() {
        let layout = KeyboardLayout(shortcuts: [], categories: [], defaultCategory: .letters,
                                    hapticsEnabled: true, showsSymbolRow: true, showsNavigationRow: true).normalized()
        XCTAssertEqual(layout.categories, KeyboardCategory.allCases)
        XCTAssertEqual(layout.defaultCategory, .letters)
    }

    func testStoreRoundTrip() {
        let store = KeyboardLayoutStore(defaults: defaults)
        var layout = KeyboardLayout.default
        layout.shortcuts = [.template(.integral), .text("z")]
        layout.categories = [.templates, .matrix]
        layout.defaultCategory = .matrix
        layout.hapticsEnabled = false
        layout.showsSymbolRow = false
        layout.showsNavigationRow = false
        store.save(layout)
        XCTAssertEqual(store.load(), layout.normalized())
    }

    func testLegacyShortcutMigration() {
        defaults.set(["x", "t:fraction", "1"], forKey: "shortcutKeys")
        let store = KeyboardLayoutStore(defaults: defaults)
        XCTAssertEqual(store.load().shortcuts, [.text("x"), .template(.fraction), .text("1")])
        XCTAssertNotNil(defaults.data(forKey: KeyboardLayoutStore.storageKey))
    }

    func testLegacyTemplateMigration() {
        defaults.set(["fraction", "sum"], forKey: "favoriteTemplates")
        let store = KeyboardLayoutStore(defaults: defaults)
        XCTAssertEqual(store.load().shortcuts, [.template(.fraction), .template(.sum)])
    }

    func testKeyClicksDefaultToEnabledWhenMissingFromStoredLayout() throws {
        let legacy = """
        {"shortcuts":["text:x"],"categories":["letters","math"],"defaultCategory":"math",
         "hapticsEnabled":false,"showsSymbolRow":true,"showsNavigationRow":true}
        """
        let layout = try JSONDecoder().decode(KeyboardLayout.self, from: Data(legacy.utf8))
        XCTAssertTrue(layout.keyClicksEnabled)
        XCTAssertFalse(layout.hapticsEnabled)
    }

    func testKeyClicksRoundTripsThroughStore() {
        let store = KeyboardLayoutStore(defaults: defaults)
        var layout = KeyboardLayout.default
        layout.keyClicksEnabled = false
        store.save(layout)
        XCTAssertFalse(store.load().keyClicksEnabled)
    }

    func testShortcutCodingUsesStableStrings() throws {
        let shortcut = MathKeyboardShortcut.template(.squareRoot)
        let data = try JSONEncoder().encode([shortcut])
        XCTAssertEqual(String(data: data, encoding: .utf8), "[\"template:squareRoot\"]")
        XCTAssertEqual(try JSONDecoder().decode([MathKeyboardShortcut].self, from: data), [shortcut])
    }
}


extension KeyboardLayoutTests {
    func testEmptyShortcutsSurvivePersistenceAndRestrictedLayout() throws {
        let id = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let store = KeyboardLayoutStore(defaults: defaults)
        var layout = KeyboardLayout.default
        layout.shortcuts = []
        store.save(layout)
        XCTAssertEqual(store.load(readOnly: true).shortcuts, [])
        XCTAssertEqual(KeyboardLayout.restrictedDefault.shortcuts, [])
        XCTAssertEqual(KeyboardLayout.restrictedDefault.categories, layout.categories)
    }
}
