import XCTest
import WebKit
import PDFKit
@testable import LearningReader

final class ReaderPDFTests:XCTestCase {
    @MainActor
    func testRealCoursePrintPaginationAndAnswerIsolation() async throws {
        let renderer=ExercisePDFRenderer()
        let scene=UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first
        let window=scene.map{UIWindow(windowScene:$0)} ?? UIWindow(frame:CGRect(x:0,y:0,width:600,height:850))
        let controller=UIViewController();window.rootViewController=controller
        controller.view.addSubview(renderer.web);window.isHidden=false
        defer {window.isHidden=true}
        let bundle=Bundle(for:Self.self)
        let folder=try XCTUnwrap(bundle.url(forResource:"paper-fixtures",withExtension:nil))
        var counts:[String:Int]=[:]
        for name in ["questions","answers","long"] {
            let payload=try JSONDecoder().decode(ExercisePaper.self,from:Data(contentsOf:folder.appendingPathComponent(name+".json")))
            XCTAssertEqual(payload.questionCount,2)
            let data=try await renderer.export(payload)
            let document=try XCTUnwrap(PDFDocument(data:data))
            XCTAssertGreaterThan(document.pageCount,0)
            for index in 0..<document.pageCount {
                let page=try XCTUnwrap(document.page(at:index)),size=page.bounds(for:.mediaBox).size
                XCTAssertEqual(size.width,595.28,accuracy:0.1)
                XCTAssertEqual(size.height,841.89,accuracy:0.1)
            }
            let text=document.string ?? ""
            if name=="questions" {XCTAssertFalse(text.contains("参考答案"));XCTAssertFalse(text.contains("不能。"))}
            if name=="answers" {XCTAssertTrue(text.contains("参考答案"));XCTAssertGreaterThan(document.pageCount,1)}
            if name=="long" {
                XCTAssertGreaterThan(document.pageCount,2)
                XCTAssertTrue(document.page(at:document.pageCount-1)?.string?.contains("85") == true)
                let math=try await renderer.web.readerJavaScript("return {formulas:document.querySelectorAll('mjx-container').length,errors:document.querySelectorAll('[data-mjx-error],mjx-merror').length,images:[...document.images].every(i=>i.complete&&i.naturalWidth>0)}",world:.page) as? [String:Any]
                XCTAssertEqual(math?["formulas"] as? Int,87)
                XCTAssertEqual(math?["errors"] as? Int,0)
                XCTAssertEqual(math?["images"] as? Bool,true)
            }
            let attachment=XCTAttachment(data:data,uniformTypeIdentifier:"com.adobe.pdf")
            attachment.name=name+".pdf";attachment.lifetime = .keepAlways
            add(attachment)
            counts[name]=document.pageCount
        }
        XCTAssertGreaterThan(counts["answers"] ?? 0,counts["questions"] ?? 0)
    }
}

extension ReaderPDFTests {
    @MainActor
    func testOptionalPageBandsReleasePrintSpace() async throws {
        let plain=ExercisePageRenderer(title:"标题",header:false,footer:false)
        let decorated=ExercisePageRenderer(title:"标题")
        XCTAssertEqual(plain.headerHeight,0)
        XCTAssertEqual(plain.footerHeight,0)
        XCTAssertGreaterThan(decorated.headerHeight+decorated.footerHeight,0)
        XCTAssertEqual(plain.printableRect,decorated.printableRect)
        let renderer=ExercisePDFRenderer()
        let scene=UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first
        let window=scene.map{UIWindow(windowScene:$0)} ?? UIWindow(frame:CGRect(x:0,y:0,width:600,height:850))
        let controller=UIViewController();window.rootViewController=controller
        controller.view.addSubview(renderer.web);window.isHidden=false
        defer {window.isHidden=true}
        let paper=ExercisePaper(title:"页眉专用测试标题",html:"<article><p>PRINTBODYMARKER 独立打印内容</p></article>",questionCount:1,warnings:[])
        let data=try await renderer.export(paper,header:false,footer:false)
        let document=try XCTUnwrap(PDFDocument(data:data))
        let attachment=XCTAttachment(data:data,uniformTypeIdentifier:"com.adobe.pdf")
        attachment.name="no-page-bands.pdf";attachment.lifetime = .keepAlways;add(attachment)
        let text=document.string ?? "<nil>"
        print("NO_PAGE_BANDS_TEXT: \(text.debugDescription)")
        let compact=text.precomposedStringWithCompatibilityMapping.replacingOccurrences(of:#"\s+"#,with:"",options:.regularExpression)
        XCTAssertTrue(compact.contains("PRINTBODYMARKER"),text)
        XCTAssertTrue(compact.contains("独立打印内容"),text)
        XCTAssertFalse(compact.contains("页眉专用测试标题"),text)
    }
}

extension ReaderPDFTests {
    @MainActor
    func testPersonalizedPrintStyleUsesRequestedMargins() async throws {
        let renderer=ExercisePDFRenderer()
        let scene=UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first
        let window=scene.map{UIWindow(windowScene:$0)} ?? UIWindow(frame:CGRect(x:0,y:0,width:600,height:850))
        let controller=UIViewController();window.rootViewController=controller
        controller.view.addSubview(renderer.web);window.isHidden=false
        defer{window.isHidden=true}
        let style=ExercisePrintStyle(tex:true,fontSize:14,marginMM:25)
        let page=ExercisePageRenderer(title:"试卷",header:false,footer:false,inset:style.inset)
        XCTAssertEqual(page.printableRect.minX,25*72/25.4,accuracy:0.01)
        let payload=ExercisePaper(title:"试卷",html:"<article><h1>练习</h1><p>1. 求导 <span class=\"math-source\" data-math-source=\"$x^2$\" data-math-block=\"false\">$x^2$</span></p></article>",questionCount:1,warnings:[])
        let data=try await renderer.export(payload,header:false,footer:false,style:style)
        XCTAssertGreaterThan(try XCTUnwrap(PDFDocument(data:data)).pageCount,0)
        let font=try await renderer.web.readerJavaScript("await document.fonts.ready;return document.fonts.check('14pt \"Latin Modern Roman\"')",arguments:[:],world:.page)
        XCTAssertEqual(font as? Bool,true)
        let formulas = try await renderer.web.readerJavaScript("return {vector:document.querySelectorAll('mjx-container svg').length, images:document.querySelectorAll('img').length}", world: .page) as? [String: Any]
        XCTAssertEqual(formulas?["vector"] as? Int, 1)
        XCTAssertEqual(formulas?["images"] as? Int, 0)
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "com.adobe.pdf")
        attachment.name = "tex-typography-vector.pdf"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}


extension ReaderPDFTests {
    @MainActor
    func testAnswerSheetDoesNotHideTheAnswerAppendixAndOnlyListsChoiceQuestions() async throws {
        let renderer = ExercisePDFRenderer()
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 600, height: 850))
        let controller = UIViewController()
        window.rootViewController = controller
        controller.view.addSubview(renderer.web)
        window.isHidden = false
        defer { window.isHidden = true }
        let paper = ExercisePaper(
            title: "答题卡检查",
            html: "<article class='paper'><section><h1>练习</h1><p>ONLYQUESTIONSTEM</p></section><section class='paper-answers'><h2>参考答案</h2><p>ANSWERTEXT</p></section></article>",
            questionCount: 1,
            warnings: [],
            choices: [AnswerCardEntry(label: "1", options: ["A", "B", "C", "D"], multiple: false)]
        )
        let style = ExercisePrintStyle(answerColumns: 1, answerSheet: true, theme: "latex")
        let data = try await renderer.export(paper, header: false, footer: false, style: style)
        let text = try XCTUnwrap(PDFDocument(data: data)).string ?? ""
        XCTAssertTrue(text.contains("ONLYQUESTIONSTEM"), text)
        XCTAssertTrue(text.contains("ANSWERTEXT"), text)
        XCTAssertTrue(text.contains("答题卡"), text)
        XCTAssertTrue(text.contains("1"), text)
    }
}

