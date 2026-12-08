import WebKit
import AICore
import LearningCore

@MainActor
struct AISelectionCommand {
    let action: AISelectionAction
    let requestsComment: Bool
    let load: @MainActor () async throws -> AIMaterial

    init(action: AISelectionAction, requestsComment: Bool = false, load: @escaping @MainActor () async throws -> AIMaterial) {
        self.action = action
        self.requestsComment = requestsComment
        self.load = load
    }
}

@MainActor
final class ExplainingWebView: HorizontalPagingWebView {
    var onMark:((@escaping @MainActor () async throws -> AIMaterial,Bool)->Void)?
    var onAction: ((AISelectionCommand) -> Void)?
    var onChatQuote: ((String) -> Void)?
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
            let quote = UIAction(title: "引用追问", image: UIImage(systemName: "quote.bubble")) { [weak self] _ in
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
        let items = actions.filter(\.enabled).flatMap { action in
            let variants = action.id == AISelectionAction.explainID ? [false, true] : [false]
            return variants.map { comment in
                UIAction(title: comment ? "带附言讲一讲" : action.title,
                         image: UIImage(systemName: comment ? "text.bubble" : "sparkles")) { [weak self] _ in
                    guard let self else { return }
                    self.onAction?(AISelectionCommand(action: action, requestsComment: comment) { [weak self] in
                        guard let self else { throw AISelectionError.documentChanged }
                        return try await self.selectedMaterial(expectedURL: expectedURL)
                    })
                }
            }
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
