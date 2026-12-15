import WebKit
import AICore
import LearningCore

@MainActor
struct AISelectionCommand {
    let action: AISelectionAction
    let requestsComment: Bool
    let reasoning: AIReasoning?
    let compact: Bool
    let load: @MainActor () async throws -> AIMaterial

    init(action: AISelectionAction, requestsComment: Bool = false, reasoning: AIReasoning? = nil,
         compact: Bool = false, load: @escaping @MainActor () async throws -> AIMaterial) {
        self.action = action
        self.requestsComment = requestsComment
        self.reasoning = reasoning
        self.compact = compact
        self.load = load
    }
}

@MainActor
final class ExplainingWebView: HorizontalPagingWebView {
    var onMark:((@escaping @MainActor () async throws -> AIMaterial,Bool)->Void)?
    var onAction: ((AISelectionCommand) -> Void)?
    var onChatQuote: ((String) -> Void)?
    var quoteMenuTitle = "引用追问"
    var actions: [AISelectionAction] = [.explain]
    var courseSelection = false
    private var bootstrapIssue: String?

    override convenience init(frame: CGRect, configuration: WKWebViewConfiguration) {
        self.init(frame: frame, configuration: configuration, installsReaderBridge: true)
    }

    init(frame: CGRect, configuration: WKWebViewConfiguration, installsReaderBridge: Bool) {
        super.init(frame:frame,configuration:configuration)
        guard installsReaderBridge else { return }
        do {
            let source=try String(contentsOf:ReaderAssets.reader.appendingPathComponent("explanation.js"),encoding:.utf8)
            configuration.userContentController.addUserScript(WKUserScript(source:source+"\nwindow.ReaderPageSelection=ReaderExplanation.bindWebpage(document);",injectionTime:.atDocumentEnd,forMainFrameOnly:true,in:.defaultClient))
        } catch { bootstrapIssue=error.localizedDescription }
    }
    required init?(coder:NSCoder) { fatalError("init(coder:) unavailable") }

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with:builder)
        if builder.system == .context, onChatQuote != nil {
            let quote = UIAction(title: quoteMenuTitle, image: UIImage(systemName: "quote.bubble")) { [weak self] _ in
                guard let self else { return }
                callAsyncJavaScript("return window.AIAnswer?.selectedText() ?? null", arguments: [:], in: nil, in: .page) { [weak self] result in
                    if case .success(let raw) = result, let text = raw as? String, !text.isEmpty {
                        self?.onChatQuote?(text)
                    }
                }
            }
            builder.insertChild(UIMenu(options: .displayInline, children: [quote]), atStartOfMenu: .root)
            return
        }
        guard builder.system == .context, onAction != nil else { return }
        if courseSelection {
            callAsyncJavaScript("window.MathReaderBridge?.prepareSelection()",arguments:[:],in:nil,in:.page,completionHandler:nil)
        } else {
            callAsyncJavaScript("window.ReaderPageSelection?.material(); undefined",arguments:[:],in:nil,in:.defaultClient,completionHandler:nil)
            callAsyncJavaScript("window.WebAnnotations?.snapshot(); undefined",arguments:[:],in:nil,in:.page,completionHandler:nil)
        }
        let expectedURL=url
        func actionItem(_ action: AISelectionAction, title: String, requestsComment: Bool) -> UIAction {
            UIAction(title: title,
                     image: UIImage(systemName: requestsComment ? "text.bubble" : "sparkles")) { [weak self] _ in
                guard let self else { return }
                self.onAction?(AISelectionCommand(action: action, requestsComment: requestsComment, compact: true) { [weak self] in
                    guard let self else { throw AISelectionError.documentChanged }
                    return try await self.selectedMaterial(expectedURL: expectedURL)
                })
            }
        }
        let items = actions.filter(\.enabled).flatMap { action -> [UIAction] in
            if action.id == AISelectionAction.explainID {
                return [actionItem(action, title: action.title, requestsComment: false),
                        actionItem(action, title: "带附言讲一讲", requestsComment: true)]
            }
            if let tier = action.hintTier, tier.requestsComment {
                return [actionItem(action, title: action.title + "…", requestsComment: true)]
            }
            return [actionItem(action, title: action.title, requestsComment: false)]
        }
        let configuredTiers = Set(actions.compactMap(\.hintTier))
        let hintItems = AIHintTier.allCases.filter { !configuredTiers.contains($0) }.map { tier in
            actionItem(tier.action, title: tier.title, requestsComment: tier.requestsComment)
        }
        var menuItems:[UIMenuElement]=[]
        if onMark != nil {
            for (title,note) in [("添加笔记",true),("高亮",false)] {
                menuItems.append(UIAction(title:title,image:UIImage(systemName:note ? "note.text":"highlighter")){[weak self] _ in
                    guard let self else {return}
                    self.onMark?({[weak self] in guard let self else {throw AISelectionError.documentChanged};return try await self.selectedMaterial(expectedURL:expectedURL)},note)
                })
            }
        }
        menuItems.append(contentsOf:items)
        if !hintItems.isEmpty {
            menuItems.append(UIMenu(title: "分级提示", image: UIImage(systemName: "lightbulb"),
                                    children: hintItems))
        }
        if !menuItems.isEmpty { builder.insertChild(UIMenu(options:.displayInline,children:menuItems),atStartOfMenu:.root) }
    }

    private func selectedMaterial(expectedURL:URL?) async throws -> AIMaterial {
        guard window != nil, url == expectedURL else { throw AISelectionError.documentChanged }
        if let bootstrapIssue, !courseSelection { throw AIError.generation("加载选区脚本："+bootstrapIssue) }
        var raw:Any?
        var world:WKContentWorld = .page
        if courseSelection {
            raw = try await readerJavaScript("if(!window.MathReaderBridge) throw new Error('阅读器桥接未就绪'); return await window.MathReaderBridge.prepareMaterial(window.MathReaderBridge.material())",world:.page)
        } else {
            raw = try await readerJavaScript("return window.WebAnnotations?.material() ?? null",world:.page)
            if raw == nil || raw is NSNull {
                world = .defaultClient
                raw = try await readerJavaScript("if(!window.ReaderPageSelection) throw new Error('选区脚本未就绪'); return window.ReaderPageSelection.material()",world:world)
            }
        }
        try Task.checkCancellation()
        guard let raw, !(raw is NSNull) else { throw AISelectionError.noSelection }
        guard let data=raw as? [String:String], let documentID=data["identity"], let document=data["document"], let text=data["text"], !text.isEmpty else { throw AISelectionError.invalidPayload }
        let check = courseSelection ? "return window.MathReaderBridge?.identity() || ''" : "return document.location.href"
        let identity=try await readerJavaScript(check,world:world)
        guard window != nil, url == expectedURL, identity as? String == documentID else { throw AISelectionError.documentChanged }
        let source=StudySource(courseID:data["courseID"] ?? "",kind:data["kind"] ?? "web",path:data["path"] ?? expectedURL?.absoluteString ?? "",anchor:data["anchor"] ?? "",fingerprint:StudySource.hash(document))
        var material=AIMaterial(title:data["title"] ?? "阅读内容",text:text,document:document,question:data["question"],source:source)
        material.selectionPrefix=data["prefix"] ?? "";material.selectionSuffix=data["suffix"] ?? ""
        return material
    }
}
