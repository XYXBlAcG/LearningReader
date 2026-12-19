import SwiftUI
import WebKit
import UniformTypeIdentifiers
import LearningCore

struct ReaderAppearancePreview: View {
    @Environment(\.colorScheme) private var colorScheme
    let typography: ReaderTypography

    var body: some View {
        ReaderAppearancePreviewRepresentable(typography: typography, isDark: colorScheme == .dark)
    }
}

enum ReaderAppearancePreviewConfiguration {
    static let url = URL(string: "mathreader://appearance/reader/index.html")!

    static let sample = #"""
    # 导数与变化率

    函数 $f(x)=x^2$ 的瞬时变化率是：

    $$
    f'(x)=\lim_{h\to0}\frac{(x+h)^2-x^2}{h}=2x
    $$

    因此 $f'(2)=4$。
    """#
}

final class ReaderAppearancePreviewCoordinator: NSObject, WKNavigationDelegate, WKURLSchemeHandler {
    var typography: ReaderTypography
    var ready = false
    private var pendingTypography: ReaderTypography?
    private var applyWorkItem: DispatchWorkItem?
    private var lastApplyTime: TimeInterval = 0

    init(typography: ReaderTypography) {
        self.typography = typography
    }

    func requestApply(_ next: ReaderTypography, to web: WKWebView) {
        typography = next
        guard ready else { return }
        pendingTypography = next
        guard applyWorkItem == nil else { return }
        let now = Date().timeIntervalSinceReferenceDate
        let delay = max(0, 1.0 / 30.0 - (now - lastApplyTime))
        let work = DispatchWorkItem { [weak self, weak web] in
            guard let self else { return }
            self.applyWorkItem = nil
            guard let web, let pending = self.pendingTypography else { return }
            self.pendingTypography = nil
            self.lastApplyTime = Date().timeIntervalSinceReferenceDate
            pending.apply(to: web)
        }
        applyWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    deinit {
        applyWorkItem?.cancel()
    }

    func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(self, forURLScheme: "mathreader")
        let arguments = String(decoding: try! JSONEncoder().encode(ReaderAppearancePreviewConfiguration.sample), as: UTF8.self)
        configuration.userContentController.addUserScript(WKUserScript(
            source: "window.READER_APPEARANCE_PREVIEW = " + arguments,
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        #if os(macOS)
        configuration.userContentController.addUserScript(WKUserScript(
            source: "window.READER_APPEARANCE_MAC = true;",
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        #endif
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = self
        #if os(iOS)
        web.scrollView.contentInsetAdjustmentBehavior = .never
        #else
        web.setValue(false, forKey: "drawsBackground")
        #endif
        web.load(URLRequest(url: ReaderAppearancePreviewConfiguration.url))
        return web
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        ready = true
        lastApplyTime = Date().timeIntervalSinceReferenceDate
        applyWorkItem?.cancel()
        applyWorkItem = nil
        pendingTypography = nil
        typography.apply(to: webView)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.request.url == ReaderAppearancePreviewConfiguration.url ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        do {
            guard let url = task.request.url, url.host == "appearance", url.path.hasPrefix("/reader/") else {
                throw ReaderError.invalidPath
            }
            let path = String(url.path.dropFirst("/reader/".count))
            guard CoursePath.valid(path) else { throw ReaderError.invalidPath }
            let file = ReaderAssets.reader.appendingPathComponent(path)
            let data = try Data(contentsOf: file)
            let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: nil))
            task.didReceive(data)
            task.didFinish()
        } catch { task.didFailWithError(error) }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

#if os(iOS)
private struct ReaderAppearancePreviewRepresentable: UIViewRepresentable {
    let typography: ReaderTypography
    let isDark: Bool

    func makeCoordinator() -> ReaderAppearancePreviewCoordinator {
        ReaderAppearancePreviewCoordinator(typography: typography)
    }

    func makeUIView(context: Context) -> WKWebView {
        let web = context.coordinator.makeWebView()
        web.overrideUserInterfaceStyle = isDark ? .dark : .light
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        web.overrideUserInterfaceStyle = isDark ? .dark : .light
        if context.coordinator.typography != typography {
            context.coordinator.requestApply(typography, to: web)
        }
    }
}
#else
private struct ReaderAppearancePreviewRepresentable: NSViewRepresentable {
    let typography: ReaderTypography
    let isDark: Bool

    func makeCoordinator() -> ReaderAppearancePreviewCoordinator {
        ReaderAppearancePreviewCoordinator(typography: typography)
    }

    func makeNSView(context: Context) -> WKWebView {
        let web = context.coordinator.makeWebView()
        configure(web)
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        configure(web)
        if context.coordinator.typography != typography {
            context.coordinator.requestApply(typography, to: web)
        }
    }

    private func configure(_ web: WKWebView) {
        let name: NSAppearance.Name = isDark ? .darkAqua : .aqua
        if web.appearance?.name != name {
            web.appearance = NSAppearance(named: name)
            web.underPageBackgroundColor = NSColor(StudyAppearance.macPaper)
        }
    }
}
#endif
