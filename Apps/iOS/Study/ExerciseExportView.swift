import SwiftUI
import WebKit
import PDFKit
import LearningCore

struct ExerciseExportView:View {
    @ObservedObject var reader:ReaderController
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paperHeader") private var header=false
    @AppStorage("paperFooter") private var footer=false
    @AppStorage("paperFullBody") private var fullBody=false
    @AppStorage("paperTeX") private var tex=true
    @AppStorage("paperFontSize") private var fontSize=11.0
    @AppStorage("paperMarginMM") private var marginMM=15.0
    @AppStorage("paperAnswerFontSize") private var answerFontSize=9.0
    @AppStorage("paperAnswerMarginMM") private var answerMarginMM=12.0
    @AppStorage("paperAnswerColumns") private var answerColumns=2
    @AppStorage("paperAnswerPagesPerSheet") private var answerPagesPerSheet=1
    @AppStorage("paperBlankPageWhenOdd") private var blankPageWhenOdd=false
    @AppStorage("paperAnswerSheet") private var answerSheet=false
    @AppStorage("paperTheme") private var theme="latex"
    @AppStorage("paperSectionBreaks") private var sectionBreaks=true
    @AppStorage("paperExcludeKnowledge") private var excludeKnowledge=true
    @AppStorage("paperStripTiming") private var stripTiming=true
    @State private var answers=false
    @State private var space="medium"
    @State private var generating=false
    @State private var issue:String?
    @State private var paper:ExercisePaper?
    @State private var document:URL?
    @State private var renderer=ExercisePDFRenderer()
    @State private var catalog:[ExerciseQuestion]=[]
    @State private var hidden=Set<String>()
    @State private var loadingCatalog=false
    @State private var catalogIssue:String?
    @State private var selecting=false
    var body:some View {
        NavigationStack {
            Form {
                Section("版式") {
                    LabeledContent("纸张",value:"A4 纵向")
                    Picker("排版主题",selection:$theme) {
                        Text("LaTeX").tag("latex")
                        Text("知序").tag("classic")
                    }.pickerStyle(.segmented)
                    Toggle("每节另起页",isOn:$sectionBreaks)
                    Picker("作答留白",selection:$space) {
                        Text("无额外留白").tag("none")
                        Text("标准").tag("medium")
                        Text("更多").tag("large")
                    }
                    Toggle("TeX 正文字体",isOn:$tex)
                    Stepper("字号 \(Int(fontSize)) pt",value:$fontSize,in:9...18)
                    Stepper("页边距 \(Int(marginMM)) mm",value:$marginMM,in:8...35)
                }.disabled(generating)
                Section("全局内容") {
                    Toggle("省略题前导读",isOn:Binding(get:{!fullBody},set:{fullBody = !$0}))
                    Toggle("隐藏知识链接分区",isOn:$excludeKnowledge)
                    Toggle("隐藏题号中的时间／分值提示",isOn:$stripTiming)
                    if !catalog.isEmpty {
                        Button {
                            selecting=true
                        } label: {
                            LabeledContent("选择题目",value:"已选 \(selectedCount) / \(catalog.count) 题")
                        }
                    } else if loadingCatalog {
                        HStack {Text("正在读取题目…");Spacer();ProgressView()}
                    } else {
                        Button("读取题目列表"){Task{await loadCatalog()}}
                    }
                    Text(hidden.isEmpty ? "默认导出全部题目。" : "已取消 \(hidden.count) 题；题干、答案和答题卡同步省略，题号保持原样。")
                        .font(.caption).foregroundStyle(.secondary)
                    if missingAnswerCount>0 {
                        Text("其中 \(missingAnswerCount) 题未匹配到参考答案。").font(.caption).foregroundStyle(AppTheme.warningText)
                    }
                    if let catalogIssue {Text(catalogIssue).font(.caption).foregroundStyle(AppTheme.warningText)}
                    Text("导出只影响 PDF，不修改课程源文件。")
                        .font(.caption).foregroundStyle(.secondary)
                }.disabled(generating)
                Section("答案与答题卡") {
                    Toggle("附加答题卡",isOn:$answerSheet)
                    Text("答题卡只列出识别出的选择题；大题不会生成 A-D 选项。")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("答案另起页附后",isOn:$answers)
                    Stepper("字号 \(Int(answerFontSize)) pt",value:$answerFontSize,in:7...14)
                    Stepper("页边距 \(Int(answerMarginMM)) mm",value:$answerMarginMM,in:6...30)
                    Picker("分栏",selection:$answerColumns) { Text("单栏").tag(1); Text("双栏").tag(2) }
                    Picker("每张纸答案页数",selection:$answerPagesPerSheet) { Text("1 页").tag(1); Text("2 页").tag(2); Text("4 页").tag(4) }
                    Toggle("题目页为奇数时插入空白页",isOn:$blankPageWhenOdd)
                }.disabled(generating)
                Section {
                    Toggle("显示页眉",isOn:$header)
                    Toggle("显示页脚／页码",isOn:$footer)
                    Text("题目页和答案页使用两套字号、边距与行距；答案默认双栏、每张纸 1 页。公式随对应栏的字号排版，打印时保持矢量。").font(.caption).foregroundStyle(.secondary)
                }.disabled(generating)
                if let issue {Text(issue).foregroundStyle(AppTheme.dangerText)}
                if let paper {
                    Section {
                        LabeledContent("已识别题目",value:"\(paper.questionCount) 题")
                        if !hidden.isEmpty {LabeledContent("隐藏题目",value:"\(catalog.filter{hidden.contains($0.id)}.count) 题")}
                        if paper.choiceCount>0 {LabeledContent("答题卡选择题",value:"\(paper.choiceCount) 题")}
                        ForEach(paper.warnings,id:\.self){Text($0).foregroundStyle(.secondary)}
                    }
                }
                Button {
                    issue=nil;paper=nil;document=nil;generating=true
                } label: {
                    HStack {Text("生成 PDF");Spacer();if generating {ProgressView()}}
                }.disabled(generating)
            }
            .background {ExerciseRenderHost(renderer:renderer).frame(width:1,height:1).opacity(0).accessibilityHidden(true)}
            .navigationTitle("导出试卷")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.cancellationAction){Button("完成"){dismiss()}}}
            .sheet(item:Binding(get:{document.map{ExportedExercise(url:$0)}},set:{document=$0?.url})) { exported in
                ExercisePDFPreview(url:exported.url)
            }
            .sheet(isPresented:$selecting) {
                ExerciseQuestionSelectionView(catalog:catalog,hidden:$hidden,loading:loadingCatalog,issue:catalogIssue,
                                              load:{Task{await loadCatalog()}})
            }
            .task(id:generating) {
                guard generating else {await loadCatalog();return}
                defer {generating=false}
                if !catalog.isEmpty, catalog.allSatisfy({hidden.contains($0.id)}) {
                    issue="所有题目都已隐藏，请至少保留一题。"
                    return
                }
                do {
                    guard let web=reader.webView else {throw ReaderError.missingContent}
                    var options:[String:Any]=["answers":answers,"space":space,"questionsOnly":!fullBody,"excludeKnowledge":excludeKnowledge,"stripTiming":stripTiming]
                    if !hidden.isEmpty {options["excludeQuestions"]=Array(hidden)}
                    let raw=try await web.readerJavaScript("return await window.MathReaderBridge.paper(options)",arguments:["options":options],world:.page)
                    guard let raw else {throw ReaderError.invalidIndex}
                    let prepared=try JSONDecoder().decode(ExercisePaper.self,from:JSONSerialization.data(withJSONObject:raw))
                    paper=prepared
                    if let items=prepared.questions {
                        catalog=items
                        hidden.formIntersection(Set(items.map(\.id)))
                    }
                    let data=try await renderer.export(prepared,header:header,footer:footer,style:ExercisePrintStyle(tex:tex,fontSize:fontSize,marginMM:marginMM,answerFontSize:answerFontSize,answerMarginMM:answerMarginMM,answerColumns:answerColumns,answerPagesPerSheet:answerPagesPerSheet,blankPageWhenOdd:blankPageWhenOdd,answerSheet:answerSheet,theme:theme,sectionBreaks:sectionBreaks))
                    try Task.checkCancellation()
                    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("ExercisePDF/"+UUID().uuidString,isDirectory:true)
                    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                    let name=prepared.title.replacingOccurrences(of:"/",with:"／").replacingOccurrences(of:":",with:"：")
                    let file=folder.appendingPathComponent((name.isEmpty ? "练习试卷":name)+".pdf")
                    try data.write(to:file,options:.atomic)
                    document=file
                }catch is CancellationError {}catch {issue="试卷导出失败："+error.localizedDescription}
            }
        }
    }

    private var selectedCount:Int {catalog.filter{!hidden.contains($0.id)}.count}
    private var missingAnswerCount:Int {catalog.filter{!hidden.contains($0.id)&&$0.hasAnswer==false}.count}

    @MainActor
    private func loadCatalog() async {
        guard catalog.isEmpty, !loadingCatalog, !generating else {return}
        loadingCatalog=true;defer{loadingCatalog=false}
        do {
            guard let web=reader.webView else {throw ReaderError.missingContent}
            let raw=try await web.readerJavaScript("return await window.MathReaderBridge.paper(options)",arguments:["options":["answers":false,"space":"none","questionsOnly":!fullBody,"excludeKnowledge":excludeKnowledge,"stripTiming":stripTiming]],world:.page)
            guard let raw else {throw ReaderError.invalidIndex}
            let prepared=try JSONDecoder().decode(ExercisePaper.self,from:JSONSerialization.data(withJSONObject:raw))
            catalog=prepared.questions ?? []
            catalogIssue=catalog.isEmpty ? "没有读取到题目，可直接生成或检查当前文档。" : nil
        }catch is CancellationError {}catch {
            catalogIssue="读取题目列表失败："+error.localizedDescription
        }
    }
}

