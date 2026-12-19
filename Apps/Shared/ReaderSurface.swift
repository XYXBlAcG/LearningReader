import SwiftUI
import WebKit
import UniformTypeIdentifiers
import AICore
#if os(macOS)
import AppKit
typealias PlatformReaderView = NSViewRepresentable
#else
import UIKit
typealias PlatformReaderView = UIViewRepresentable
#endif
import LearningCore

@MainActor
struct ReaderTypography: Equatable {
    static let fontScaleRange: ClosedRange<Double> = 0.8...1.4
    static let lineHeightRange: ClosedRange<Double> = 1.5...2.2
    static let widthRange: ClosedRange<Double> = 24...60
    static let macWidthRange: ClosedRange<Double> = 24...42
    static let defaults = ReaderTypography(scale: 1, lineHeight: 1.8, width: 46)
    static let macDefaults = ReaderTypography(scale: 1, lineHeight: 1.9, width: 30)
    static var platformDefaults: ReaderTypography {
        #if os(macOS)
        macDefaults
        #else
        defaults
        #endif
    }

    static func widthTitle(_ width: Double) -> String {
        let name: String
        switch width {
        case ..<41: name = "较窄"
        case 41..<51: name = "适中"
        default: name = "较宽"
        }
        return "\(name) \(Int(width.rounded())) rem"
    }

    let scale: Double
    let lineHeight: Double
    let width: Double

    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }

    var normalized: ReaderTypography {
        ReaderTypography(
            scale: Self.clamp(scale, to: Self.fontScaleRange),
            lineHeight: Self.clamp(lineHeight, to: Self.lineHeightRange),
            width: Self.clamp(width, to: Self.widthRange)
        )
    }

    func apply(to web: WKWebView) {
        let values = normalized
        web.callAsyncJavaScript("""
          let style = document.getElementById('reader-appearance');
          if (!style) { style = document.createElement('style'); style.id = 'reader-appearance'; document.head.appendChild(style); }
          const next = ':root{--font-scale:' + scale + '}.prose{max-width:' + width + 'rem;line-height:' + spacing + '}';
          if (style.textContent !== next) style.textContent = next;
          if (window.__readerAppliedScale !== scale) {
            window.__readerAppliedScale = scale;
            window.dispatchEvent(new Event('reader-typography'));
          }
          """, arguments: ["scale": values.scale, "width": values.width, "spacing": values.lineHeight],
          in: nil, in: .page, completionHandler: nil)
    }
}

@MainActor
enum ReaderTypographySettings {
    static let fontScaleKey = "readerFontScale"
    static let lineHeightKey = "readerLineHeight"
    static let widthKey = "readerWidth"
    static let didChangeNotification = Notification.Name("readerTypographyDidChange")

    static func load(from defaults: UserDefaults = .standard) -> ReaderTypography {
        ReaderTypography(
            scale: defaults.object(forKey: fontScaleKey) as? Double ?? ReaderTypography.platformDefaults.scale,
            lineHeight: defaults.object(forKey: lineHeightKey) as? Double ?? ReaderTypography.platformDefaults.lineHeight,
            width: defaults.object(forKey: widthKey) as? Double ?? ReaderTypography.platformDefaults.width
        ).normalized
    }

    static func save(_ typography: ReaderTypography, to defaults: UserDefaults = .standard) {
        let values = typography.normalized
        defaults.set(values.scale, forKey: fontScaleKey)
        defaults.set(values.lineHeight, forKey: lineHeightKey)
        defaults.set(values.width, forKey: widthKey)
    }

    static func postDidChange() {
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }
}

#if os(iOS)
enum ReaderQuestionAction: String {
    case comparison, assessment, questionActions
}

struct ReaderAssessmentQuery: Decodable {
    let id: String
    let label: String
    let request: String
    let anchor: String
}
#endif

