import SwiftUI
import AppKit
import WebKit
import UniformTypeIdentifiers
import LearningCore
import PracticeCore
import WebContent

// MARK: - Model

struct MacWebSelection: Equatable {
    var text: String
    var prefix: String
    var suffix: String
    var context: String
    var pageURL: String
    var title: String

    var anchor: String { "" }

    var preview: String {
        let compact = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return compact.count > 72 ? String(compact.prefix(72)) + "…" : compact
    }

    var aiText: String {
        text.count > 4_000 ? String(text.prefix(4_000)) + "…" : text
    }
}

struct MacWebImportChoice: Identifiable {
    let draft: HTMLImportDraft
    let entries: [String]
    let name: String
    var id: UUID { draft.id }
}

@MainActor
final class MacWebWorkspace: NSObject, ObservableObject {
    @Published var addressInput = ""
    @Published var addressIssue: String?
    @Published private(set) var source: WebPageSource?
    @Published private(set) var currentURL: URL?
    @Published private(set) var title = ""
    @Published private(set) var isLoading = false
    @Published private(set) var estimatedProgress: Double = 0
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var loadError: String?
    @Published var issue: String?
    @Published private(set) var textSelection: MacWebSelection?
    @Published private(set) var pageText = ""
    @Published private(set) var annotationPath = ""
    @Published private(set) var selectedAnnotationID: UUID?
    @Published private(set) var documents: [HTMLDocument] = []
    @Published private(set) var importing = false
    @Published var importChoice: MacWebImportChoice?
    @Published var removingDocument: HTMLDocument?

    var annotationData: () -> [[String: String]] = { [] }
    var onAnnotation: (([String]) -> Void)?

    private let store: LocalHTMLStore
    private weak var webView: WKWebView?
    private var observations: [NSKeyValueObservation] = []
    private var pendingImport: HTMLImportDraft?

