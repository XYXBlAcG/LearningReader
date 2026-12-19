import SwiftUI
import WebKit
import AppKit
import AICore
import LearningCore

private final class MacAnswerWebView: WKWebView {
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        let copy = NSMenuItem(title: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "")
        copy.target = self
        menu.addItem(copy)
        let selectAll = NSMenuItem(title: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "")
        selectAll.target = self
        menu.addItem(selectAll)
    }
}

struct MacAnswerView: NSViewRepresentable {
    let markdown: String
    var turns: [AIChatTurn]?
    var streaming = false

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(
            source: "document.documentElement.classList.add('native-answer-root'); document.body.classList.add('native-host', 'native-desktop', 'native-answer')",
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let web = MacAnswerWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = context.coordinator
        web.underPageBackgroundColor = .clear
        web.loadFileURL(ReaderAssets.reader.appendingPathComponent("ai-answer.html"),
                        allowingReadAccessTo: ReaderAssets.reader)
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        context.coordinator.request(web, markdown: markdown, turns: turns, streaming: streaming)
    }

    static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.cancel()
        web.stopLoading()
        web.navigationDelegate = nil
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        private var ready = false
        private var requested = false
        private var rendering = false
        private var scheduled = false
        private var task: Task<Void, Never>?
        private var pending: (String, [AIChatTurn]?, Bool)?
        private weak var webView: WKWebView?

        func request(_ web: WKWebView, markdown: String, turns: [AIChatTurn]?, streaming: Bool) {
            webView = web
            pending = (markdown, turns, streaming)
            requested = true
            if streaming {
                schedule()
            } else {
                task?.cancel()
                task = nil
                scheduled = false
                render(web)
            }
        }

        func cancel() {
            task?.cancel()
            task = nil
            scheduled = false
            ready = false
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            render(webView)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = navigationAction.request.url,
               ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        private func schedule() {
            guard ready, !rendering, !scheduled, requested else { return }
            scheduled = true
            task = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(110))
                guard let self else { return }
                self.scheduled = false
                self.task = nil
                guard let web = self.webView else { return }
                self.render(web)
            }
        }

        private func render(_ web: WKWebView) {
            guard ready, requested, !rendering, let pending else { return }
            requested = false
            rendering = true
            let messages: Any = pending.1.map { turns in
                turns.enumerated().map { index, turn -> [String: Any] in
                    var text = turn.text
                    if turn.role == .assistant, text.contains("```z") {
                        // Earlier Mac sessions may have requested zhixu-quiz blocks; Mac cannot render them.
                        let parsed = AIQuiz.parse(text, complete: !(pending.2 && index == turns.count - 1))
                        text = parsed.body.isEmpty ? "（此回答包含交互选择题，请在 iPhone 或 iPad 上查看。）" : parsed.body
                    }
                    return ["id": turn.id, "role": turn.role.rawValue, "text": text]
                }
            } ?? NSNull()
            web.callAsyncJavaScript(
                "await window.AIAnswer.update(source, true, 0, '', 'off', streaming, messages, true);",
                arguments: ["source": pending.0, "streaming": pending.2, "messages": messages],
                in: nil, in: .page
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.rendering = false
                    guard self.requested, let web = self.webView else { return }
                    if self.pending?.2 == true { self.schedule() } else { self.render(web) }
                }
            }
        }
    }
}
