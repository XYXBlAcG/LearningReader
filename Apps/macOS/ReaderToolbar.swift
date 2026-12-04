import AppKit
import LearningCore

@MainActor
final class ReaderToolbar: NSObject, NSToolbarDelegate {
    let toolbar = NSToolbar(identifier: "ZhixuWorkspaceToolbar")
    var onAction: ((String) -> Void)?
    private var historyItems: [String: NSToolbarItem] = [:]
    private weak var overflow: NSMenuToolbarItem?
    private var state: ReaderWebState?
    private var area: DesktopPresentation.Area = .overview
    private var project = false
    private var busy = false
    private var workflow = false
    private let actions = [
        "sidebar": (label: "显示或隐藏侧栏", icon: "sidebar.left"),
        "back": (label: "返回", icon: "chevron.left"),
        "forward": (label: "前进", icon: "chevron.right"),
        "search": (label: "快速查找", icon: "magnifyingglass")
    ]

    override init() {
        super.init()
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.init("sidebar"), .init("back"), .init("forward"), .flexibleSpace, .init("search"), .init("more")]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let key = identifier.rawValue
        if key == "more" {
            let item = NSMenuToolbarItem(itemIdentifier: identifier)
            item.label = "更多操作"
            item.toolTip = item.label
            item.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: item.label)
            item.showsIndicator = false
            overflow = item
            updateItems()
            return item
        }
        guard let action = actions[key] else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = action.label
        item.toolTip = key == "search" ? action.label + "（⌘K）" : action.label
        item.image = NSImage(systemSymbolName: action.icon, accessibilityDescription: item.label)
        item.target = self
        item.action = #selector(activateItem(_:))
        item.autovalidates = false
        if key == "back" || key == "forward" { historyItems[key] = item }
        updateItems()
        return item
    }

    func update(state: ReaderWebState?, area: DesktopPresentation.Area, hasCourse: Bool, busy: Bool, workflow: Bool) {
        self.state = state
        self.area = area
        project = hasCourse
        self.busy = busy
        self.workflow = workflow
        updateItems()
    }

    private func updateItems() {
        let reading = area == .reader
        historyItems["back"]?.isEnabled = reading && state?.canBack == true
        historyItems["forward"]?.isEnabled = reading && state?.canForward == true

        let menu = NSMenu()
        menu.autoenablesItems = false
        let available = reading && state?.hasDocument == true
        menu.addItem(menuItem("历史记录", "history", enabled: state?.history.isEmpty == false))
        menu.addItem(menuItem("对应笔记或题目", "counterpart", enabled: available && state?.counterpart.isEmpty == false))
        let pinned = state?.pinned == true
        menu.addItem(menuItem(pinned ? "取消置顶" : "置顶本文", "pin", enabled: available))
        menu.addItem(.separator())

        let readingMenu = NSMenu()
        readingMenu.autoenablesItems = false
        let options = [
            ("本页目录", "outline", state?.outline == true && state?.panel != "graph"),
            ("知识关联", "graph", state?.outline == true && state?.panel == "graph"),
            ("课程术语库", "glossary", false),
            ("三维预览", "previews", state?.previews == true),
            ("沉浸阅读", "immersive", state?.immersive == true),
            ("放大正文（\(Int((state?.zoom ?? 1) * 100))%）", "zoomIn", false),
            ("缩小正文", "zoomOut", false),
            ("上一篇", "previous", false), ("下一篇", "next", false)
        ]
        for (title, command, enabled) in options {
            let item = menuItem(title, command, enabled: available)
            item.state = enabled ? .on : .off
            readingMenu.addItem(item)
        }
        let readingItem = NSMenuItem(title: "阅读设置", action: nil, keyEquivalent: "")
        readingItem.submenu = readingMenu
        readingItem.isEnabled = available
        menu.addItem(readingItem)
        menu.addItem(menuItem(area == .tasks ? "返回课程阅读" : "打开课程任务", "agent"))
        menu.addItem(.separator())
        menu.addItem(menuItem("刷新课程", "sync", enabled: project && !busy))
        menu.addItem(menuItem("课程仓库…", "courses"))
        menu.addItem(menuItem("添加课程…", "add"))
        menu.addItem(menuItem("打开本地课程…", "project"))
        menu.addItem(.separator())
        menu.addItem(menuItem("GitHub 设置…", "connection"))
        menu.addItem(menuItem("运行本地课程工作流…", "workflow", enabled: workflow && !busy))
        menu.addItem(menuItem("显示或隐藏日志", "logs"))
        overflow?.menu = menu
    }

    private func menuItem(_ title: String, _ command: String, enabled: Bool = true) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(activateMenu(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = command
        item.isEnabled = enabled
        return item
    }

    @objc private func activateItem(_ sender: NSToolbarItem) {
        onAction?(sender.itemIdentifier.rawValue)
    }

    @objc private func activateMenu(_ sender: NSMenuItem) {
        if let command = sender.representedObject as? String { onAction?(command) }
    }
}
