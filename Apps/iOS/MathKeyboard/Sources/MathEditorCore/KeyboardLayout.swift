import Foundation

public enum KeyboardCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case letters, math, numbers, templates, matrix
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .letters: return "字母"
        case .math: return "数学"
        case .numbers: return "数字"
        case .templates: return "模板"
        case .matrix: return "矩阵"
        }
    }
}

public enum MathKeyboardShortcut: Hashable, Sendable, Identifiable {
    case text(String)
    case template(FormulaTemplate)
    public var id: String { storageValue }
    public var storageValue: String {
        switch self {
        case .text(let value): return "text:" + value
        case .template(let template): return "template:" + template.rawValue
        }
    }
    public var label: String {
        switch self {
        case .text(let value): return value
        case .template(let template): return template.label
        }
    }
    public var accessibilityLabel: String {
        switch self {
        case .text(let value): return value
        case .template(let template): return template.name
        }
    }
    public init(storageValue: String) {
        if storageValue.hasPrefix("template:"),
           let template = FormulaTemplate(rawValue: String(storageValue.dropFirst(9))) {
            self = .template(template)
        } else if storageValue.hasPrefix("text:") {
            self = .text(String(storageValue.dropFirst(5)))
        } else if storageValue.hasPrefix("t:"),
                  let template = FormulaTemplate(rawValue: String(storageValue.dropFirst(2))) {
            self = .template(template)
        } else {
            self = .text(storageValue)
        }
    }
}

extension MathKeyboardShortcut: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self = MathKeyboardShortcut(storageValue: try container.decode(String.self))
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(storageValue)
    }
}

public struct KeyboardLayout: Codable, Equatable, Sendable {
    public var shortcuts: [MathKeyboardShortcut]
    public var categories: [KeyboardCategory]
    public var defaultCategory: KeyboardCategory
    public var hapticsEnabled: Bool
    public var keyClicksEnabled: Bool
    public var showsSymbolRow: Bool
    public var showsNavigationRow: Bool
    public var preferredOutput: FormulaOutput?
    public var preferredSymbols: SymbolOutput?
    private enum CodingKeys: String, CodingKey {
        case shortcuts, categories, defaultCategory, hapticsEnabled, keyClicksEnabled
        case showsSymbolRow, showsNavigationRow, preferredOutput, preferredSymbols
    }
    public init(shortcuts: [MathKeyboardShortcut], categories: [KeyboardCategory], defaultCategory: KeyboardCategory,
                hapticsEnabled: Bool, keyClicksEnabled: Bool = true, showsSymbolRow: Bool, showsNavigationRow: Bool,
                preferredOutput: FormulaOutput? = nil, preferredSymbols: SymbolOutput? = nil) {
        self.shortcuts = shortcuts
        self.categories = categories
        self.defaultCategory = defaultCategory
        self.hapticsEnabled = hapticsEnabled
        self.keyClicksEnabled = keyClicksEnabled
        self.showsSymbolRow = showsSymbolRow
        self.showsNavigationRow = showsNavigationRow
        self.preferredOutput = preferredOutput
        self.preferredSymbols = preferredSymbols
    }
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        shortcuts = try container.decodeIfPresent([MathKeyboardShortcut].self, forKey: .shortcuts) ?? []
        categories = try container.decodeIfPresent([KeyboardCategory].self, forKey: .categories) ?? KeyboardCategory.allCases
        defaultCategory = try container.decodeIfPresent(KeyboardCategory.self, forKey: .defaultCategory) ?? .letters
        hapticsEnabled = try container.decodeIfPresent(Bool.self, forKey: .hapticsEnabled) ?? true
        keyClicksEnabled = try container.decodeIfPresent(Bool.self, forKey: .keyClicksEnabled) ?? true
        showsSymbolRow = try container.decodeIfPresent(Bool.self, forKey: .showsSymbolRow) ?? true
        showsNavigationRow = try container.decodeIfPresent(Bool.self, forKey: .showsNavigationRow) ?? true
        preferredOutput = try container.decodeIfPresent(FormulaOutput.self, forKey: .preferredOutput)
        preferredSymbols = try container.decodeIfPresent(SymbolOutput.self, forKey: .preferredSymbols)
    }
    public static let `default` = KeyboardLayout(
        shortcuts: [.text("x"), .text("y"), .template(.fraction), .template(.squareRoot)],
        categories: KeyboardCategory.allCases,
        defaultCategory: .letters,
        hapticsEnabled: true,
        keyClicksEnabled: true,
        showsSymbolRow: true,
        showsNavigationRow: true
    )
    public static var restrictedDefault: Self {
        var layout = Self.default
        layout.shortcuts = []
        return layout
    }

    public func normalized() -> KeyboardLayout {
        var seenCategories = Set<KeyboardCategory>()
        var categories = categories.filter { seenCategories.insert($0).inserted }
        if categories.isEmpty { categories = KeyboardCategory.allCases }
        var seenShortcuts = Set<String>()
        let shortcuts = shortcuts.filter { seenShortcuts.insert($0.storageValue).inserted }.prefix(6)
        return KeyboardLayout(
            shortcuts: Array(shortcuts),
            categories: categories,
            defaultCategory: categories.contains(defaultCategory) ? defaultCategory : categories[0],
            hapticsEnabled: hapticsEnabled,
            keyClicksEnabled: keyClicksEnabled,
            showsSymbolRow: showsSymbolRow,
            showsNavigationRow: showsNavigationRow,
            preferredOutput: preferredOutput,
            preferredSymbols: preferredSymbols
        )
    }
}