@MainActor
final class ReaderController: ObservableObject {
    @Published var state: ReaderWebState?
    @Published fileprivate(set) var ready = false
    weak var webView: WKWebView?
    var loadedSourceID:String?
    var pendingOpen:(String,ReaderDocumentTarget)?
    #if os(macOS)
    let readingProgress = ReadingProgressStore()
    #endif

    func reload() {
        ready = false
        webView?.load(URLRequest(url: URL(string: "mathreader://local/reader/index.html")!))
    }
    #if os(macOS)
    var loadedSnapshotID: String?
    var onExplainSelection:(()->Void)?
    var onContextualSelection:(()->Void)?
    var onAnnotateSelection:(()->Void)?
    var onHighlightSelection:(()->Void)?
    var onSearch:(()->Void)?
    var typography = ReaderTypography.platformDefaults

    func reloadTypography() {
        typography = ReaderTypographySettings.load()
        guard let webView else { return }
        typography.apply(to: webView)
    }

    func reset() {
        state = nil
        ready = false
        pendingOpen = nil
        loadedSnapshotID = nil
        #if os(macOS)
        readingProgress.reset()
        #endif
    }

    func selectionContext() async throws -> (anchor: String, text: String) {
        let detail = try await selectionDetail()
        return (detail.anchor, detail.text)
    }

    func selectionDetail() async throws -> (anchor:String, text:String, prefix:String, suffix:String, context:String) {
        guard let webView else { throw AISelectionError.bridgeUnavailable }
        let value = try await webView.callAsyncJavaScript(
            "return window.MathReaderBridge?.selectionDetail?.() ?? null",
            arguments: [:], in: nil, contentWorld: .page)
        guard let payload = value as? [String: String] else {
            return ("", "", "", "", "")
        }
        return (payload["anchor"] ?? "", payload["text"] ?? "", payload["prefix"] ?? "", payload["suffix"] ?? "", payload["context"] ?? "")
    }

    func articleText() async throws -> String {
        guard let webView else { throw AISelectionError.bridgeUnavailable }
        let value = try await webView.callAsyncJavaScript(
            "return document.getElementById('article')?.innerText ?? ''",
            arguments: [:], in: nil, contentWorld: .page)
        return value as? String ?? ""
    }
    #endif

    var annotationData:(()->[[String:String]])?
    var onAnnotationStatus:(([String])->Void)?
    var onAnnotation:(([String])->Void)?
    var onGlossary:(([String])->Void)?
    var onVocabulary:(([String])->Void)?
    func refreshAnnotations(){
        webView?.callAsyncJavaScript("window.ReaderSavedAnnotations=records;return window.refreshAnnotations?.() ?? []",arguments:["records":annotationData?() ?? []],in:nil,in:.page){[weak self] result in if case .success(let value)=result,let missing=value as? [String] {self?.onAnnotationStatus?(missing)}}
    }
    var glossaryMode:String = "once"
    #if os(iOS)
    var onCheckpointMistake:((CheckpointLocation,String)->Void)?
    var onChoiceRecords:((String,String,Data)->Void)?
    var onChoiceReview:(([String:Any])->Void)?
    var onEmbedFullscreen:((Bool)->Void)?
    func applyAppearance(){
        guard let web = webView else { return }
        ReaderTypographySettings.load().apply(to: web)
        let defaults = UserDefaults.standard
        web.callAsyncJavaScript("""
          window.READER_SHOW_QUESTION_TOOLS = showTools;
          document.querySelectorAll('.question-tools').forEach(button => button.hidden = !showTools);
          """, arguments: ["showTools": defaults.bool(forKey: "showQuestionTools")], in: nil, in: .page, completionHandler: nil)
    }
    var onToolbox:((String,Int)->Void)?
    var onLegacyPins: ((String, [String]) -> Void)?
    var onPinToggle: ((String, String) -> Void)?
    var onAssessmentStates: ((String, String, [ReaderAssessmentQuery]) -> [String: String])?
    func refreshPinnedKeys(_ keys: [String]) {
        webView?.callAsyncJavaScript("window.setNativePinnedFiles?.(keys)", arguments: ["keys": keys], in: nil, in: .page, completionHandler: nil)
    }
    func refreshAssessmentStates() {
        webView?.evaluateJavaScript("void window.refreshAssessmentStates?.()")
    }
    var onReference:(([StudyQuestion],String,String,ReaderQuestionAction)->Void)?
    var onMark:((@escaping @MainActor () async throws -> AIMaterial,Bool)->Void)?
    var onSelection: ((AISelectionCommand) -> Void)?
    var selectionActions: [AISelectionAction] = [.explain] {
        didSet { (webView as? ExplainingWebView)?.actions=selectionActions }
    }
    #endif

