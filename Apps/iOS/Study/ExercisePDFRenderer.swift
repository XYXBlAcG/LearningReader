import UIKit
import WebKit
import PDFKit
import LearningCore
import AICore
import PracticeCore

struct AnswerCardEntry:Codable {
    let label:String
    let options:[String]
    let multiple:Bool
    var kind:String?=nil
    var lines:Int?=nil
    var points:Int?=nil
    var section:String?=nil
    var hint:String?=nil
    init(label:String,options:[String],multiple:Bool=false,kind:String?=nil,lines:Int?=nil,points:Int?=nil,section:String?=nil,hint:String?=nil) {
        self.label=label
        self.options=options
        self.multiple=multiple
        self.kind=kind
        self.lines=lines
        self.points=points
        self.section=section
        self.hint=hint
    }
}

struct ExerciseQuestion:Codable,Identifiable {
    let id:String
    let label:String
    let display:String
    let section:String?
    let hasAnswer:Bool?
}

struct ExercisePaper:Codable {
    let title:String
    let html:String
    let questionCount:Int
    let warnings:[String]
    let choices:[AnswerCardEntry]?
    let questions:[ExerciseQuestion]?
    let answerCard:[AnswerCardEntry]?
    var choiceCount:Int {choices?.count ?? 0}
    init(title:String,html:String,questionCount:Int,warnings:[String],choices:[AnswerCardEntry]?=nil,questions:[ExerciseQuestion]?=nil,answerCard:[AnswerCardEntry]?=nil) {
        self.title=title
        self.html=html
        self.questionCount=questionCount
        self.warnings=warnings
        self.choices=choices
        self.questions=questions
        self.answerCard=answerCard
    }
    func withAnswerCard(_ entries:[AnswerCardEntry]?) -> ExercisePaper {
        ExercisePaper(title:title,html:html,questionCount:questionCount,warnings:warnings,choices:choices,questions:questions,answerCard:entries)
    }
}

struct ExercisePrintStyle {
    var tex=false
    var fontSize=11.0
    var marginMM=15.0
    var answerFontSize=9.0
    var answerMarginMM=12.0
    var answerColumns=2
    var answerPagesPerSheet=1
    var blankPageWhenOdd=false
    var answerSheet=false
    var theme="latex"
    var sectionBreaks=false
    var inset:CGFloat {CGFloat(min(35,max(8,marginMM))*72/25.4)}
    var answerInset:CGFloat {CGFloat(min(35,max(8,answerMarginMM))*72/25.4)}
}

@MainActor
final class ExercisePDFRenderer:NSObject,WKNavigationDelegate {
    let web:WKWebView
    private var loading:CheckedContinuation<Void,Error>?
    override init() {
        let configuration=WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        web=WKWebView(frame:CGRect(origin:.zero,size:ExercisePageRenderer.contentSize),configuration:configuration)
        super.init()
        web.navigationDelegate=self
        web.isOpaque=true
        web.backgroundColor = .white
        web.scrollView.contentInsetAdjustmentBehavior = .never
    }