extension ReaderPDFTests {
    @MainActor
    func testLaTeXSectionBreakStartsFollowingSectionsOnANewPage() async throws {
        let renderer = ExercisePDFRenderer()
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 600, height: 850))
        let controller = UIViewController()
        window.rootViewController = controller
        controller.view.addSubview(renderer.web)
        window.isHidden = false
        defer { window.isHidden = true }
        let paper = ExercisePaper(
            title: "分节检查",
            html: "<article class='paper'><section><h1>练习</h1><h2>第一节</h2><p>FIRSTSECTIONCONTENT</p><h2>第二节</h2><p>SECONDSECTIONCONTENT</p></section></article>",
            questionCount: 2,
            warnings: []
        )
        var style = ExercisePrintStyle()
        style.theme = "latex"
        style.sectionBreaks = false
        let flowingData = try await renderer.export(paper, header: false, footer: false, style: style)
        let flowing = try XCTUnwrap(PDFDocument(data: flowingData))
        style.sectionBreaks = true
        let splitData = try await renderer.export(paper, header: false, footer: false, style: style)
        let split = try XCTUnwrap(PDFDocument(data: splitData))
        XCTAssertGreaterThan(split.pageCount, flowing.pageCount)
        XCTAssertTrue(split.page(at: 0)?.string?.contains("FIRSTSECTIONCONTENT") == true)
        XCTAssertFalse(split.page(at: 0)?.string?.contains("SECONDSECTIONCONTENT") == true)
        XCTAssertTrue((1..<split.pageCount).contains { split.page(at: $0)?.string?.contains("SECONDSECTIONCONTENT") == true })
    }
}

extension ReaderPDFTests {
    @MainActor
    func testLongAnswerAcrossColumnsAndImposedPagesKeepsLastLineAndOnlyOneStem() async throws {
        let renderer = ExercisePDFRenderer()
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 600, height: 850))
        let controller = UIViewController()
        window.rootViewController = controller
        controller.view.addSubview(renderer.web)
        window.isHidden = false
        defer { window.isHidden = true }
        let paragraphs = (0..<150).map { "<p>STEP\($0) 这里是跨页答案的详细推导，保留每个中间过程及各自的结论。</p>" }.joined()
        let paper = ExercisePaper(title: "分页检查", html: "<article class='paper'><section><h1>练习</h1><p>ONLYQUESTIONSTEM</p></section><section class='paper-answers'><h2>参考答案</h2>\(paragraphs)<p>LASTANSWERLINE</p></section></article>", questionCount: 1, warnings: [])
        for (columns, perSheet) in [(1,1),(2,1),(2,2),(2,4)] {
            let style = ExercisePrintStyle(answerColumns: columns, answerPagesPerSheet: perSheet)
            let data = try await renderer.export(paper, header: false, footer: false, style: style)
            let document = try XCTUnwrap(PDFDocument(data: data))
            let pages = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }
            let compact = pages.joined().filter { !$0.isWhitespace }
            XCTAssertEqual(compact.components(separatedBy: "ONLYQUESTIONSTEM").count - 1, 1, "\(columns)/\(perSheet)")
            XCTAssertTrue(pages.last?.contains("LASTANSWERLINE") == true, "\(columns)/\(perSheet)")
            XCTAssertEqual(compact.components(separatedBy: "LASTANSWERLINE").count - 1, 1, "\(columns)/\(perSheet)")
        }
    }
}
