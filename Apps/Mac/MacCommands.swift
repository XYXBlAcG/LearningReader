import SwiftUI

struct MacReaderActions {
    var addCourse: () -> Void = {}
    var search: () -> Void = {}
    var toggleAssistant: () -> Void = {}
    var syncCourse: () -> Void = {}
    var back: () -> Void = {}
    var forward: () -> Void = {}
    var previousDocument: () -> Void = {}
    var nextDocument: () -> Void = {}
    var toggleImmersive: () -> Void = {}
    var toggleFocusParagraph: () -> Void = {}
    var openGlossary: () -> Void = {}
    var openCounterpart: () -> Void = {}
    var toggleOutline: () -> Void = {}
    var contextualSelection: () -> Void = {}
    var annotateSelection: () -> Void = {}
    var highlightSelection: () -> Void = {}
    var adjustFontScale: (Double) -> Void = { _ in }
    var resetTypography: () -> Void = {}
    var openReaderSettings: () -> Void = {}
    var openDocument: () -> Void = {}
    var openPDF: () -> Void = {}
    var openWeb: () -> Void = {}
    var exitPDF: () -> Void = {}
    var togglePDFCapture: () -> Void = {}
    var togglePDFAnnotation: () -> Void = {}
    var canGoBack = false
    var canGoForward = false
    var hasDocument = false
    var outlineOpen = false
    var canSyncCourse = false
    var counterpartTitle = ""
    var isPDFMode = false
    var isWebMode = false
}

struct MacReaderActionsKey: FocusedValueKey {
    typealias Value = MacReaderActions
}

extension FocusedValues {
    var readerActions: MacReaderActions? {
        get { self[MacReaderActionsKey.self] }
        set { self[MacReaderActionsKey.self] = newValue }
    }
}

struct MacReaderCommands: Commands {
    @FocusedValue(\.readerActions) private var actions

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button(actions?.isPDFMode == true ? "打开 PDF…" : (actions?.isWebMode == true ? "打开本地 HTML…" : "添加课程…")) {
                actions?.openDocument()
            }
            .keyboardShortcut("o", modifiers: .command)
            .disabled(actions == nil)
            Divider()
            Button("单文件 PDF 工作台") { actions?.openPDF() }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(actions == nil || actions?.isPDFMode == true)
            Button("网页阅读") { actions?.openWeb() }
                .disabled(actions == nil || actions?.isWebMode == true)
            Button("返回课程阅读") { actions?.exitPDF() }
                .keyboardShortcut("1", modifiers: .command)
                .disabled(actions?.isPDFMode != true && actions?.isWebMode != true)
        }
        CommandMenu("阅读") {
            Button("搜索课程") { actions?.search() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(actions == nil || actions?.isPDFMode == true || actions?.isWebMode == true)
            Button("AI 讲解") { actions?.toggleAssistant() }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(actions == nil)
            Button("截图问 AI") { actions?.togglePDFCapture() }
                .keyboardShortcut("2", modifiers: [.command, .shift])
                .disabled(actions?.isPDFMode != true)
            Button("标注 PDF") { actions?.togglePDFAnnotation() }
                .keyboardShortcut("3", modifiers: [.command, .shift])
                .disabled(actions?.isPDFMode != true)
            Button("同步课程…") { actions?.syncCourse() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(actions?.canSyncCourse != true)
            Divider()
            Button("后退") { actions?.back() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(actions?.canGoBack != true)
            Button("前进") { actions?.forward() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(actions?.canGoForward != true)
            Button("上一篇") { actions?.previousDocument() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(actions?.hasDocument != true)
            Button("下一篇") { actions?.nextDocument() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(actions?.hasDocument != true)
            Divider()
            Button("沉浸阅读") { actions?.toggleImmersive() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(actions?.hasDocument != true)
            Button("专注段落") { actions?.toggleFocusParagraph() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(actions?.hasDocument != true)
            Button("词汇表") { actions?.openGlossary() }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(actions?.hasDocument != true)
            Button(actions?.counterpartTitle.isEmpty == false ? (actions?.counterpartTitle ?? "对应内容") : "对应内容") { actions?.openCounterpart() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(actions?.counterpartTitle.isEmpty != false)
            Toggle("本页目录", isOn: Binding(
                get: { actions?.outlineOpen == true },
                set: { _ in actions?.toggleOutline() }
            ))
            .keyboardShortcut("o", modifiers: [.command, .shift])
            .disabled(actions?.hasDocument != true)
            Divider()
            Button("增大字号") { actions?.adjustFontScale(0.05) }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(actions == nil)
            Button("减小字号") { actions?.adjustFontScale(-0.05) }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(actions == nil)
            Button("恢复默认排版") { actions?.resetTypography() }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(actions == nil)
            Button("阅读设置…") { actions?.openReaderSettings() }
                .disabled(actions == nil)
            Divider()
            Button("语境理解选中文字") { actions?.contextualSelection() }
                .keyboardShortcut("t", modifiers: [.command, .option])
                .disabled(actions == nil)
            Button("高亮选中文字") { actions?.highlightSelection() }
                .keyboardShortcut("h", modifiers: [.command, .shift])
                .disabled(actions == nil)
            Button("为选中文字添加笔记") { actions?.annotateSelection() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(actions == nil)
        }
    }
}