    func export(_ paper:ExercisePaper,header:Bool=true,footer:Bool=true,style:ExercisePrintStyle=ExercisePrintStyle()) async throws -> Data {
        guard let questions = try await renderSection(.questions, paper: paper, header: header, footer: footer, inset: style.inset, fontSize: style.fontSize, columns: 1, tex: style.tex, theme: style.theme, sectionBreaks: style.sectionBreaks) else {
            throw ReaderError.course("试卷没有可打印的题目。")
        }
        try Task.checkCancellation()
        guard let output=PDFDocument(data:questions),output.pageCount>0 else {throw ReaderError.course("试卷没有可打印的页面。")}
        let hasAnswers = try await web.readerJavaScript("return ReaderPaperHasAnswers", world: .page) as? Bool == true
        if style.answerSheet, let choices=paper.answerCard ?? paper.choices, !choices.isEmpty,
           let sheet = try await answerSheet(items: choices, title: paper.title),
           sheet.questionCount > 0,
           let rendered = try await renderSection(.questions, paper: sheet, header: header, footer: footer, inset: style.inset,
                                                  fontSize: style.fontSize, columns: 1, tex: style.tex, theme: style.theme, sectionBreaks: style.sectionBreaks),
           let sheetDocument = PDFDocument(data: rendered) {
            try Task.checkCancellation()
            for index in 0..<sheetDocument.pageCount {
                if let page = sheetDocument.page(at: index) { output.insert(page, at: output.pageCount) }
            }
        }
        if hasAnswers, let answers = try await renderSection(.answers, paper: paper, header: header, footer: footer, inset: style.answerInset, fontSize: style.answerFontSize, columns: style.answerColumns, tex: style.tex, theme: style.theme, sectionBreaks: style.sectionBreaks) {
            try Task.checkCancellation()
            if let answerDocument=PDFDocument(data:answers),answerDocument.pageCount>0 {
                if style.blankPageWhenOdd && output.pageCount % 2 == 1 {
                    if let blank=blankPage() { output.insert(blank,at:output.pageCount) }
                }
                let imposed=impose(answerDocument,pagesPerSheet:style.answerPagesPerSheet)
                for index in 0..<imposed.pageCount {
                    if let page=imposed.page(at:index) { output.insert(page,at:output.pageCount) }
                }
            }
        }
        guard let data=output.dataRepresentation() else {throw ReaderError.course("PDF 页面生成失败。")}
        return data
    }

