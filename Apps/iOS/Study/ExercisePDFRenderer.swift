import UIKit
import WebKit
import PDFKit
import LearningCore

struct ExercisePaper:Codable {
    let title:String
    let html:String
    let questionCount:Int
    let warnings:[String]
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
    var inset:CGFloat {CGFloat(min(35,max(8,marginMM))*72/25.4)}
    var answerInset:CGFloat {CGFloat(min(35,max(8,answerMarginMM))*72/25.4)}
}

@MainActor
final class ExercisePDFRenderer:NSObject,WKNavigationDelegate {
    let web:WKWebView
    private(set) var formulaFallbackCount=0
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
        try await withCheckedThrowingContinuation { continuation in
            loading=continuation
            web.loadFileURL(ReaderAssets.reader.appendingPathComponent("exercise-paper.html"),allowingReadAccessTo:ReaderAssets.reader)
        }
        try Task.checkCancellation()
        let payload=try JSONSerialization.jsonObject(with:JSONEncoder().encode(paper))
        _=try await web.readerJavaScript("document.body.dataset.personalized='true';document.body.dataset.tex=tex ? 'true':'false';return await ReaderPaper.render(payload, tex)",arguments:["payload":payload,"tex":style.tex],world:.page)
        try Task.checkCancellation()
        if style.tex {
            formulaFallbackCount=0
            if let raw=try await web.readerJavaScript("return await ReaderPaper.collectFormulas()",world:.page),
               let result=raw as? [String:Any],
               result["mismatch"] as? Bool == false,
               let list=result["formulas"] as? [[String:Any]] {
                let requests=try JSONDecoder().decode([TeXFormulaRequest].self,from:JSONSerialization.data(withJSONObject:list))
                let images=TeXFormulaRenderer.render(requests)
                formulaFallbackCount=requests.count-images.count
                if !images.isEmpty {
                    let encoded=try JSONSerialization.jsonObject(with:JSONEncoder().encode(images))
                    _=try await web.readerJavaScript("return await ReaderPaper.applyFormulas(images)",arguments:["images":encoded],world:.page)
                }
            } else {
                formulaFallbackCount = -1
            }
            try Task.checkCancellation()
        }
        print("TEX_DEBUG styleTex=\(style.tex) fallback=\(formulaFallbackCount)")
        let answersValue=try await web.readerJavaScript("return document.querySelector('.paper-answers') != null",world:.page)
        let hasAnswers=(answersValue as? Bool) ?? ((answersValue as? NSNumber)?.boolValue ?? false)
        let questions=try await renderSection(.questions,paper:paper,header:header,footer:footer,inset:style.inset,fontSize:style.fontSize,columns:1,label:"题目")
        try Task.checkCancellation()
        guard let output=PDFDocument(data:questions),output.pageCount>0 else {throw ReaderError.course("试卷没有可打印的页面。")}
        if hasAnswers {
            let answers=try await renderSection(.answers,paper:paper,header:header,footer:footer,inset:style.answerInset,fontSize:style.answerFontSize,columns:style.answerColumns,label:"答案")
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

    private enum Section { case questions, answers }

    private func renderSection(_ section:Section,paper:ExercisePaper,header:Bool,footer:Bool,inset:CGFloat,fontSize:Double,columns:Int,label:String) async throws -> Data {
        web.frame.size=CGSize(width:ExercisePageRenderer.pageSize.width-2*inset,height:ExercisePageRenderer.pageSize.height-2*inset-(header ? ExercisePageRenderer.bandHeight:0)-(footer ? ExercisePageRenderer.bandHeight:0))
        let sectionName=section == .questions ? "questions":"answers"
        let size=min(18,max(8,fontSize))
        _=try await web.readerJavaScript("""
            document.body.style.fontSize='\(size)pt';
            const answers=document.querySelector('.paper-answers');
            if(answers){answers.style.fontSize='\(size)pt';answers.style.lineHeight='1.35';answers.style.columnCount='\(columns)';answers.style.columnGap='8mm';}
            await ReaderPaper.setSection('\(sectionName)');
            await new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve)));
            return true;
            """,world:.page)
        let pages=ExercisePageRenderer(title:paper.title,header:header,footer:footer,inset:inset,label:label)
        pages.addPrintFormatter(web.viewPrintFormatter(),startingAtPageAt:0)
        pages.prepare(forDrawingPages:NSRange(location:0,length:1))
        guard pages.numberOfPages>0 else {throw ReaderError.course("试卷没有可打印的页面。")}
        let format=UIGraphicsPDFRendererFormat()
        format.documentInfo=[kCGPDFContextTitle as String:paper.title,kCGPDFContextCreator as String:"知序"]
        return UIGraphicsPDFRenderer(bounds:pages.paperRect,format:format).pdfData { context in
            for index in 0..<pages.numberOfPages {
                context.beginPage()
                pages.drawPage(at:index,in:pages.paperRect)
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
                    context.cgContext.translateBy(x:rect.midX-bounds.width*scale/2,y:rect.midY-bounds.height*scale/2)
                    context.cgContext.scaleBy(x:scale,y:scale)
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
    let label:String
    override var paperRect:CGRect {CGRect(origin:.zero,size:Self.pageSize)}
    override var printableRect:CGRect {paperRect.insetBy(dx:inset,dy:inset)}
    init(title:String,header:Bool=true,footer:Bool=true,inset:CGFloat=ExercisePageRenderer.margin,label:String="") {self.title=title;self.inset=inset;self.label=label;super.init();headerHeight=header ? Self.bandHeight:0;footerHeight=footer ? Self.bandHeight:0}
    override func drawHeaderForPage(at pageIndex:Int,in headerRect:CGRect) {
        guard headerHeight>0 else {return}
        let area=CGRect(x:printableRect.minX,y:printableRect.minY,width:printableRect.width,height:headerHeight)
        (title as NSString).draw(in:area,withAttributes:[.font:UIFont.systemFont(ofSize:8),.foregroundColor:UIColor.darkGray])
    }
    override func drawFooterForPage(at pageIndex:Int,in footerRect:CGRect) {
        guard footerHeight>0 else {return}
        let style=NSMutableParagraphStyle();style.alignment = .center
        let area=CGRect(x:printableRect.minX,y:printableRect.maxY-footerHeight,width:printableRect.width,height:footerHeight)
        let prefix=label.isEmpty ? "":"\(label) "
        ("\(prefix)\(pageIndex+1) / \(numberOfPages)" as NSString).draw(in:area,withAttributes:[.font:UIFont.systemFont(ofSize:8),.paragraphStyle:style,.foregroundColor:UIColor.darkGray])
    }
}