private struct ExerciseQuestionSelectionView:View {
    let catalog:[ExerciseQuestion]
    @Binding var hidden:Set<String>
    let loading:Bool
    let issue:String?
    let load:()->Void
    @Environment(\.dismiss) private var dismiss

    private struct Group:Identifiable {
        let id:String
        let title:String
        let items:[ExerciseQuestion]
    }

    private var groups:[Group] {
        var order:[String]=[],values:[String:[ExerciseQuestion]]=[:]
        for item in catalog {
            let key=(item.section ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
            if values[key]==nil {order.append(key)}
            values[key,default:[]].append(item)
        }
        return order.map {Group(id:$0,title:$0.isEmpty ? "题目":$0,items:values[$0] ?? [])}
    }

    private var selectedCount:Int {catalog.filter{!hidden.contains($0.id)}.count}

    var body:some View {
        NavigationStack {
            List {
                if catalog.isEmpty {
                    Section {
                        if loading {
                            HStack {Text("正在读取题目…");Spacer();ProgressView()}
                        } else {
                            Button("读取题目列表"){load()}
                            if let issue {Text(issue).font(.caption).foregroundStyle(AppTheme.warningText)}
                        }
                    }
                } else {
                    ForEach(groups) { group in
                        Section {
                            ForEach(group.items) { item in
                                row(item)
                            }
                        } header: {
                            HStack {
                                Text(group.title)
                                Spacer()
                                Button(group.items.allSatisfy{!hidden.contains($0.id)} ? "取消本节" : "全选本节") {
                                    let included=group.items.allSatisfy{!hidden.contains($0.id)}
                                    for item in group.items {
                                        if included {hidden.insert(item.id)} else {hidden.remove(item.id)}
                                    }
                                }
                                .font(.caption).textCase(nil)
                            }
                        }
                    }
                }
            }
            .navigationTitle("选择题目")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {Button("完成"){dismiss()}}
                ToolbarItem(placement:.primaryAction) {
                    Menu("批量") {
                        Button("全选", systemImage: "checkmark.circle"){hidden.removeAll()}
                        Button("全部取消", systemImage: "circle"){hidden=Set(catalog.map(\.id))}
                    }.disabled(catalog.isEmpty)
                }
            }
            .safeAreaInset(edge:.bottom) {
                Text("已选 \(selectedCount) / \(catalog.count) 题。答案与答题卡只包含所选题目，题号保持原样。")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth:.infinity)
                    .padding(.vertical,10)
                    .background(AppTheme.pageBackground)
            }
        }
    }

    private func row(_ item:ExerciseQuestion) -> some View {
        let included = !hidden.contains(item.id)
        return Button {
            if included {hidden.insert(item.id)} else {hidden.remove(item.id)}
        } label: {
            HStack(alignment:.top,spacing:10) {
                Image(systemName:included ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(included ? AppTheme.accentText : Color.secondary)
                    .padding(.top,2)
                VStack(alignment:.leading,spacing:2) {
                    HStack(spacing:6) {
                        Text(item.label).font(.subheadline.weight(.semibold))
                        if item.hasAnswer==false {
                            Text("未匹配答案").font(.caption2).foregroundStyle(AppTheme.warningText)
                        }
                    }
                    if item.display != item.label {
                        Text(item.display).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength:0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ExportedExercise:Identifiable {
    let url:URL
    var id:URL {url}
}

struct ExerciseRenderHost:UIViewRepresentable {
    let renderer:ExercisePDFRenderer
    func makeUIView(context:Context)->UIView {
        let host=UIView();host.clipsToBounds=true;host.addSubview(renderer.web);return host
    }
    func updateUIView(_ view:UIView,context:Context) {}
}

struct ExercisePDFPreview:UIViewControllerRepresentable {
    let url:URL
    @Environment(\.dismiss) private var dismiss
    func makeUIViewController(context:Context)->UINavigationController {
        let screen=UIViewController(),pdf=PDFView()
        screen.title=url.deletingPathExtension().lastPathComponent
        pdf.autoScales=true;pdf.displayMode = .singlePageContinuous;pdf.document=PDFDocument(url:url)
        pdf.translatesAutoresizingMaskIntoConstraints=false
        screen.view.addSubview(pdf)
        NSLayoutConstraint.activate([pdf.leadingAnchor.constraint(equalTo:screen.view.leadingAnchor),pdf.trailingAnchor.constraint(equalTo:screen.view.trailingAnchor),pdf.topAnchor.constraint(equalTo:screen.view.topAnchor),pdf.bottomAnchor.constraint(equalTo:screen.view.bottomAnchor)])
        screen.navigationItem.leftBarButtonItem=UIBarButtonItem(title:"完成",primaryAction:UIAction{_ in dismiss()})
        let share=UIBarButtonItem(systemItem:.action)
        share.primaryAction=UIAction{[weak screen,weak share] _ in
            guard let screen else {return}
            let activity=UIActivityViewController(activityItems:[url],applicationActivities:nil)
            activity.popoverPresentationController?.barButtonItem=share
            screen.present(activity,animated:true)
        }
        let printButton=UIBarButtonItem(image:UIImage(systemName:"printer"),style:.plain,target:nil,action:nil)
        printButton.accessibilityLabel="打印"
        printButton.primaryAction=UIAction{[weak printButton] _ in
            guard let printButton else {return}
            let printer=UIPrintInteractionController.shared
            let info=UIPrintInfo(dictionary:nil);info.jobName=url.deletingPathExtension().lastPathComponent;info.outputType = .general
            printer.printInfo=info;printer.printingItem=url
            printer.present(from:printButton,animated:true,completionHandler:nil)
        }
        screen.navigationItem.rightBarButtonItems=[share,printButton]
        return UINavigationController(rootViewController:screen)
    }
    func updateUIViewController(_ controller:UINavigationController,context:Context) {}
}
