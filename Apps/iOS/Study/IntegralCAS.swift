import Foundation
import WebKit

@MainActor
final class IntegralCAS: NSObject, WKNavigationDelegate {
    private var page: CheckedContinuation<Void, Error>?
    private var ready = false
    private var navigation: WKNavigation?
    private var active: UUID?
    private lazy var web: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(IntegralCASAssets(), forURLScheme: "integralcas")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        return view
    }()

    func run(_ input: [String: String]) async throws -> Data {
        try Task.checkCancellation()
        guard active == nil else { throw CocoaError(.userCancelled) }
        let id = UUID()
        active = id
        defer { active = nil }
        return try await withTaskCancellationHandler {
            if !ready {
                try await withCheckedThrowingContinuation { continuation in
                    page = continuation
                    navigation = web.load(URLRequest(url: URL(string: "integralcas://local/index.html")!))
                    if navigation == nil { finishLoading(.failure(URLError(.cannotLoadFromNetwork))) }
                }
            }
            try Task.checkCancellation()
            guard let value = try await web.readerJavaScript("return await IntegralCAS.run(input)",
                                                             arguments: ["input": input], world: .page) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try Task.checkCancellation()
            return try JSONSerialization.data(withJSONObject: value)
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(id) }
        }
    }

    private func cancel(_ id: UUID) {
        guard active == id else { return }
        if page != nil {
            web.stopLoading()
            finishLoading(.failure(CancellationError()))
        }
        if ready { web.evaluateJavaScript("IntegralCAS.cancel()") }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if navigation === self.navigation { finishLoading(.success(())) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if navigation === self.navigation { finishLoading(.failure(error)) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if navigation === self.navigation { finishLoading(.failure(error)) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        ready = false
        finishLoading(.failure(CocoaError(.fileReadUnknown)))
    }

    private func finishLoading(_ result: Result<Void, Error>) {
        guard let page else { return }
        self.page = nil
        navigation = nil
        if case .success = result { ready = true }
        page.resume(with: result)
    }

}

final class IntegralCASAssets: NSObject, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, url.host == "local" else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let isRuntime = url.path.hasPrefix("/runtime/")
        let names = isRuntime ? [
            "pyodide.js", "pyodide.asm.js", "pyodide.asm.wasm", "pyodide-lock.json", "python_stdlib.zip",
            "sympy-1.12-py3-none-any.whl", "mpmath-1.3.0-py3-none-any.whl", "lark-1.2.2-py3-none-any.whl",
        ] : ["index.html", "client.js", "worker.js", "verify.py", "formula.lark"]
        let name = url.lastPathComponent
        guard names.contains(name), url.path == (isRuntime ? "/runtime/" : "/") + name,
              let file = Bundle.main.url(forResource: name, withExtension: nil,
                                         subdirectory: isRuntime ? "IntegralCASRuntime" : "IntegralCAS") else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        do {
            let data = try Data(contentsOf: file, options: .mappedIfSafe)
            let mime: String
            switch url.pathExtension {
            case "html": mime = "text/html"
            case "js": mime = "application/javascript"
            case "wasm": mime = "application/wasm"
            case "py", "lark": mime = "text/plain"
            default: mime = "application/octet-stream"
            }
            guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [
                "Content-Type": mime, "Content-Length": String(data.count), "Access-Control-Allow-Origin": "*",
            ]) else { throw URLError(.badServerResponse) }
            task.didReceive(response)
            task.didReceive(data)
            task.didFinish()
        } catch { task.didFailWithError(error) }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
