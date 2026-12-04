import AppKit
import SwiftUI
import Combine
import LearningCore

@main
struct LearningReaderApp {
    static func main() {
        let application = NSApplication.shared
        let delegate = DesktopApplication()
        application.setActivationPolicy(.regular)
        application.delegate = delegate
        application.run()
        withExtendedLifetime(delegate) { }
    }
}

@MainActor
final class DesktopApplication: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = ReaderModel()
    private let reader = ReaderController()
    private let presentation = DesktopPresentation()
    private let agent = DesktopAgentWorkspace()
    private let controls = ReaderToolbar()
    private let history = HistoryPanel()
    private let historyPopover = NSPopover()
    private let logs = LogPanel(frame: .zero)
    private var window: NSWindow!
    private var windowContent: DesktopWindowContent!
    private var subscriptions = Set<AnyCancellable>()
    private var selectedID: String?
    private var lastStatus = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 800), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "知序"
        window.minSize = NSSize(width: 740, height: 500)
        window.setFrameAutosaveName("MathReaderWindow")
        window.toolbarStyle = .unifiedCompact
        window.toolbar = controls.toolbar
        window.delegate = self
        window.isReleasedWhenClosed = false
        let content = NSHostingView(rootView: DesktopContent(model: model, reader: reader, presentation: presentation, agent: agent))
        windowContent = DesktopWindowContent(content: content, logs: logs)
        window.contentView = windowContent
        controls.onAction = { [weak self] command in self?.perform(command) }
        historyPopover.behavior = .transient
        historyPopover.contentViewController = history
        history.onOpen = { [weak self] visit in
            guard !visit.missing else { return }
            self?.presentation.area = .reader
            self?.reader.send("openHistory", payload: ["kind": visit.kind, "path": visit.path])
            self?.historyPopover.close()
        }
        history.onClear = { [weak self] in self?.reader.send("clearHistory") }
        model.objectWillChange.sink { [weak self] in Task { @MainActor in self?.refresh() } }.store(in: &subscriptions)
        reader.$state.sink { [weak self] state in
            guard let self else { return }
            self.history.update(state?.history ?? [])
            self.refreshToolbar(state: state, area: self.presentation.area)
        }.store(in: &subscriptions)
        presentation.$area.sink { [weak self] area in
            guard let self else { return }
            self.refreshToolbar(state: self.reader.state, area: area)
        }.store(in: &subscriptions)
        model.$workflowLog.compactMap { $0 }.sink { [weak self] output in
            self?.logs.append(output, source: "课程工作流")
            self?.windowContent.showsLogs = true
        }.store(in: &subscriptions)
        buildMenus()
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        Task { await model.start(); refresh() }
    }

    private func refresh() {
        if selectedID != model.library.selectedID {
            selectedID = model.library.selectedID
            reader.state = nil
            history.update([])
            historyPopover.close()
        }
        if lastStatus != model.status { logs.append(model.status, source: "课程"); lastStatus = model.status }
        refreshToolbar(state: reader.state, area: presentation.area)
    }

    private func refreshToolbar(state: ReaderWebState?, area: DesktopPresentation.Area) {
        switch area {
        case .overview: window.title = "学习概览"
        case .reader: window.title = state?.title ?? model.selected?.title ?? "课程阅读"
        case .tasks: window.title = "课程任务"
        }
        controls.update(state: state, area: area, hasCourse: model.selected != nil,
                        busy: model.syncing || model.authenticating || model.workflowRunning,
                        workflow: model.selected?.localPath != nil && model.snapshot?.course.manifest.workflow != nil)
    }

    private func perform(_ command: String) {
        switch command {
        case "courses": presentation.panel = .courses
        case "add": presentation.panel = .add
        case "connection": presentation.panel = .account
        case "project":
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = false
            panel.prompt = "打开课程"
            panel.beginSheetModal(for: window) { [weak self] response in
                guard response == .OK, let url = panel.url else { return }
                Task { @MainActor in
                    guard let self else { return }
                    await self.model.previewLocal(url, markdown: !FileManager.default.fileExists(atPath: url.appendingPathComponent("course.json").path), excluding: [])
                    if self.model.draft != nil { self.presentation.panel = .add }
                }
            }
        case "sync": model.sync()
        case "search", "palette": presentation.panel = .palette
        case "sidebar": presentation.showsSidebar.toggle()
        case "overview": presentation.area = .overview
        case "reader": presentation.area = .reader
        case "tasks": presentation.area = .tasks
        case "agent":
            presentation.area = presentation.showTask ? .reader : .tasks
        case "back", "forward", "counterpart", "previous", "next":
            presentation.area = .reader
            reader.send(command)
        case "history":
            if historyPopover.isShown { historyPopover.close(); return }
            let view = windowContent!
            history.update(reader.state?.history ?? [])
            historyPopover.show(relativeTo: NSRect(x: min(220, view.bounds.width / 2), y: view.bounds.maxY, width: 1, height: 1), of: view, preferredEdge: .minY)
        case "logs": windowContent.showsLogs.toggle()
        case "workflow":
            guard !model.workflowRunning, let workflow = model.snapshot?.course.manifest.workflow, model.selected?.localPath != nil else { return }
            let alert = NSAlert()
            alert.messageText = workflow.title
            alert.informativeText = ([workflow.program] + workflow.arguments).joined(separator: " ")
            alert.addButton(withTitle: "运行")
            alert.addButton(withTitle: "取消")
            alert.beginSheetModal(for: window) { [weak self] response in
                if response == .alertFirstButtonReturn { Task { @MainActor in await self?.model.runWorkflow() } }
            }
        default: reader.send(command)
        }
    }

    private func buildMenus() {
        let main = NSMenu()
        let application = NSMenu()
        application.addItem(withTitle: "关于知序", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        application.addItem(.separator())
        application.addItem(withTitle: "隐藏知序", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        application.addItem(withTitle: "退出知序", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem(); appItem.submenu = application; main.addItem(appItem)
        let file = NSMenu(title: "文件")
        for (title, command, key) in [("课程仓库…", "courses", "o"), ("添加课程…", "add", "n"), ("打开本地课程…", "project", ""), ("GitHub 设置…", "connection", ","), ("刷新课程", "sync", "r"), ("运行本地课程工作流…", "workflow", "")] {
            let item = file.addItem(withTitle: title, action: #selector(menuAction(_:)), keyEquivalent: key)
            item.target = self; item.representedObject = command
        }
        let fileItem = NSMenuItem(); fileItem.submenu = file; main.addItem(fileItem)
        let edit = NSMenu(title: "编辑")
        for (title, selector, key) in [("撤销", "undo:", "z"), ("剪切", "cut:", "x"), ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] { edit.addItem(withTitle: title, action: Selector(selector), keyEquivalent: key) }
        let editItem = NSMenuItem(); editItem.submenu = edit; main.addItem(editItem)
        let workspace = NSMenu(title: "工作区")
        for (title, command, key) in [("学习概览", "overview", "1"), ("课程阅读", "reader", "2"), ("课程任务", "tasks", "3")] {
            let item = workspace.addItem(withTitle: title, action: #selector(menuAction(_:)), keyEquivalent: key)
            item.target = self
            item.representedObject = command
        }
        let workspaceItem = NSMenuItem(); workspaceItem.submenu = workspace; main.addItem(workspaceItem)
        let reading = NSMenu(title: "阅读")
        for (title, command, key) in [("搜索课程", "search", "f"), ("快速查找", "palette", "k"), ("切换到 Agent", "agent", ""), ("返回", "back", "["), ("前进", "forward", "]"), ("历史记录", "history", "y"), ("课程目录", "sidebar", ""), ("本页目录", "outline", ""), ("知识关联", "graph", ""), ("课程术语库", "glossary", ""), ("放大正文", "zoomIn", "+"), ("缩小正文", "zoomOut", "-"), ("显示或隐藏日志", "logs", "")] {
            let item = reading.addItem(withTitle: title, action: #selector(menuAction(_:)), keyEquivalent: key)
            item.target = self; item.representedObject = command
        }
        let readingItem = NSMenuItem(); readingItem.submenu = reading; main.addItem(readingItem)
        NSApplication.shared.mainMenu = main
    }

    @objc private func menuAction(_ sender: NSMenuItem) { if let command = sender.representedObject as? String { perform(command) } }

    func applicationDidBecomeActive(_ notification: Notification) { model.sync(automatic: true) }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.workflowRunning else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "课程工作流仍在运行"
        alert.informativeText = "请等待工作流完成后退出。"
        alert.runModal()
        return .terminateCancel
    }
}