    override init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        store = LocalHTMLStore(directory: support.appendingPathComponent("LocalHTML"))
        super.init()
        do { documents = try store.documents() }
        catch { issue = "无法读取本地网页记录：" + error.localizedDescription }
    }

    // MARK: - Derived state

    var currentDocument: HTMLDocument? {
        guard case .local(let document, _, _) = source else { return nil }
        return document
    }

    var isLocalDocument: Bool { currentDocument != nil }

    var displayTitle: String {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty { return clean }
        return source?.title ?? ""
    }

    var currentLocationText: String {
        switch source {
        case .local(let document, _, _):
            return document.entry
        case .website:
            return currentURL?.absoluteString ?? source?.url.absoluteString ?? ""
        case nil:
            return ""
        }
    }

    // MARK: - Web view lifecycle

    func makeConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        configuration.websiteDataStore = .default()
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: MacWebAnnotationsScript.source,
                                              injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true))
        controller.add(self, name: "webAnnotation")
        controller.add(self, name: "macWebSelection")
        configuration.userContentController = controller
        return configuration
    }

    func attach(_ webView: WKWebView) {
        guard self.webView !== webView else { return }
        self.webView = webView
        webView.navigationDelegate = self
        webView.uiDelegate = self
        observe(webView)
        if let source { loadOnWebView(source) }
    }

    func detach(_ webView: WKWebView) {
        guard self.webView === webView else { return }
        observations.forEach { $0.invalidate() }
        observations = []
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "webAnnotation")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "macWebSelection")
        self.webView = nil
        isLoading = false
        canGoBack = false
        canGoForward = false
    }

    func deactivate() {
        webView?.stopLoading()
        textSelection = nil
        selectedAnnotationID = nil
        isLoading = false
    }

    private func observe(_ webView: WKWebView) {
        observations.forEach { $0.invalidate() }
        observations = [
            webView.observe(\.url, options: [.new]) { [weak self] web, _ in
                Task { @MainActor [weak self] in
                    guard let self, self.webView === web else { return }
                    self.handleURLChange(web.url)
                }
            },
            webView.observe(\.title, options: [.new]) { [weak self] web, _ in
                Task { @MainActor [weak self] in
                    guard let self, self.webView === web else { return }
                    let value = (web.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !value.isEmpty, self.title != value { self.title = value }
                }
            },
            webView.observe(\.isLoading, options: [.new]) { [weak self] web, _ in
                Task { @MainActor [weak self] in
                    guard let self, self.webView === web else { return }
                    if self.isLoading != web.isLoading { self.isLoading = web.isLoading }
                }
            },
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] web, _ in
                Task { @MainActor [weak self] in
                    guard let self, self.webView === web else { return }
                    if self.estimatedProgress != web.estimatedProgress { self.estimatedProgress = web.estimatedProgress }
                }
            },
            webView.observe(\.canGoBack, options: [.new]) { [weak self] web, _ in
                Task { @MainActor [weak self] in
                    guard let self, self.webView === web else { return }
                    if self.canGoBack != web.canGoBack { self.canGoBack = web.canGoBack }
                }
            },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] web, _ in
                Task { @MainActor [weak self] in
                    guard let self, self.webView === web else { return }
                    if self.canGoForward != web.canGoForward { self.canGoForward = web.canGoForward }
                }
            }
        ]
    }

    private func loadOnWebView(_ source: WebPageSource) {
        guard let webView else { return }
        switch source {
        case .local(_, let file, let root):
            webView.loadFileURL(file, allowingReadAccessTo: root.standardizedFileURL.resolvingSymlinksInPath())
        case .website(let url):
            webView.load(URLRequest(url: url))
        }
    }

    // MARK: - Opening pages

    func openAddress() {
        addressIssue = nil
        do {
            let url = try WebAddress.parse(addressInput)
            load(source: .website(url))
        } catch {
            addressIssue = error.localizedDescription
        }
    }

    private func load(source newSource: WebPageSource) {
        source = newSource
        loadError = nil
        textSelection = nil
        selectedAnnotationID = nil
        pageText = ""
        isLoading = true
        estimatedProgress = 0.05
        title = newSource.title
        currentURL = newSource.url
        annotationPath = WebAnnotationPath.stable(for: newSource, url: newSource.url)
        addressIssue = nil
        switch newSource {
        case .website(let url):
            addressInput = url.absoluteString
        case .local:
            addressInput = ""
        }
        if webView != nil { loadOnWebView(newSource) }
    }

    func open(document: HTMLDocument) {
        do {
            let updated = try store.markOpened(document)
            documents = try store.documents()
            let root = store.rootURL(for: updated)
            let file = try store.fileURL(for: updated)
            load(source: .local(updated, file: file, root: root))
        } catch {
            report("打开本地网页失败", error)
        }
    }

    func chooseLocalHTML(folder: Bool) {
        guard !importing else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = !folder
        panel.canChooseDirectories = folder
        panel.allowedContentTypes = folder ? [.folder] : [.html]
        panel.message = folder
            ? "选择包含网页的文件夹。知序会复制一份到本地书库，便于离线阅读与标注。"
            : "选择本地 HTML 文件。知序会复制一份到本地书库，便于离线阅读与标注。"
        panel.prompt = "导入"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importURL(url)
    }

    private func importURL(_ url: URL) {
        guard !importing else { return }
        importing = true
        addressIssue = nil
        let store = self.store
        Task { @MainActor in
            defer { importing = false }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let draft = try await BackgroundWork.run {
                    var result: Result<HTMLImportDraft, Error>?
                    var error: NSError?
                    NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { coordinated in
                        result = Result { try store.prepare(source: coordinated) }
                    }
                    if let error { throw error }
                    guard let result else { throw LocalHTMLError.unavailable }
                    return try result.get()
                }
                if draft.entries.count == 1 {
                    let document = try store.accept(draft, entry: draft.entries[0])
                    documents = try store.documents()
                    open(document: document)
                } else {
                    pendingImport = draft
                    importChoice = MacWebImportChoice(draft: draft, entries: draft.entries,
                                                      name: url.lastPathComponent)
                }
            } catch is CancellationError {
                // The staging directory is removed by prepare's own cleanup.
            } catch {
                report("导入本地 HTML 失败", error)
            }
        }
    }

    func acceptImport(_ choice: MacWebImportChoice, entry: String) {
        guard pendingImport?.id == choice.draft.id else { return }
        pendingImport = nil
        importChoice = nil
        do {
            let document = try store.accept(choice.draft, entry: entry)
            documents = try store.documents()
            open(document: document)
        } catch {
            report("打开导入的网页失败", error)
        }
    }

    func cancelImportChoice() {
        if let draft = pendingImport {
            pendingImport = nil
            try? store.discard(draft)
        }
        importChoice = nil
    }

    func finishImportChoicePresentation() {
        guard pendingImport != nil else { return }
        cancelImportChoice()
    }

    func remove(document: HTMLDocument) {
        do {
            let wasCurrent = currentDocument?.id == document.id
            try store.remove(document)
            documents = try store.documents()
            if wasCurrent {
                webView?.stopLoading()
                source = nil
                currentURL = nil
                title = ""
                textSelection = nil
                selectedAnnotationID = nil
                pageText = ""
                annotationPath = ""
                loadError = nil
                isLoading = false
                estimatedProgress = 0
                canGoBack = false
                canGoForward = false
                addressInput = ""
            }
        } catch {
            report("移除本地网页失败", error)
        }
    }

    func reveal(document: HTMLDocument) {
        guard let file = try? store.fileURL(for: document) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([file])
    }

    // MARK: - Navigation

    func goBack() {
        guard let webView, webView.canGoBack else { return }
        webView.goBack()
    }

    func goForward() {
        guard let webView, webView.canGoForward else { return }
        webView.goForward()
    }

    func reload() {
        guard source != nil else { return }
        if loadError != nil {
            loadError = nil
            isLoading = true
            if let source { loadOnWebView(source) }
        } else {
            webView?.reload()
        }
    }

    // MARK: - Selection & annotations

    func clearSelection() {
        if textSelection != nil { textSelection = nil }
        guard let webView else { return }
        webView.callAsyncJavaScript("window.WebAnnotations?.clearSelection?.()", arguments: [:],
                                    in: nil, in: .page, completionHandler: nil)
    }

    func refreshAnnotations() {
        guard source != nil else { return }
        applyAnnotations()
    }

    private func applyAnnotations() {
        guard let webView, let source else { return }
        let url = webView.url ?? source.url
        let path = WebAnnotationPath.stable(for: source, url: url)
        if annotationPath != path { annotationPath = path }
        let records = annotationData()
        webView.callAsyncJavaScript("return window.WebAnnotations?.apply(records, path) ?? []",
                                    arguments: ["records": records, "path": path],
                                    in: nil, in: .page, completionHandler: nil)
    }

    func focusAnnotation(_ item: CourseAnnotation, completion: @escaping (Bool) -> Void = { _ in }) {
        let path = WebAnnotationPath.normalized(item.source.path)
        guard path == annotationPath, let webView else {
            completion(false)
            return
        }
        let record: [String: Any] = ["quote": item.quote, "prefix": item.prefix, "suffix": item.suffix]
        webView.callAsyncJavaScript("return window.WebAnnotations?.focus?.(record) ?? false",
                                    arguments: ["record": record], in: nil, in: .page) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.webView === webView else {
                    completion(false)
                    return
                }
                var found = false
                if case .success(let value) = result {
                    if let flag = value as? Bool { found = flag }
                    else if let number = value as? NSNumber { found = number.boolValue }
                }
                if found { self.selectedAnnotationID = item.id }
                completion(found)
            }
        }
    }

    private func handleURLChange(_ url: URL?) {
        let previous = annotationPath
        refreshLocation(url)
        if previous != annotationPath {
            if textSelection != nil { textSelection = nil }
            applyAnnotations()
            fetchPageText()
        }
    }

    private func refreshLocation(_ url: URL? = nil) {
        let resolved = url ?? webView?.url ?? source?.url
        if let resolved {
            if currentURL != resolved { currentURL = resolved }
            if let source {
                let next = WebAnnotationPath.stable(for: source, url: resolved)
                if annotationPath != next { annotationPath = next }
            }
        }
        let webTitle = (webView?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !webTitle.isEmpty {
            if title != webTitle { title = webTitle }
        } else if title.isEmpty {
            title = source?.title ?? ""
        }
        let back = webView?.canGoBack ?? false
        let forward = webView?.canGoForward ?? false
        if canGoBack != back { canGoBack = back }
        if canGoForward != forward { canGoForward = forward }
    }

    private func fetchPageText() {
        guard let webView else { return }
        let expected = webView.url
        webView.callAsyncJavaScript("return window.WebAnnotations?.pageText ? window.WebAnnotations.pageText() : (document.body ? document.body.innerText : '')",
                                    arguments: [:], in: nil, in: .page) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.webView === webView, webView.url == expected else { return }
                if case .success(let value) = result, let text = value as? String {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let clipped = trimmed.count > 12_000 ? String(trimmed.prefix(12_000)) + "…" : trimmed
                    if self.pageText != clipped { self.pageText = clipped }
                }
            }
        }
    }

    private func report(_ stage: String, _ error: Error) {
        let failure = error as NSError
        var text = stage + "：" + failure.localizedDescription
        if let path = failure.userInfo[NSFilePathErrorKey] as? String { text += "\n" + path }
        issue = text
    }
}

