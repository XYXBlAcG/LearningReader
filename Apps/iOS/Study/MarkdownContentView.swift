import SwiftUI
import WebKit
import LearningCore

struct MarkdownScrollTarget:Equatable {
    let id=UUID()
    let title:String
}

struct MarkdownContentView: UIViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.courseGlossary) private var glossary
    let markdown: String
    var followsOutput=false
    var initialPosition:Double=0
    var onPosition:((Double)->Void)?
    var onHeight:((Double)->Void)?
    var onPresentTerm:(([String])->Void)?
    var onIssue:(String?)->Void = {_ in }
    var onLink:((URL)->Void)?
    var linkBase:String?
    var scrollHeading:MarkdownScrollTarget?
    func makeCoordinator() -> Coordinator { Coordinator(followsOutput:followsOutput,initialPosition:initialPosition,onPosition:onPosition,glossary:followsOutput ? nil : glossary) }
    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(context.coordinator,name:"studyPosition")
        configuration.userContentController.add(context.coordinator,name:"studyTerm")
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = context.coordinator
        context.coordinator.onHeight=onHeight
        context.coordinator.onPresentTerm=onPresentTerm
        web.scrollView.isScrollEnabled=onHeight==nil
        context.coordinator.onIssue = onIssue
        web.isOpaque = true
        web.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        web.backgroundColor = .systemBackground
        web.scrollView.backgroundColor = .systemBackground
        web.scrollView.contentInsetAdjustmentBehavior = .never
        context.coordinator.onLink=onLink
        context.coordinator.linkBase=linkBase
        context.coordinator.markdown = markdown
        web.loadFileURL(ReaderAssets.reader.appendingPathComponent("ai-answer.html"), allowingReadAccessTo: ReaderAssets.reader)
        return web
    }
    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.scrollHeading=scrollHeading
        context.coordinator.scroll(web)
        web.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        context.coordinator.onHeight=onHeight
        context.coordinator.onPresentTerm=onPresentTerm
        context.coordinator.onIssue = onIssue
        context.coordinator.onLink=onLink
        context.coordinator.linkBase=linkBase
        guard context.coordinator.markdown != markdown else { return }
        context.coordinator.markdown = markdown
        if context.coordinator.ready { context.coordinator.render(web) }
    }
    static func dismantleUIView(_ web:WKWebView,coordinator:Coordinator) {
        web.callAsyncJavaScript("return window.scrollY",arguments:[:],in:nil,in:.page){result in if case .success(let raw)=result,let value=raw as? Double {coordinator.onPosition?(value)} }
        web.stopLoading();web.navigationDelegate=nil
        web.configuration.userContentController.removeScriptMessageHandler(forName:"studyPosition")
        web.configuration.userContentController.removeScriptMessageHandler(forName:"studyTerm")
    }
    final class Coordinator:NSObject,WKNavigationDelegate,WKScriptMessageHandler {
        let followsOutput:Bool
        let initialPosition:Double
        let onPosition:((Double)->Void)?
        let glossary:CourseGlossaryContext?
        init(followsOutput:Bool,initialPosition:Double,onPosition:((Double)->Void)?,glossary:CourseGlossaryContext?) {self.followsOutput=followsOutput;self.initialPosition=initialPosition;self.onPosition=onPosition;self.glossary=glossary}
        func userContentController(_ controller:WKUserContentController,didReceive message:WKScriptMessage) {
            guard message.frameInfo.isMainFrame,message.frameInfo.request.url?.lastPathComponent=="ai-answer.html" else {return}
            if message.name == "studyTerm",let ids=message.body as? [String] {onPresentTerm?(ids);return}
            if message.name == "studyPosition",let value=message.body as? Double { onPosition?(value) }
        }
        var onLink:((URL)->Void)?
        var linkBase:String?
        var scrollHeading:MarkdownScrollTarget?
        var appliedHeading:UUID?
        func scroll(_ web:WKWebView){
            guard ready,let scrollHeading,scrollHeading.id != appliedHeading else{return}
            appliedHeading=scrollHeading.id
            web.callAsyncJavaScript("Array.from(document.querySelectorAll('h1,h2,h3,h4,p')).find(e=>e.textContent.trim()===heading || e.querySelector('strong')?.textContent.trim()===heading)?.scrollIntoView()",arguments:["heading":scrollHeading.title],in:nil,in:.page){_ in}
        }
        var markdown = ""
        var ready = false
        var onHeight:((Double)->Void)?
        var onPresentTerm:(([String])->Void)?
        var onIssue: ((String?) -> Void)?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { ready = true; render(webView) }
        func render(_ web: WKWebView) {
            web.callAsyncJavaScript("await window.AIAnswer.update(source,follow,position,glossary,mode)", arguments: ["source":markdown,"follow":followsOutput,"position":initialPosition,"glossary":glossary?.json ?? "","mode":glossary?.mode ?? "off"], in: nil, in: .page) { [weak self] result in
                switch result {
                case .success:
                    self?.scroll(web)
                    if self?.linkBase != nil {web.callAsyncJavaScript("document.querySelectorAll('#article a[href]').forEach(a=>{const href=a.getAttribute('href');if(!/^[a-z][a-z0-9+.-]*:/i.test(href))a.setAttribute('href','zhixu-tool-link:'+encodeURIComponent(href));})",arguments:[:],in:nil,in:.page){_ in}}
                    self?.onIssue?(nil)
                    if self?.onHeight != nil {web.callAsyncJavaScript("return document.getElementById('article').getBoundingClientRect().height+32",arguments:[:],in:nil,in:.page){result in if case .success(let value)=result,let height=value as? Double {self?.onHeight?(height)}}}
                case .failure(let error): self?.onIssue?("回答排版失败：" + error.localizedDescription)
                }
            }
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { onIssue?("无法载入回答页面：" + error.localizedDescription) }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
            if navigationAction.navigationType == .linkActivated {
                if url.scheme=="zhixu-tool-link"{onLink?(url)}
                if ["https", "http"].contains(url.scheme ?? "") { UIApplication.shared.open(url) }
                decisionHandler(.cancel)
            } else { decisionHandler(url.isFileURL ? .allow : .cancel) }
        }
    }
}