public final class KeyboardLayoutStore {
    public static let appGroupIdentifier = "group.chatgpt.nice114514.MathKey"
    public static let storageKey = "keyboardLayout.v1"
    public let defaults: UserDefaults
    private let fallback: UserDefaults?
    public init(defaults: UserDefaults, fallback: UserDefaults? = nil) {
        self.defaults = defaults
        self.fallback = fallback
    }
    public static var sharedDefaults: UserDefaults? {
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) != nil else { return nil }
        return UserDefaults(suiteName: appGroupIdentifier)
    }
    public static var shared: KeyboardLayoutStore {
        if let shared = sharedDefaults { return KeyboardLayoutStore(defaults: shared, fallback: .standard) }
        return KeyboardLayoutStore(defaults: .standard)
    }
    public static var isSharedAvailable: Bool { sharedDefaults != nil }

    public func load(readOnly: Bool = false) -> KeyboardLayout {
        if let data = defaults.data(forKey: Self.storageKey),
           let layout = try? JSONDecoder().decode(KeyboardLayout.self, from: data) {
            return layout.normalized()
        }
        if let layout = legacyLayout(from: defaults) {
            if !readOnly { save(layout) }
            return layout
        }
        if let fallback, let data = fallback.data(forKey: Self.storageKey),
           let layout = try? JSONDecoder().decode(KeyboardLayout.self, from: data) {
            if !readOnly { save(layout) }
            return layout.normalized()
        }
        if let fallback, let layout = legacyLayout(from: fallback) {
            if !readOnly { save(layout) }
            return layout
        }
        return KeyboardLayout.default
    }

    private func legacyLayout(from defaults: UserDefaults) -> KeyboardLayout? {
        if let values = defaults.stringArray(forKey: "shortcutKeys") {
            return KeyboardLayout(shortcuts: values.map(MathKeyboardShortcut.init(storageValue:)),
                                  categories: KeyboardCategory.allCases,
                                  defaultCategory: .letters,
                                  hapticsEnabled: true,
                                  showsSymbolRow: true,
                                  showsNavigationRow: true).normalized()
        }
        if let values = defaults.stringArray(forKey: "favoriteTemplates") {
            let shortcuts = values.compactMap { value -> MathKeyboardShortcut? in
                guard let template = FormulaTemplate(rawValue: value) else { return nil }
                return .template(template)
            }
            guard !shortcuts.isEmpty else { return nil }
            return KeyboardLayout(shortcuts: shortcuts,
                                  categories: KeyboardCategory.allCases,
                                  defaultCategory: .letters,
                                  hapticsEnabled: true,
                                  showsSymbolRow: true,
                                  showsNavigationRow: true).normalized()
        }
        return nil
    }

    public func save(_ layout: KeyboardLayout) {
        guard let data = try? JSONEncoder().encode(layout.normalized()) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