extension MacWebWorkspace: WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        guard let source else {
            decisionHandler(url.isFileURL ? .cancel : .allow)
            return
        }
        switch source.navigation(to: url) {
        case .allow:
            decisionHandler(.allow)
        case .external:
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
        case .reject:
            issue = "无法打开此链接：" + url.absoluteString
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, navigationAction.request.url != nil {
            webView.load(navigationAction.request)
        }
        return nil
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loadError = nil
        isLoading = true
        if textSelection != nil { textSelection = nil }
        selectedAnnotationID = nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        refreshLocation(webView.url)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loadError = nil
        isLoading = false
        refreshLocation(webView.url)
        applyAnnotations()
        fetchPageText()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleFailure(error, fallbackURL: webView.url)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleFailure(error, fallbackURL: webView.url)
    }

    private func handleFailure(_ error: Error, fallbackURL: URL?) {
        let failure = error as NSError
        if failure.code == NSURLErrorCancelled { return }
        if failure.domain == "WebKitErrorDomain" && failure.code == 102 { return }
        isLoading = false
        let failedURL = failure.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? fallbackURL ?? source?.url
        var text = "网页加载失败\n" + failure.localizedDescription
        if let failedURL, !failedURL.isFileURL, let scheme = failedURL.scheme, scheme.hasPrefix("http") {
            text += "\n" + failedURL.absoluteString
        }
        loadError = text
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        switch message.name {
        case "webAnnotation":
            guard let body = message.body as? [String: Any],
                  let ids = body["ids"] as? [String] else { return }
            onAnnotation?(ids)
        case "macWebSelection":
            guard let body = message.body as? [String: Any],
                  let dict = body["selection"] as? [String: Any],
                  let text = dict["text"] as? String,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                if textSelection != nil { textSelection = nil }
                return
            }
            let next = MacWebSelection(text: text,
                                       prefix: dict["prefix"] as? String ?? "",
                                       suffix: dict["suffix"] as? String ?? "",
                                       context: dict["context"] as? String ?? "",
                                       pageURL: currentURL?.absoluteString ?? "",
                                       title: displayTitle)
            if textSelection != next { textSelection = next }
        default:
            break
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        guard let window = webView.window else { completionHandler(); return }
        let alert = NSAlert()
        alert.messageText = displayTitle.isEmpty ? "网页" : displayTitle
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.beginSheetModal(for: window) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard let window = webView.window else { completionHandler(false); return }
        let alert = NSAlert()
        alert.messageText = displayTitle.isEmpty ? "网页" : displayTitle
        alert.informativeText = message
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")
        alert.beginSheetModal(for: window) { response in
            completionHandler(response == .alertFirstButtonReturn)
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        guard let window = webView.window else { completionHandler(nil); return }
        let alert = NSAlert()
        alert.messageText = displayTitle.isEmpty ? "网页" : displayTitle
        alert.informativeText = prompt
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")
        alert.beginSheetModal(for: window) { response in
            completionHandler(response == .alertFirstButtonReturn ? field.stringValue : nil)
        }
    }
}

