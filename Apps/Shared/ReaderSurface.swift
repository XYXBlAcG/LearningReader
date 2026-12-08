import SwiftUI
import WebKit
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
typealias PlatformReaderView = NSViewRepresentable
#else
import UIKit
import AICore
typealias PlatformReaderView = UIViewRepresentable
#endif
import LearningCore

#if os(iOS)
@MainActor
struct ReaderTypography: Equatable {
    let scale: Double
    let lineHeight: Double
    let width: Double

    func apply(to web: WKWebView) {
        web.callAsyncJavaScript("""
          let style = document.getElementById('reader-appearance');
          if (!style) { style = document.createElement('style'); style.id = 'reader-appearance'; document.head.appendChild(style); }
          style.textContent = ':root{--fs:' + size + 'px!important}.prose{max-width:' + width + 'rem!important;line-height:' + spacing + '!important}';
          """, arguments: ["size": 17 * scale, "width": width, "spacing": lineHeight],
          in: nil, in: .page, completionHandler: nil)
    }
}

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

    func reload() {
        ready = false
        webView?.load(URLRequest(url: URL(string: "mathreader://local/reader/index.html")!))
    }
    #if os(macOS)
    var loadedSnapshotID: String?

    func selectionContext() async throws -> (anchor: String, text: String) {
        guard let webView else { return ("", "") }
        let value = try await webView.callAsyncJavaScript("""
          const article = document.getElementById('article');
          const selection = window.getSelection();
          const node = selection?.anchorNode;
          const selected = node && article?.contains(node);
          const headings = Array.from(article?.querySelectorAll('h1[id],h2[id],h3[id],h4[id]') ?? []);
          const heading = selected
            ? headings.findLast(item => item.contains(node) || (item.compareDocumentPosition(node) & Node.DOCUMENT_POSITION_FOLLOWING))
            : headings.findLast(item => item.getBoundingClientRect().top <= 88);
          return { anchor: heading?.id ?? '', text: selected ? String(selection).slice(0, 4000) : '' };
          """, arguments: [:], in: nil, contentWorld: .page)
        let payload = value as? [String: String]
        return (payload?["anchor"] ?? "", payload?["text"] ?? "")
    }
    #endif
    #if os(iOS)
    var annotationData:(()->[[String:String]])?
    var onCheckpointMistake:((CheckpointLocation,String)->Void)?
    var onChoiceRecords:((String,String,Data)->Void)?
    var onChoiceReview:(([String:Any])->Void)?
    var onEmbedFullscreen:((Bool)->Void)?
    var onGlossary:(([String])->Void)?
    var glossaryMode:String = "once"
    var onAnnotationStatus:(([String])->Void)?
    var onAnnotation:(([String])->Void)?
    func refreshAnnotations(){
        webView?.callAsyncJavaScript("window.ReaderSavedAnnotations=records;return window.refreshAnnotations?.() ?? []",arguments:["records":annotationData?() ?? []],in:nil,in:.page){[weak self] result in if case .success(let value)=result,let missing=value as? [String] {self?.onAnnotationStatus?(missing)}}
    }
    func applyAppearance(){
        let defaults=UserDefaults.standard
        let scale=defaults.object(forKey:"readerFontScale") as? Double ?? 1
        let lineHeight=defaults.object(forKey:"readerLineHeight") as? Double ?? 1.8
        let width=defaults.object(forKey:"readerWidth") as? Double ?? 46
        guard let web = webView else { return }
        ReaderTypography(scale: scale, lineHeight: lineHeight, width: width).apply(to: web)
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
    func open(_ target:ReaderDocumentTarget) {
        send("openDocument",payload:["kind":target.kind.rawValue,"path":target.path,"anchor":target.anchor])
    }
}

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
    func updateNSView(_ view: WKWebView, context: Context) { view.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua) }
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
        identity += "window.READER_GLOSSARY_MODE=" + String(decoding: try! JSONEncoder().encode(controller.glossaryMode), as: UTF8.self) + ";"
        #endif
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
            source: "document.body.classList.add('native-host', 'native-desktop')",
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let web = WKWebView(frame: .zero, configuration: configuration)
        #endif
        controller.loadedSourceID = sourceID
        web.navigationDelegate = context.coordinator
        #if os(iOS)
        web.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        web.isOpaque = false
        web.backgroundColor = .systemBackground
        web.scrollView.backgroundColor = .systemBackground
        web.scrollView.contentInsetAdjustmentBehavior = .automatic
        #else
        web.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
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

        init(snapshot: CourseSnapshot, sourceID:String, controller: ReaderController, onError: @escaping (String) -> Void) {
            self.sourceID=sourceID
            self.snapshot = snapshot
            self.controller = controller
            self.onError = onError
        }

        func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
            do {
                guard let url = urlSchemeTask.request.url, url.host == "local" else { throw ReaderError.invalidPath }
                let file = try snapshot.resource(path: URLComponents(url: url, resolvingAgainstBaseURL: false)!.percentEncodedPath)
                let data = try Data(contentsOf: file)
                let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": mime, "Access-Control-Allow-Origin": "*", "Content-Length": String(data.count)])!
                urlSchemeTask.didReceive(response)
                urlSchemeTask.didReceive(data)
                urlSchemeTask.didFinish()
            } catch { urlSchemeTask.didFailWithError(error) }
        }

        func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) { }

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
                      url.scheme == "mathreader", url.host == "local" else { throw ReaderError.invalidPath }
                let file = try snapshot.resource(path: URLComponents(url: url, resolvingAgainstBaseURL: false)!.percentEncodedPath)
                let data = try Data(contentsOf: file)
                let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                replyHandler(["status": 200, "mime": mime, "body": data.base64EncodedString()], nil)
            } catch {
                replyHandler(["status": 404, "mime": "text/plain", "body": ""], nil)
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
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
            if message.webView === controller.webView,message.frameInfo.isMainFrame,message.frameInfo.request.url?.path=="/reader/index.html",message.frameInfo.request.url?.scheme=="mathreader",let body=message.body as? [String:Any],body["type"] as? String=="glossary",let ids=body["ids"] as? [String] {controller.onGlossary?(ids);return}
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
            guard message.webView === controller.webView, message.frameInfo.isMainFrame, message.frameInfo.request.url?.scheme == "mathreader",
                  message.frameInfo.request.url?.host == "local", message.frameInfo.request.url?.path == "/reader/index.html",
                  let body = message.body as? [String: Any], body["type"] as? String == "state",
                  let raw = body["state"], let data = try? JSONSerialization.data(withJSONObject: raw),
                  let state = try? JSONDecoder().decode(ReaderWebState.self, from: data) else { return }
            #if os(macOS)
            if state.hasDocument { controller.loadedSnapshotID = snapshot.id }
            #endif
            controller.state = state
            controller.ready = true
            #if os(iOS)
            controller.refreshAnnotations()
            #endif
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
