import SwiftUI
import WebKit
import UniformTypeIdentifiers
import LearningCore

struct DesktopAgentPreview: NSViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme
    let markdown: String
    private static let entry = URL(string: "agentpreview://local/reader/index.html")!

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(context.coordinator, forURLScheme: "agentpreview")
        let controller = configuration.userContentController
        let source = (try? JSONEncoder().encode(markdown)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
        controller.addUserScript(.init(source: "window.READER_APPEARANCE_PREVIEW = " + source,
                                       injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.load(.init(url: Self.entry))
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        view.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKURLSchemeHandler {
        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            do {
                guard let url = task.request.url, url.host == "local", url.path.hasPrefix("/reader/") else {
                    throw ReaderError.invalidPath
                }
                let path = String(url.path.dropFirst("/reader/".count))
                let file = try CoursePath.file(path, in: ReaderAssets.reader)
                let data = try Data(contentsOf: file)
                let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: nil))
                task.didReceive(data)
                task.didFinish()
            } catch {
                task.didFailWithError(error)
            }
        }

        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(action.request.url == DesktopAgentPreview.entry ? .allow : .cancel)
        }
    }
}