// MARK: - Web view

struct MacWebReaderView: NSViewRepresentable {
    let web: MacWebWorkspace

    final class Coordinator {
        let web: MacWebWorkspace
        init(web: MacWebWorkspace) { self.web = web }
    }

    func makeCoordinator() -> Coordinator { Coordinator(web: web) }

    func makeNSView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: web.makeConfiguration())
        view.allowsBackForwardNavigationGestures = true
        view.allowsMagnification = true
        view.underPageBackgroundColor = NSColor(StudyAppearance.macPaper)
        web.attach(view)
        return view
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        coordinator.web.detach(nsView)
    }
}

// MARK: - Sidebar

struct MacWebSidebarView: View {
    @ObservedObject var web: MacWebWorkspace
    @State private var importHovering = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: "globe")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(StudyAppearance.appMuted)
                    TextField("输入网址，回车打开", text: $web.addressInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .onSubmit { web.openAddress() }
                    Button {
                        web.openAddress()
                    } label: {
                        Image(systemName: "arrow.right.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(web.addressInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                             ? StudyAppearance.appMuted.opacity(0.5) : StudyAppearance.appAccent)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(web.addressInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("打开网址")
                    .accessibilityLabel("打开网址")
                }
                .padding(.horizontal, 8)
                .frame(height: 32)
                .background(StudyAppearance.macField, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(StudyAppearance.appSeparator, lineWidth: 1)
                )
                if let issue = web.addressIssue {
                    Text(issue)
                        .font(.system(size: 10))
                        .foregroundStyle(StudyAppearance.dangerText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Menu {
                    Button("导入 HTML 文件…") { web.chooseLocalHTML(folder: false) }
                    Button("导入网页文件夹…") { web.chooseLocalHTML(folder: true) }
                } label: {
                    HStack(spacing: 8) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(StudyAppearance.accentSurface)
                            Image(systemName: "square.and.arrow.down")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(StudyAppearance.accentText)
                        }
                        .frame(width: 20, height: 20)
                        Text("导入本地 HTML")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(StudyAppearance.accentText)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(StudyAppearance.appMuted)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 36)
                    .background(StudyAppearance.appAccentSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(StudyAppearance.appAccentLine, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .disabled(web.importing)
                .help("导入本地 HTML 文件或完整网页文件夹")
                if web.importing {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("正在导入本地网页…")
                            .font(.system(size: 10.5))
                            .foregroundStyle(StudyAppearance.appMuted)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 2)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 10)
            .padding(.bottom, 4)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    sectionLabel("本地网页")
                    if web.documents.isEmpty {
                        Text("导入 HTML 文件或文件夹后，会保存在这里供离线阅读与标注。")
                            .font(.system(size: 10.5))
                            .lineSpacing(2.5)
                            .foregroundStyle(StudyAppearance.appMuted)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                    } else {
                        VStack(spacing: 3) {
                            ForEach(web.documents) { document in
                                MacWebDocumentRow(web: web, document: document)
                            }
                        }
                    }
                    if let source = web.source {
                        sectionLabel("当前页面")
                        currentCard(source)
                    } else {
                        sectionLabel("开始阅读")
                        Text("在上方粘贴网址，或导入本地 HTML。选中网页文字即可高亮、写笔记，或用低推理“语境理解”结合上下文解释。")
                            .font(.system(size: 10.5))
                            .lineSpacing(2.5)
                            .foregroundStyle(StudyAppearance.appMuted)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
            .scrollIndicators(.hidden)

            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                StudyAppearance.macSidebar
            }
        }
        .overlay(alignment: .trailing) {
            Rectangle().fill(StudyAppearance.macHair).frame(width: 1)
        }
        .confirmationDialog("移除这个本地网页？",
                            isPresented: Binding(get: { web.removingDocument != nil },
                                                 set: { if !$0 { web.removingDocument = nil } }),
                            titleVisibility: .visible) {
            Button("移除", role: .destructive) {
                if let document = web.removingDocument {
                    web.removingDocument = nil
                    web.remove(document: document)
                }
            }
            Button("取消", role: .cancel) { web.removingDocument = nil }
        } message: {
            Text("会删除知序保存的网页副本，原始文件不受影响；已有标注仍保留。")
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(StudyAppearance.appMuted)
            .padding(.horizontal, 9)
            .padding(.top, 15)
            .padding(.bottom, 5)
    }

    private func currentCard(_ source: WebPageSource) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: web.isLocalDocument ? "doc.richtext" : "globe")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(StudyAppearance.accentText)
                Text(web.displayTitle.isEmpty ? "网页" : web.displayTitle)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(StudyAppearance.appInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text(web.currentLocationText)
                .font(.system(size: 9.8))
                .foregroundStyle(StudyAppearance.appMuted)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
            HStack(spacing: 5) {
                if web.isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Circle()
                        .fill(StudyAppearance.appAccent)
                        .frame(width: 5, height: 5)
                }
                Text(web.isLoading ? "正在载入…" : (web.isLocalDocument ? "本地副本 · 离线可读" : "网页已载入"))
                    .font(.system(size: 9.8))
                    .foregroundStyle(StudyAppearance.appMuted)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StudyAppearance.macPanelCard.opacity(0.76),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
        )
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if web.isLoading {
                ProgressView().controlSize(.mini)
            } else {
                Circle()
                    .fill(StudyAppearance.appAccent)
                    .frame(width: 6, height: 6)
            }
            Text(footerLabel)
                .font(.system(size: 11))
                .foregroundStyle(StudyAppearance.appMuted)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 11)
        .overlay(alignment: .top) {
            Rectangle().fill(StudyAppearance.macHair).frame(height: 1)
        }
        .accessibilityElement(children: .combine)
    }

    private var footerLabel: String {
        if web.isLoading { return "正在载入网页…" }
        if web.source == nil { return "输入网址或导入本地 HTML" }
        return "标注自动保存在本机"
    }
}

