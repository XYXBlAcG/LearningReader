import SwiftUI
import Foundation
import LearningCore
import UniformTypeIdentifiers
import WebKit

struct ReaderAppearanceSettingsView: View {
    @AppStorage("readerFontScale") private var fontScale = 1.0
    @AppStorage("readerLineHeight") private var lineHeight = 1.8
    @AppStorage("readerWidth") private var width = 46.0

    var body: some View {
        Form {
            Section("正文") {
                settingRow("字号", value: "\(Int(fontScale * 100))%") {
                    Slider(value: $fontScale, in: 0.8...1.4, step: 0.05)
                }
                settingRow("行距", value: String(format: "%.1f", lineHeight)) {
                    Slider(value: $lineHeight, in: 1.5...2.2, step: 0.1)
                }
                settingRow("正文宽度", value: "\(Int(width)) rem") {
                    Slider(value: $width, in: 32...56, step: 1)
                }
            }
            Section("预览") {
                ReaderAppearancePreview(typography: .init(scale: fontScale, lineHeight: lineHeight, width: width))
                    .frame(height: 350)
                    .listRowInsets(EdgeInsets())
            }
            Section {
                Button("恢复默认") {
                    fontScale = 1
                    lineHeight = 1.8
                    width = 46
                }
            }
        }
        .navigationTitle("阅读外观")
    }

    private func settingRow<Content: View>(_ title: String, value: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                Spacer()
                Text(value).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            content()
        }
    }
}

private struct ReaderAppearancePreview: UIViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme
    let typography: ReaderTypography

    private static let previewURL = URL(string: "mathreader://appearance/reader/index.html")!

    private static let sample = #"""
    # 用导数读懂变化

    对函数 $f(x)=x^2+1$，在 $x=2$ 附近，横坐标稍微变化，函数值也随之变化。导数描述的就是这种变化有多快。

    $$
    f'(x)=\lim_{h\to0}\frac{f(x+h)-f(x)}{h}=2x
    $$

    > 在 $x=2$ 处，切线的斜率为 $4$。

    | 位置 $x$ | 函数值 $f(x)$ | 斜率 $f'(x)$ |
    | --- | --- | --- |
    | $1$ | $2$ | $2$ |
    | $2$ | $5$ | $4$ |
    """#

    func makeCoordinator() -> Coordinator { Coordinator(typography: typography) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(context.coordinator, forURLScheme: "mathreader")
        let arguments = try! String(decoding: JSONEncoder().encode(Self.sample), as: UTF8.self)
        configuration.userContentController.addUserScript(WKUserScript(
            source: "window.READER_APPEARANCE_PREVIEW = " + arguments,
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = context.coordinator
        web.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.load(URLRequest(url: Self.previewURL))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        web.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        if context.coordinator.typography != typography {
            context.coordinator.typography = typography
            if context.coordinator.ready { typography.apply(to: web) }
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKURLSchemeHandler {
        var typography: ReaderTypography
        var ready = false

        init(typography: ReaderTypography) { self.typography = typography }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            typography.apply(to: webView)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(navigationAction.request.url == ReaderAppearancePreview.previewURL ? .allow : .cancel)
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
}