    func questions(in source: String) async throws -> [StudyQuestion] {
        if web.url == nil { try await loadPage() }
        let result = try await web.readerJavaScript(#"""
            const article = document.createElement('div');
            article.innerHTML = ReaderMarkdown.render(source, ReaderExerciseCopy.formatSubquestions);
            return ReaderStudyQuestions.build(article,{includeUnanswered:true}).filter(item=>{
                const body = document.createElement('div');
                body.innerHTML = ReaderMarkdown.render(item.question+'\n\n'+item.answer);
                return !body.querySelector('img,video,iframe,audio');
            });
            """#, arguments: ["source": source], world: .page)
        guard let result else { throw ReaderError.invalidIndex }
        return try JSONDecoder().decode([StudyQuestion].self, from: JSONSerialization.data(withJSONObject: result))
    }

    func answerSheet(items:[AnswerCardEntry], title: String) async throws -> ExercisePaper? {
        try await loadPage()
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(items))
        let result = try await web.readerJavaScript("return ReaderPaper.answerSheet(title,items)",
                                                    arguments: ["title": title, "items": encoded], world: .page)
        guard let result else { return nil }
        return try JSONDecoder().decode(ExercisePaper.self, from: JSONSerialization.data(withJSONObject: result))
    }

    func compose(_ questions: [WeeklyPracticeQuestion], title: String, answers: Bool) async throws -> ExercisePaper {
        try await loadPage()
        let items = questions.map { ["question": $0.questionWithOptions, "answer": $0.answerWithCorrect] }
        let result = try await web.readerJavaScript("return ReaderPaper.compose(items,title,answers)",
                                                   arguments: ["items": items, "title": title, "answers": answers], world: .page)
        guard let result else { throw ReaderError.invalidIndex }
        return try JSONDecoder().decode(ExercisePaper.self, from: JSONSerialization.data(withJSONObject: result))
    }

    func compose(title: String, sections: [PrintBlock], answers: [PrintBlock] = []) async throws -> ExercisePaper {
        try await loadPage()
        let payload = try JSONSerialization.jsonObject(with: JSONEncoder().encode(sections))
        let solutions = try JSONSerialization.jsonObject(with: JSONEncoder().encode(answers))
        let result = try await web.readerJavaScript("return ReaderPaper.composeSections(title,blocks,solutions)",
            arguments: ["title": title, "blocks": payload, "solutions": solutions], world: .page)
        guard let result else { throw ReaderError.invalidIndex }
        return try JSONDecoder().decode(ExercisePaper.self, from: JSONSerialization.data(withJSONObject: result))
    }

    private func loadPage() async throws {
        try await withCheckedThrowingContinuation { continuation in
            loading = continuation
            web.loadFileURL(ReaderAssets.reader.appendingPathComponent("exercise-paper.html"), allowingReadAccessTo: ReaderAssets.reader)
        }
        try Task.checkCancellation()
    }

    private enum Section: String { case questions, answers }

    private func renderSection(_ section: Section, paper: ExercisePaper, header: Bool, footer: Bool, inset: CGFloat, fontSize: Double, columns: Int, tex: Bool, theme: String, sectionBreaks: Bool) async throws -> Data? {
        let columns = min(2, max(1, columns))
        let bands = (header ? ExercisePageRenderer.bandHeight : 0) + (footer ? ExercisePageRenderer.bandHeight : 0)
        let gap: CGFloat = 8 * 72 / 25.4
        let width = (ExercisePageRenderer.pageSize.width - 2 * inset - CGFloat(columns - 1) * gap) / CGFloat(columns)
        let height = ExercisePageRenderer.pageSize.height - 2 * inset - bands
        web.frame.size = CGSize(width: width, height: height)
        try await loadPage()
        let payload = try JSONSerialization.jsonObject(with: JSONEncoder().encode(paper))
        let rendered = try await web.readerJavaScript("""
            document.body.dataset.personalized='true';
            document.body.dataset.tex=tex ? 'true':'false';
            document.body.dataset.paperTheme=theme;
            document.body.dataset.paperSectionBreak=breaks ? 'true':'false';
            document.body.style.fontSize=size+'pt';
            return await ReaderPaper.render(payload, section);
            """, arguments: ["payload": payload, "tex": tex, "theme": theme, "breaks": sectionBreaks, "size": min(18,max(8,fontSize)), "section": section.rawValue], world: .page)
        guard rendered as? Bool == true else { return nil }
        try Task.checkCancellation()
        _ = try await web.readerJavaScript("return document.getElementById('article').getBoundingClientRect().height;", world: .page)
        let pages = ExercisePageRenderer(title: paper.title, header: header, footer: footer, inset: inset, columnWidth: width)
        pages.addPrintFormatter(web.viewPrintFormatter(), startingAtPageAt: 0)
        let count = pages.numberOfPages
        guard count > 0 else { throw ReaderError.course("试卷没有可打印的页面。") }
        pages.prepare(forDrawingPages: NSRange(location: 0, length: count))
        let physicalCount = (count + columns - 1) / columns
        let sheets = ExercisePageRenderer(title: paper.title, header: header, footer: footer, inset: inset)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: paper.title, kCGPDFContextCreator as String: "知序"]
        return UIGraphicsPDFRenderer(bounds: sheets.paperRect, format: format).pdfData { context in
            for sheet in 0..<physicalCount {
                context.beginPage()
                for column in 0..<columns {
                    let index = sheet * columns + column
                    guard index < count else { break }
                    context.cgContext.saveGState()
                    context.cgContext.translateBy(x: inset + CGFloat(column) * (width + gap), y: 0)
                    let area = CGRect(x: 0, y: inset + pages.headerHeight, width: width, height: height)
                    context.cgContext.clip(to: area)
                    pages.drawPage(at: index, in: pages.paperRect)
                    context.cgContext.restoreGState()
                }
                sheets.drawHeaderForPage(at: sheet, in: .zero)
                sheets.drawFooter(at: sheet, total: physicalCount)
            }
        }
    }

    private func blankPage() -> PDFPage? {
        let data=UIGraphicsPDFRenderer(bounds:CGRect(origin:.zero,size:ExercisePageRenderer.pageSize)).pdfData { context in
            context.beginPage()
            context.cgContext.setFillColor(UIColor.white.cgColor)
            context.cgContext.fill(CGRect(origin:.zero,size:ExercisePageRenderer.pageSize))
        }
        return PDFDocument(data:data)?.page(at:0)
    }

    private func impose(_ document:PDFDocument,pagesPerSheet:Int) -> PDFDocument {
        guard pagesPerSheet == 2 || pagesPerSheet == 4 else { return document }
        let columns=2, rows=pagesPerSheet == 4 ? 2:1
        let pageSize=ExercisePageRenderer.pageSize
        let cell=CGSize(width:pageSize.width/CGFloat(columns),height:pageSize.height/CGFloat(rows))
        let data=UIGraphicsPDFRenderer(bounds:CGRect(origin:.zero,size:pageSize)).pdfData { context in
            var index=0
            while index<document.pageCount {
                context.beginPage()
                for slot in 0..<pagesPerSheet where index<document.pageCount {
                    guard let page=document.page(at:index) else {break}
                    let column=slot%columns,row=slot/columns
                    let rect=CGRect(x:CGFloat(column)*cell.width,y:CGFloat(row)*cell.height,width:cell.width,height:cell.height)
                    let bounds=page.bounds(for:.mediaBox)
                    let scale=min(rect.width/bounds.width,rect.height/bounds.height)
                    context.cgContext.saveGState()
                    context.cgContext.translateBy(x: rect.midX - bounds.width * scale / 2, y: rect.midY + bounds.height * scale / 2)
                    context.cgContext.scaleBy(x: scale, y: -scale)
                    context.cgContext.translateBy(x: -bounds.minX, y: -bounds.minY)
                    page.draw(with:.mediaBox,to:context.cgContext)
                    context.cgContext.restoreGState()
                    index+=1
                }
            }
        }
        return PDFDocument(data:data) ?? document
    }

    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {loading?.resume();loading=nil}
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) {loading?.resume(throwing:error);loading=nil}
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {loading?.resume(throwing:error);loading=nil}
}

final class ExercisePageRenderer:UIPrintPageRenderer {
    static let pageSize=CGSize(width:595.28,height:841.89)
    static let margin:CGFloat=42.52
    static let bandHeight:CGFloat=18
    static var contentSize:CGSize {CGSize(width:pageSize.width-2*margin,height:pageSize.height-2*(margin+bandHeight))}
    let title:String
    let inset:CGFloat
    let columnWidth: CGFloat?
    override var paperRect: CGRect { CGRect(x: 0, y: 0, width: columnWidth ?? Self.pageSize.width, height: Self.pageSize.height) }
    override var printableRect: CGRect { paperRect.insetBy(dx: columnWidth == nil ? inset : 0, dy: inset) }
    init(title: String, header: Bool = true, footer: Bool = true, inset: CGFloat = ExercisePageRenderer.margin, columnWidth: CGFloat? = nil) {
        self.title = title
        self.inset = inset
        self.columnWidth = columnWidth
        super.init()
        headerHeight = header ? Self.bandHeight : 0
        footerHeight = footer ? Self.bandHeight : 0
    }
    override func drawHeaderForPage(at pageIndex:Int,in headerRect:CGRect) {
        guard columnWidth == nil, headerHeight > 0 else { return }
        let area=CGRect(x:printableRect.minX,y:printableRect.minY,width:printableRect.width,height:headerHeight)
        (title as NSString).draw(in:area,withAttributes:[.font:UIFont.systemFont(ofSize:9),.foregroundColor:UIColor(white:0.32,alpha:1)])
        let ruleY=printableRect.minY+headerHeight-2
        let rule=UIBezierPath()
        rule.move(to:CGPoint(x:printableRect.minX,y:ruleY))
        rule.addLine(to:CGPoint(x:printableRect.maxX,y:ruleY))
        rule.lineWidth=0.5
        UIColor(white:0.73,alpha:1).setStroke()
        rule.stroke()
    }
    override func drawFooterForPage(at pageIndex: Int, in footerRect: CGRect) {
        if columnWidth == nil { drawFooter(at: pageIndex, total: numberOfPages) }
    }
    func drawFooter(at pageIndex: Int, total: Int) {
        guard footerHeight>0 else {return}
        let style=NSMutableParagraphStyle();style.alignment = .center
        let area=CGRect(x:printableRect.minX,y:printableRect.maxY-footerHeight,width:printableRect.width,height:footerHeight)
        ("\(pageIndex+1) / \(total)" as NSString).draw(in:area,withAttributes:[.font:UIFont.systemFont(ofSize:8.5),.paragraphStyle:style,.foregroundColor:UIColor(white:0.42,alpha:1)])
    }
}