    func refreshViewport() {
        #if os(iOS)
        applyAppearance()
        guard let web = webView else { return }
        web.setNeedsLayout()
        web.layoutIfNeeded()
        web.evaluateJavaScript("window.dispatchEvent(new Event('resize'));void document.body.offsetHeight;")
        #endif
    }

    func send(_ command: String, payload: [String: String] = [:]) {
        webView?.callAsyncJavaScript("window.MathReaderBridge?.dispatch(command, payload)", arguments: ["command": command, "payload": payload], in: nil, in: .page, completionHandler: nil)
    }

    func search() {
        if state?.sidebar != true { send("sidebar") }
        webView?.evaluateJavaScript("document.getElementById('searchInput').focus()")
    }
    func open(_ target:ReaderDocumentTarget, completion: ((Bool)->Void)? = nil) {
        let payload = ["kind":target.kind.rawValue,"path":target.path,"anchor":target.anchor]
        guard let completion else {
            webView?.callAsyncJavaScript("window.MathReaderBridge?.dispatch(command, payload)", arguments: ["command": "openDocument", "payload": payload], in: nil, in: .page, completionHandler: nil)
            return
        }
        guard let webView else { completion(false); return }
        webView.callAsyncJavaScript("return await window.MathReaderBridge?.dispatch(command, payload)",
                                    arguments: ["command": "openDocument", "payload": payload], in: nil, in: .page) { result in
            Task { @MainActor in
                switch result {
                case .success(let value): completion(value as? Bool ?? false)
                case .failure: completion(false)
                }
            }
        }
    }
}

#if os(macOS)
@MainActor
final class ReadingProgressStore: ObservableObject {
    @Published private(set) var progress: Double?
    private var path = ""

    func update(value: Double, path: String) {
        let clamped = min(1, max(0, value))
        let changedDocument = self.path != path
        self.path = path
        if changedDocument || progress != clamped { progress = clamped }
    }

    func reset() {
        path = ""
        if progress != nil { progress = nil }
    }

    func reset(except path: String) {
        guard self.path != path else { return }
        reset()
    }
}