private struct MacWebDocumentRow: View {
    @ObservedObject var web: MacWebWorkspace
    let document: HTMLDocument
    @State private var hovering = false

    private var active: Bool { web.currentDocument?.id == document.id }

    private var location: String {
        let folder = (document.entry as NSString).deletingLastPathComponent
        return folder.isEmpty ? "本地 HTML" : folder
    }

    var body: some View {
        Button {
            web.open(document: document)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "doc.richtext")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(active ? StudyAppearance.accentText : StudyAppearance.appMuted)
                    .frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(document.name)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(active ? StudyAppearance.accentText : StudyAppearance.appInk)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(location)
                        .font(.system(size: 9.8))
                        .foregroundStyle(StudyAppearance.appMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(background, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(active ? StudyAppearance.appAccentLine : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(document.entry)
        .contextMenu {
            Button("在访达中显示") { web.reveal(document: document) }
            Divider()
            Button("移除本地副本", role: .destructive) { web.removingDocument = document }
        }
    }

    private var background: Color {
        if active { return StudyAppearance.appAccentSoft }
        if hovering { return StudyAppearance.appChip }
        return .clear
    }
}

// MARK: - Reader area

struct MacWebReaderArea: View {
    @ObservedObject var web: MacWebWorkspace
    var onExplainSelection: () -> Void = {}
    var onContextualSelection: () -> Void = {}
    var onHighlight: (MacWebSelection) -> Void = { _ in }
    var onAnnotate: (MacWebSelection) -> Void = { _ in }

    var body: some View {
        ZStack {
            StudyAppearance.macCanvas
                .ignoresSafeArea()
            if web.source != nil {
                MacWebReaderView(web: web)
                if let selection = web.textSelection, web.loadError == nil {
                    MacWebSelectionToolbar(web: web, selection: selection,
                                           onHighlight: onHighlight, onAnnotate: onAnnotate,
                                           onExplain: onExplainSelection,
                                           onContextual: onContextualSelection)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, 10)
                        .padding(.horizontal, 14)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                        .zIndex(8)
                }
                if let failure = web.loadError {
                    failureView(failure)
                        .zIndex(9)
                }
                if web.isLoading, web.loadError == nil {
                    VStack {
                        Spacer()
                        ProgressView(value: min(max(web.estimatedProgress, 0.05), 1))
                            .progressViewStyle(.linear)
                            .tint(StudyAppearance.appAccent)
                    }
                    .allowsHitTesting(false)
                    .zIndex(7)
                }
            } else {
                emptyState
            }
        }
        .animation(.easeOut(duration: 0.18), value: web.textSelection != nil)
        .animation(.easeOut(duration: 0.18), value: web.loadError != nil)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("阅读网页并标注", systemImage: "globe")
        } description: {
            Text("输入网址，或导入本地 HTML 文件/文件夹。选中文字即可高亮、写笔记、讲一讲，或按 ⌥⌘T 结合上下文理解。")
        } actions: {
            HStack(spacing: 10) {
                if let recent = web.documents.first {
                    Button("继续阅读「\(recent.name)」") { web.open(document: recent) }
                        .buttonStyle(MacCompactPrimaryButtonStyle())
                }
                Button("导入 HTML 文件…") { web.chooseLocalHTML(folder: false) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func failureView(_ message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
            Text("网页加载失败")
                .font(.headline)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
                .frame(maxWidth: 460)
            HStack(spacing: 10) {
                Button("重试") { web.reload() }
                    .buttonStyle(MacCompactPrimaryButtonStyle())
                if web.canGoBack {
                    Button("返回上一页") { web.goBack() }
                }
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudyAppearance.macPaper)
    }
}

private struct MacWebSelectionToolbar: View {
    @ObservedObject var web: MacWebWorkspace
    let selection: MacWebSelection
    let onHighlight: (MacWebSelection) -> Void
    let onAnnotate: (MacWebSelection) -> Void
    let onExplain: () -> Void
    let onContextual: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "text.quote")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(StudyAppearance.appAccent)
                    .padding(.top, 1)
                Text(selection.preview)
                    .font(.system(size: 11.2, weight: .medium))
                    .foregroundStyle(StudyAppearance.appInkStrong)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text(web.isLocalDocument ? "本地网页" : "网页")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(StudyAppearance.appMuted)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(StudyAppearance.appChip, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                Button {
                    web.clearSelection()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(StudyAppearance.appMuted)
                        .frame(width: 20, height: 20)
                        .background(StudyAppearance.appChip, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("取消选中")
                .accessibilityLabel("取消选中")
            }
            HStack(spacing: 5) {
                MacWebSelectionActionButton(title: "高亮", icon: "highlighter") {
                    onHighlight(selection)
                }
                MacWebSelectionActionButton(title: "笔记…", icon: "square.and.pencil") {
                    onAnnotate(selection)
                }
                Rectangle().fill(StudyAppearance.macHair).frame(width: 1, height: 16)
                    .padding(.horizontal, 1)
                MacWebSelectionActionButton(title: "讲一讲", icon: "sparkles", action: onExplain)
                MacWebSelectionActionButton(title: "语境理解", icon: "magnifyingglass", action: onContextual)
                    .help("用低推理结合上下文解释所选文字（⌥⌘T）")
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: 470, alignment: .leading)
        .background(StudyAppearance.macPanelCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.16), radius: 12, x: 0, y: 4)
    }
}

private struct MacWebSelectionActionButton: View {
    let title: String
    let icon: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.8, weight: .semibold))
            }
            .foregroundStyle(hovering ? StudyAppearance.accentText : StudyAppearance.appInk)
            .padding(.horizontal, 8)
            .frame(height: 25)
            .background(hovering ? StudyAppearance.appAccentSoftStrong : StudyAppearance.appSurface2,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Import picker

struct MacWebImportPickerSheet: View {
    let choice: MacWebImportChoice
    let onChoose: (String) -> Void
    let onCancel: () -> Void
    @State private var selectedEntry: String

    init(choice: MacWebImportChoice, onChoose: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.choice = choice
        self.onChoose = onChoose
        self.onCancel = onCancel
        _selectedEntry = State(initialValue: choice.entries.first ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("选择要打开的网页")
                    .font(.title3.weight(.semibold))
                Text(choice.name)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(choice.entries, id: \.self) { entry in
                        Button {
                            selectedEntry = entry
                        } label: {
                            HStack(spacing: 9) {
                                Image(systemName: entry == selectedEntry ? "largecircle.fill.circle" : "circle")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(entry == selectedEntry ? StudyAppearance.appAccent : StudyAppearance.appMuted)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text((entry as NSString).lastPathComponent)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(StudyAppearance.appInk)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    if entry.contains("/") {
                                        Text(entry)
                                            .font(.system(size: 10))
                                            .foregroundStyle(StudyAppearance.appMuted)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(entry == selectedEntry ? StudyAppearance.appAccentSoft : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            HStack {
                Spacer()
                Button("取消", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("打开") { onChoose(selectedEntry) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(MacCompactPrimaryButtonStyle())
                    .disabled(selectedEntry.isEmpty)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(StudyAppearance.macPaper)
    }
}

// MARK: - Script

private enum MacWebAnnotationsScript {
    static let source = #"""
    (function(root){
     'use strict';
     const normalize=value=>String(value||'').replace(/\s+/g,' ').trim();
     const compact=value=>value.replace(/\s+/g,'');
     const blockTags=new Set(['ADDRESS','ARTICLE','ASIDE','BLOCKQUOTE','DD','DIV','DL','DT','FIELDSET','FIGCAPTION','FIGURE','FOOTER','FORM','H1','H2','H3','H4','H5','H6','HEADER','HR','LI','MAIN','NAV','OL','P','PRE','SECTION','TABLE','TBODY','TD','TFOOT','TH','THEAD','TR','UL']);
     let names=[],clickHandler=null,reportTimer=null,lastReport=null;

     function textMap(){
      const points=[];let text='',lastBlock=null;
      const blockOf=node=>{
       let element=node.parentElement;
       while(element&&element!==document.body){
        if(blockTags.has(element.tagName))return element;
        element=element.parentElement;
       }
       return document.body;
      };
      const walker=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT,{acceptNode(node){
       const parent=node.parentElement;
       if(!parent||parent.closest('script,style,noscript,textarea,input,select,button,[hidden],[aria-hidden="true"]'))return NodeFilter.FILTER_REJECT;
       return node.nodeValue&&node.nodeValue.trim()?NodeFilter.FILTER_ACCEPT:NodeFilter.FILTER_REJECT;
      }});
      while(walker.nextNode()){
       const node=walker.currentNode,block=blockOf(node);
       if(text&&block!==lastBlock&&!text.endsWith(' ')){text+=' ';points.push(null)}
       for(let i=0;i<node.nodeValue.length;i++){
        const ch=node.nodeValue[i];
        if(/\s/.test(ch)){if(!text.endsWith(' ')){text+=' ';points.push({node,offset:i})}}
        else{text+=ch;points.push({node,offset:i})}
       }
       lastBlock=block;
      }
      return {text,points};
     }

     function locate(quote,prefix,suffix){
      quote=normalize(quote);if(!quote)return null;
      const {text,points}=textMap(),candidates=[];prefix=normalize(prefix);suffix=normalize(suffix);
      let offset=text.indexOf(quote);
      while(offset>=0){
       const before=text.slice(0,offset),after=text.slice(offset+quote.length);
       if((!prefix||compact(before).endsWith(compact(prefix)))&&(!suffix||compact(after).startsWith(compact(suffix))))candidates.push(offset);
       offset=text.indexOf(quote,offset+1);
      }
      if(!candidates.length){
       let count=0,first=-1;offset=text.indexOf(quote);
       while(offset>=0){count+=1;first=offset;offset=text.indexOf(quote,offset+1)}
       if(count===1)candidates.push(first);
      }
      if(candidates.length!==1)return null;
      const start=candidates[0],first=points[start],last=points[start+quote.length-1];
      if(!first||!last)return null;
      const range=document.createRange();range.setStart(first.node,first.offset);range.setEnd(last.node,last.offset+1);return range;
     }

     function nearestBlock(node){
      let element=node&&node.nodeType===1?node:(node?node.parentElement:null);
      while(element&&element!==document.body){
       if(blockTags.has(element.tagName))return element;
       element=element.parentElement;
      }
      return document.body;
     }
     function blockText(element){
      return String(element&&element.innerText||'').replace(/\s+/g,' ').trim();
     }
     function surroundingContext(range){
      if(!document.body)return '';
      const start=nearestBlock(range.startContainer)||document.body;
      const end=nearestBlock(range.endContainer)||start;
      const parent=start.parentElement||document.body;
      const siblings=Array.from(parent.children).filter(el=>el.tagName&&!['SCRIPT','STYLE','NOSCRIPT'].includes(el.tagName));
      const index=siblings.indexOf(start);
      const pieces=[];
      if(index>0){const prev=blockText(siblings[index-1]);if(prev)pieces.push(prev.slice(-800));}
      const main=blockText(start).slice(0,1200);if(main)pieces.push(main);
      if(end&&end!==start){const tail=blockText(end).slice(0,800);if(tail&&tail!==main)pieces.push(tail);}
      const endIndex=end?siblings.indexOf(end):index;
      if(endIndex>=0&&endIndex+1<siblings.length){const next=blockText(siblings[endIndex+1]);if(next)pieces.push(next.slice(0,800));}
      return pieces.join('\n').slice(0,2400);
     }
     function prefixSuffix(range){
      const {text,points}=textMap();let prefix='',suffix='';
      for(let i=0;i<points.length;i++){const point=points[i];if(point&&point.node===range.startContainer&&point.offset===range.startOffset){prefix=text.slice(Math.max(0,i-80),i);break}}
      for(let i=points.length-1;i>=0;i--){const point=points[i];if(point&&point.node===range.endContainer&&point.offset===range.endOffset-1){suffix=text.slice(i+1,i+81);break}}
      return {prefix,suffix};
     }

     function pageText(){return document.body?String(document.body.innerText||'').trim():'';}
     function selectionDetail(){
      const selection=document.getSelection();
      if(!selection||!selection.rangeCount||selection.isCollapsed)return null;
      if(!document.body)return null;
      const range=selection.getRangeAt(0);
      if(!document.body.contains(range.startContainer)||!document.body.contains(range.endContainer))return null;
      const active=document.activeElement;
      if(active&&active.matches&&active.matches('input,textarea,select,[contenteditable="true"],[contenteditable=""]'))return null;
      const text=String(selection.toString()||'').trim();
      if(!text)return null;
      const {prefix,suffix}=prefixSuffix(range);
      return {text,prefix,suffix,context:surroundingContext(range)};
     }

     function apply(records,path){
      const list=records||[];
      if(!root.CSS?.highlights||!root.Highlight)return [];
      for(const name of names)root.CSS.highlights.delete(name);names=[];
      const current=String(path||location.href).trim();
      const relevant=list.filter(record=>!record.path||String(record.path).trim()===current);
      const highlights=[];
      for(const record of relevant){
       const range=locate(record.quote,record.prefix,record.suffix);if(!range)continue;
       highlights.push({range,id:record.id,color:/^#[0-9a-f]{6}$/i.test(record.color||'')?record.color:'#FFD166',underline:record.underline==='true'});
      }
      const styles=[];
      for(const item of highlights){
       const name='web-note-'+item.color.slice(1).toLowerCase()+(item.underline?'-line':'');
       if(names.includes(name))continue;names.push(name);
       root.CSS.highlights.set(name,new root.Highlight(...highlights.filter(x=>x.color.toLowerCase()===item.color.toLowerCase()&&x.underline===item.underline).map(x=>x.range)));
       styles.push('::highlight('+name+'){'+(item.underline?'text-decoration:underline dotted '+item.color:'background-color:'+item.color+'66')+';color:inherit}');
      }
      let style=document.getElementById('web-annotation-colors');
      if(!style){style=document.createElement('style');style.id='web-annotation-colors';document.head.append(style)}
      style.textContent=styles.join('\n');
      if(clickHandler)document.removeEventListener('click',clickHandler);
      clickHandler=event=>{
       if(event.target.closest&&event.target.closest('a,button,input,textarea,select'))return;
       let caret=document.caretRangeFromPoint?.(event.clientX,event.clientY);
       if(!caret&&document.caretPositionFromPoint){const position=document.caretPositionFromPoint(event.clientX,event.clientY);if(position){caret=document.createRange();caret.setStart(position.offsetNode,position.offset);caret.collapse(true)}}
       if(!caret)return;
       const found=highlights.filter(x=>x.range.isPointInRange(caret.startContainer,caret.startOffset));
       if(found.length)root.webkit?.messageHandlers?.webAnnotation?.postMessage({type:'webAnnotation',ids:found.map(x=>x.id)});
      };
      document.addEventListener('click',clickHandler);
      return highlights.map(x=>x.id);
     }

     function clearSelection(){
      const selection=root.getSelection?root.getSelection():null;
      if(selection&&selection.removeAllRanges)selection.removeAllRanges();
     }
     function focus(record){
      if(!record)return false;
      const range=locate(record.quote,record.prefix,record.suffix);
      if(!range)return false;
      const node=range.startContainer.nodeType===1?range.startContainer:range.startContainer.parentElement;
      if(node&&node.scrollIntoView)node.scrollIntoView({block:'center',inline:'nearest'});
      if(root.CSS?.highlights&&root.Highlight){
       try{
        root.CSS.highlights.delete('web-note-focus');
        root.CSS.highlights.set('web-note-focus',new root.Highlight(range));
        let style=document.getElementById('web-note-focus-style');
        if(!style){style=document.createElement('style');style.id='web-note-focus-style';document.head.append(style)}
        style.textContent='::highlight(web-note-focus){background-color:rgba(255,205,80,.65);color:inherit}';
        setTimeout(()=>{try{root.CSS.highlights.delete('web-note-focus')}catch(e){}},1800);
       }catch(e){}
      }
      return true;
     }

     function reportSelection(force){
      clearTimeout(reportTimer);
      reportTimer=setTimeout(()=>{
       let detail=null;
       try{detail=selectionDetail()}catch(e){detail=null}
       const signature=detail?[detail.text,detail.prefix,detail.suffix,detail.context].join('\u0001'):'';
       if(!force&&signature===lastReport)return;
       lastReport=signature;
       try{root.webkit?.messageHandlers?.macWebSelection?.postMessage({selection:detail});}catch(e){}
      },120);
     }
     document.addEventListener('mouseup',()=>reportSelection(false),true);
     document.addEventListener('keyup',event=>{
      if(event.key==='Escape'){clearSelection();}
      reportSelection(false);
     },true);
     document.addEventListener('selectionchange',()=>reportSelection(false),true);
     root.WebAnnotations={apply,selectionDetail,clearSelection,pageText,focus,reportSelection};
    })(window);
    """#
}