@MainActor
final class MacReaderWebView: WKWebView {
    weak var controller: ReaderController?
    var hasSelection = false
    var contextLink: String?
    var contextEditable = false
    var contextEditableSelected = false

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        // 旧版 AppKit 外壳没有接入这些动作，保留 WebKit 默认菜单。
        let customized = controller?.onExplainSelection != nil
            || controller?.onContextualSelection != nil
            || controller?.onAnnotateSelection != nil
            || controller?.onHighlightSelection != nil
            || controller?.onSearch != nil
        guard customized else { return }
        menu.removeAllItems()
        menu.autoenablesItems = false
        if contextEditable {
            menu.addItem(responderItem("剪切", #selector(NSText.cut(_:)), key: "x", enabled: contextEditableSelected))
            menu.addItem(responderItem("拷贝", #selector(NSText.copy(_:)), key: "c", enabled: contextEditableSelected))
            menu.addItem(responderItem("粘贴", #selector(NSText.paste(_:)), key: "v",
                                       enabled: NSPasteboard.general.availableType(from: [.string]) != nil))
            menu.addItem(responderItem("全选", #selector(NSText.selectAll(_:)), key: "a", enabled: true))
            return
        }
        if hasSelection {
            if controller?.onContextualSelection != nil {
                menu.addItem(item("语境理解（⌥⌘T）", #selector(contextualSelection)))
            }
            if controller?.onExplainSelection != nil {
                menu.addItem(item("讲一讲", #selector(explainSelection)))
            }
            if controller?.onAnnotateSelection != nil {
                menu.addItem(item("添加笔记…", #selector(annotateSelection)))
            }
            if controller?.onHighlightSelection != nil {
                menu.addItem(item("高亮", #selector(highlightSelection)))
            }
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            menu.addItem(responderItem("拷贝", #selector(NSText.copy(_:)), key: "c", enabled: true))
        }
        if let link = contextLink, let url = URL(string: link),
           ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            menu.addItem(item("打开链接", #selector(openContextLink)))
            menu.addItem(item("拷贝链接", #selector(copyContextLink)))
        }
        if menu.items.isEmpty && controller?.onSearch != nil {
            if controller?.state?.canBack == true {
                menu.addItem(item("后退", #selector(readerBack)))
            }
            if controller?.state?.canForward == true {
                menu.addItem(item("前进", #selector(readerForward)))
            }
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            menu.addItem(item("搜索课程…", #selector(focusSearch)))
        }
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func responderItem(_ title: String, _ action: Selector, key: String, enabled: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = .command
        item.target = self
        item.isEnabled = enabled
        return item
    }

    @objc private func contextualSelection() { controller?.onContextualSelection?() }
    @objc private func explainSelection() { controller?.onExplainSelection?() }
    @objc private func annotateSelection() { controller?.onAnnotateSelection?() }
    @objc private func highlightSelection() { controller?.onHighlightSelection?() }
    @objc private func focusSearch() { controller?.onSearch?() }
    @objc private func readerBack() { controller?.send("back") }
    @objc private func readerForward() { controller?.send("forward") }

    @objc private func openContextLink() {
        guard let link = contextLink, let url = URL(string: link),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func copyContextLink() {
        guard let link = contextLink, !link.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link, forType: .string)
    }
}
#endif

struct ReaderSurface: PlatformReaderView {
    @Environment(\.colorScheme) private var colorScheme
    let snapshot: CourseSnapshot
    let sourceID: String
    let legacy: Bool
    let legacyState: [String: String]
    @ObservedObject var controller: ReaderController
    let onError: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(snapshot: snapshot, sourceID:sourceID, controller: controller, onError: onError) }

    #if os(macOS)
    func makeNSView(context: Context) -> WKWebView { makeWebView(context: context) }
    func updateNSView(_ view: WKWebView, context: Context) {
        let name: NSAppearance.Name = colorScheme == .dark ? .darkAqua : .aqua
        if view.appearance?.name != name {
            view.appearance = NSAppearance(named: name)
            view.underPageBackgroundColor = NSColor(StudyAppearance.macPaper)
        }
    }
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) { dismantle(view) }
    #else
    func makeUIView(context: Context) -> WKWebView { makeWebView(context: context) }
    func updateUIView(_ view: WKWebView, context: Context) { view.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light }
    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) { dismantle(view) }
    #endif

    func makeWebView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(context.coordinator, forURLScheme: "mathreader")
        configuration.userContentController.add(context.coordinator, name: "mathReader")
        configuration.userContentController.addScriptMessageHandler(context.coordinator, contentWorld: .page, name: "readerResource")
        configuration.userContentController.addScriptMessageHandler(context.coordinator, contentWorld: .page, name: "readerCheckpoint")
        if let source = try? ReaderAssets.nativeFetch {
            configuration.userContentController.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        var identity = "window.READER_SOURCE_ID=" + String(decoding: try! JSONEncoder().encode(sourceID), as: UTF8.self) + ";window.READER_LEGACY=" + (legacy ? "true" : "false") + ";"
        #if os(iOS)
        identity += "window.READER_QUESTION_ICONS="+QuestionActionIcon.browserJSON+";"
        identity += "window.READER_SHOW_QUESTION_TOOLS="+(UserDefaults.standard.bool(forKey:"showQuestionTools") ? "true":"false")+";"
        #endif
        identity += "window.READER_GLOSSARY_MODE=" + String(decoding: try! JSONEncoder().encode(controller.glossaryMode), as: UTF8.self) + ";"
        let seed = "window.READER_LEGACY_STATE=" + String(decoding: try! JSONEncoder().encode(legacy ? legacyState : [:]), as: UTF8.self) + ";"
        configuration.userContentController.addUserScript(WKUserScript(source: identity + seed, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        #if os(iOS)
        configuration.userContentController.addScriptMessageHandler(context.coordinator, contentWorld: .page, name: "readerAssessments")
        configuration.userContentController.addUserScript(WKUserScript(source:"document.body.classList.add('native-reader')",injectionTime:.atDocumentEnd,forMainFrameOnly:true))
        let web = ExplainingWebView(frame: .zero, configuration: configuration)
        web.courseSelection = true
        web.onMark={ [weak controller] load,note in controller?.onMark?(load,note)}
        web.actions=controller.selectionActions
        web.onAction = { [weak controller] command in
            guard let handler=controller?.onSelection else { onError("阅读器操作尚未准备就绪，请重试。"); return }
            handler(command)
        }
        configuration.userContentController.addUserScript(WKUserScript(source:"window.READER_NATIVE_PANELS=true;",injectionTime:.atDocumentStart,forMainFrameOnly:true))
        #else
        configuration.userContentController.addUserScript(WKUserScript(
            source: "window.READER_NATIVE_TERM_PANELS=true;",
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        configuration.userContentController.addUserScript(WKUserScript(
            source: "document.body.classList.add('native-host', 'native-desktop', 'native-panels')",
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        configuration.userContentController.addUserScript(WKUserScript(
            source: """
            (function(){
              document.addEventListener('contextmenu', function(event){
                const target = event.target;
                const anchor = target && target.closest ? target.closest('a[href]') : null;
                const article = document.getElementById('article');
                const selection = window.getSelection();
                const range = selection && !selection.isCollapsed && selection.rangeCount ? selection.getRangeAt(0) : null;
                const selected = !!(range && article && article.contains(range.commonAncestorContainer));
                const field = target && target.closest ? target.closest('input,textarea,[contenteditable=""],[contenteditable="true"]') : null;
                let editableSelected = false;
                if (field) {
                  if (field.selectionStart !== undefined && field.selectionEnd !== undefined) {
                    editableSelected = field.selectionStart !== field.selectionEnd;
                  } else {
                    editableSelected = !!(selection && !selection.isCollapsed && field.contains(selection.anchorNode));
                  }
                }
                window.webkit?.messageHandlers?.mathReader?.postMessage({
                  type:'context',
                  link: anchor ? anchor.href : '',
                  selected: selected,
                  editable: !!field,
                  editableSelected: editableSelected
                });
              }, true);
            })();
            """, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let web = MacReaderWebView(frame: .zero, configuration: configuration)
        web.controller = controller
        #endif
        controller.loadedSourceID = sourceID
        web.navigationDelegate = context.coordinator
        #if os(iOS)
        web.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        web.isOpaque = true
        web.backgroundColor = .systemBackground
        web.scrollView.backgroundColor = .systemBackground
        web.scrollView.contentInsetAdjustmentBehavior = .automatic
        #else
        web.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        web.underPageBackgroundColor = NSColor(StudyAppearance.macPaper)
        #endif
        web.allowsBackForwardNavigationGestures = false
        controller.webView = web
        controller.ready = false
        web.load(URLRequest(url: URL(string: "mathreader://local/reader/index.html")!))
        return web
    }

    static func dismantle(_ view: WKWebView) {
        view.stopLoading()
        view.navigationDelegate = nil
        view.configuration.userContentController.removeScriptMessageHandler(forName: "mathReader")
        view.configuration.userContentController.removeScriptMessageHandler(forName: "readerResource", contentWorld: .page)
        view.configuration.userContentController.removeScriptMessageHandler(forName: "readerCheckpoint", contentWorld: .page)
        #if os(iOS)
        view.configuration.userContentController.removeScriptMessageHandler(forName: "readerAssessments", contentWorld: .page)
        #endif
    }

    final class Coordinator: NSObject, WKURLSchemeHandler, WKNavigationDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply {
        let snapshot: CourseSnapshot
        let sourceID:String
        let controller: ReaderController
        let onError: (String) -> Void
        var checkpointService:CheckpointService?
        private var activeSchemeTasks = Set<ObjectIdentifier>()

        init(snapshot: CourseSnapshot, sourceID:String, controller: ReaderController, onError: @escaping (String) -> Void) {
            self.sourceID=sourceID
            self.snapshot = snapshot
            self.controller = controller
            self.onError = onError
        }

        func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
            guard let url = urlSchemeTask.request.url, url.host == "local",
                  let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath else {
                urlSchemeTask.didFailWithError(ReaderError.invalidPath)
                return
            }
            let identifier = ObjectIdentifier(urlSchemeTask as AnyObject)
            activeSchemeTasks.insert(identifier)
            let snapshot = self.snapshot
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let result: Result<(Data, String), Error>
                do {
                    let file = try snapshot.resource(path: path)
                    let data = try Data(contentsOf: file, options: .mappedIfSafe)
                    let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                    result = .success((data, mime))
                } catch {
                    result = .failure(error)
                }
                DispatchQueue.main.async {
                    guard let self, self.activeSchemeTasks.remove(identifier) != nil else { return }
                    switch result {
                    case .success(let (data, mime)):
                        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": mime, "Access-Control-Allow-Origin": "*", "Content-Length": String(data.count)])!
                        urlSchemeTask.didReceive(response)
                        urlSchemeTask.didReceive(data)
                        urlSchemeTask.didFinish()
                    case .failure(let error):
                        urlSchemeTask.didFailWithError(error)
                    }
                }
            }
        }

        func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
            activeSchemeTasks.remove(ObjectIdentifier(urlSchemeTask as AnyObject))
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
            #if os(iOS)
            if message.name == "readerAssessments" {
                guard message.webView === controller.webView, message.frameInfo.isMainFrame,
                      message.frameInfo.request.url?.scheme == "mathreader", message.frameInfo.request.url?.host == "local",
                      message.frameInfo.request.url?.path == "/reader/index.html",
                      let body = message.body as? [String: Any], let path = body["path"] as? String,
                      snapshot.course.documents.contains(where: { $0.kind == .exercise && $0.path == path }),
                      let raw = body["questions"], let data = try? JSONSerialization.data(withJSONObject: raw),
                      let questions = try? JSONDecoder().decode([ReaderAssessmentQuery].self, from: data) else {
                    replyHandler([String: String](), nil)
                    return
                }
                replyHandler(controller.onAssessmentStates?(sourceID, path, questions) ?? [:], nil)
                return
            }
            #endif
            if message.name=="readerCheckpoint" {checkpoint(message,reply:replyHandler);return}
            do {
                guard message.webView === controller.webView, message.frameInfo.isMainFrame, message.frameInfo.request.url?.scheme == "mathreader", message.frameInfo.request.url?.host == "local", message.frameInfo.request.url?.path == "/reader/index.html",
                      let body = message.body as? [String: String], let raw = body["url"], let url = URL(string: raw),
                      url.scheme == "mathreader", url.host == "local",
                      let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath else { throw ReaderError.invalidPath }
                let snapshot = self.snapshot
                DispatchQueue.global(qos: .userInitiated).async {
                    let payload: [String: Any]
                    do {
                        let file = try snapshot.resource(path: path)
                        let data = try Data(contentsOf: file, options: .mappedIfSafe)
                        let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                        payload = ["status": 200, "mime": mime, "body": data.base64EncodedString()]
                    } catch {
                        payload = ["status": 404, "mime": "text/plain", "body": ""]
                    }
                    DispatchQueue.main.async { replyHandler(payload, nil) }
                }
            } catch {
                replyHandler(["status": 404, "mime": "text/plain", "body": ""], nil)
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.webView === controller.webView, message.frameInfo.isMainFrame,
               message.frameInfo.request.url?.scheme == "mathreader", message.frameInfo.request.url?.host == "local",
               message.frameInfo.request.url?.path == "/reader/index.html",
               let body = message.body as? [String: Any], let type = body["type"] as? String,
               type == "glossary" || type == "vocabulary", let ids = body["ids"] as? [String] {
                if type == "glossary" { controller.onGlossary?(ids) } else { controller.onVocabulary?(ids) }
                return
            }
            #if os(iOS)
            if message.webView === controller.webView, message.frameInfo.isMainFrame,
               message.frameInfo.request.url?.scheme == "mathreader", message.frameInfo.request.url?.host == "local",
               message.frameInfo.request.url?.path == "/reader/index.html", let body = message.body as? [String: Any] {
                if body["type"] as? String == "legacyPins", let keys = body["keys"] as? [String] {
                    controller.onLegacyPins?(sourceID, keys)
                    return
                }
                if body["type"] as? String == "togglePin", let kind = body["kind"] as? String, let path = body["path"] as? String,
                   snapshot.course.documents.contains(where: { $0.kind.rawValue == kind && $0.path == path }) {
                    controller.onPinToggle?(sourceID, kind + ":" + path)
                    return
                }
                if body["type"] as? String == "choiceRecords", let path = body["path"] as? String,
                   snapshot.course.documents.contains(where: { $0.kind == .exercise && $0.path == path }),
                   let raw = body["records"], let data = try? JSONSerialization.data(withJSONObject: raw) {
                    controller.onChoiceRecords?(sourceID, path, data)
                    return
                }
                if body["type"] as? String == "choiceReview" {
                    controller.onChoiceReview?(body)
                    return
                }
                if body["type"] as? String == "embedFullscreen", let active = body["active"] as? Bool {
                    controller.onEmbedFullscreen?(active)
                    return
                }
            }
            if message.webView === controller.webView,message.frameInfo.isMainFrame,message.frameInfo.request.url?.scheme=="mathreader",message.frameInfo.request.url?.host=="local",let body=message.body as? [String:Any],body["type"] as? String=="toolbox",let number=body["number"] as? Int,number>0,let path=controller.state?.path {controller.onToolbox?(path,number);return}
            if message.webView === controller.webView,message.frameInfo.isMainFrame,message.frameInfo.request.url?.scheme=="mathreader",message.frameInfo.request.url?.host=="local",let body=message.body as? [String:Any],body["type"] as? String=="annotation",let ids=body["ids"] as? [String] {controller.onAnnotation?(ids);return}
            if message.webView === controller.webView,message.frameInfo.isMainFrame,
               message.frameInfo.request.url?.scheme=="mathreader",message.frameInfo.request.url?.host=="local",
               let body=message.body as? [String:Any],body["type"] as? String=="study" {
                do {
                    var questions=try JSONDecoder().decode([StudyQuestion].self,from:JSONSerialization.data(withJSONObject:body["questions"] ?? []))
                    for index in questions.indices {
                        questions[index].source=StudySource(courseID:"",kind:controller.state?.documentKind ?? "exercise",path:controller.state?.path ?? "",anchor:questions[index].anchor,fingerprint:StudySource.hash(body["document"] as? String ?? ""))
                        let questionNumber=questions[index].number
                        questions[index].source?.questionNumber=questionNumber
                    }
                    controller.onReference?(questions,body["document"] as? String ?? "",body["selectedID"] as? String ?? "",ReaderQuestionAction(rawValue:body["action"] as? String ?? "") ?? .comparison)
                } catch { onError(error.localizedDescription) }
                return
            }
            #endif
            #if os(macOS)
            if message.webView === controller.webView, message.frameInfo.isMainFrame,
               message.frameInfo.request.url?.scheme == "mathreader", message.frameInfo.request.url?.host == "local",
               let body = message.body as? [String: Any], body["type"] as? String == "readingProgress",
               let value = (body["value"] as? NSNumber)?.doubleValue {
                controller.readingProgress.update(value: value, path: body["path"] as? String ?? "")
                return
            }
            if message.webView === controller.webView, message.frameInfo.isMainFrame,
               message.frameInfo.request.url?.scheme == "mathreader", message.frameInfo.request.url?.host == "local",
               let body = message.body as? [String: Any], body["type"] as? String == "context" {
                let web = message.webView as? MacReaderWebView
                web?.contextLink = body["link"] as? String ?? ""
                web?.hasSelection = body["selected"] as? Bool ?? false
                web?.contextEditable = body["editable"] as? Bool ?? false
                web?.contextEditableSelected = body["editableSelected"] as? Bool ?? false
                return
            }
            if message.webView === controller.webView, message.frameInfo.isMainFrame,
               message.frameInfo.request.url?.scheme == "mathreader", message.frameInfo.request.url?.host == "local",
               let body = message.body as? [String: Any], body["type"] as? String == "annotation",
               let ids = body["ids"] as? [String] {
                controller.onAnnotation?(ids)
                return
            }
            #endif
            guard message.webView === controller.webView, message.frameInfo.isMainFrame, message.frameInfo.request.url?.scheme == "mathreader",
                  message.frameInfo.request.url?.host == "local", message.frameInfo.request.url?.path == "/reader/index.html",
                  let body = message.body as? [String: Any], body["type"] as? String == "state",
                  let raw = body["state"], let data = try? JSONSerialization.data(withJSONObject: raw),
                  let state = try? JSONDecoder().decode(ReaderWebState.self, from: data) else { return }
            #if os(macOS)
            if state.hasDocument { controller.loadedSnapshotID = snapshot.id }
            #endif
            if controller.state != state {
                let documentChanged = controller.state?.path != state.path
                    || controller.state?.documentKind != state.documentKind
                    || controller.state?.hasDocument != state.hasDocument
                controller.state = state
                if documentChanged {
                    controller.refreshAnnotations()
                    #if os(macOS)
                    controller.readingProgress.reset(except: state.path)
                    #endif
                }
            }
            if !controller.ready && state.hasDocument { controller.ready = true }
            #if os(iOS)
            if let pending=controller.pendingOpen,pending.0==sourceID,state.hasDocument {
                controller.pendingOpen=nil;controller.open(pending.1)
            }
            #else
            if let pending = controller.pendingOpen, pending.0 == sourceID, state.hasDocument,
               snapshot.course.documents.contains(where: { $0.path == pending.1.path && $0.kind == pending.1.kind }) {
                controller.pendingOpen = nil
                controller.open(pending.1)
            }
            #endif
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard webView === controller.webView else { return }
            webView.evaluateJavaScript("window.MathReaderBridge?.connect()")
            #if os(iOS)
            controller.applyAppearance()
            #else
            controller.reloadTypography()
            #endif
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            guard webView === controller.webView else { return }
            if (error as NSError).code != NSURLErrorCancelled { onError(error.localizedDescription) }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
            if url.scheme == "mathreader", url.host == "local" {
                if navigationAction.targetFrame?.isMainFrame != false && url.path != "/reader/index.html" {
                    decisionHandler(.cancel)
                    onError("此文件不能作为独立课程页面打开。请通过正文预览阅读资源；Notebook 和代码文件需要在开发环境中运行。")
                } else { decisionHandler(.allow) }
                return
            }
            if ["https", "http"].contains(url.scheme ?? ""), navigationAction.targetFrame?.isMainFrame != false {
                #if os(macOS)
                NSWorkspace.shared.open(url)
                #else
                UIApplication.shared.open(url)
                #endif
            }
            decisionHandler(.cancel)
        }
    }
}
