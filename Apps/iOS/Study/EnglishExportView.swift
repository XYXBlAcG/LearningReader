import SwiftUI
import LearningCore

private enum EnglishExportOutput:String,CaseIterable,Identifiable {
    case paper,practice,withAnswers,answers
    var id:Self {self}
    var title:String {
        switch self {
        case .paper: "仅题面"
        case .practice: "题面与答题区"
        case .withAnswers: "题面与答案附录"
        case .answers: "仅答案"
        }
    }
    var answerSpace:Bool {self == .practice}
    var appendsAnswers:Bool {self == .withAnswers}
}

struct EnglishExportView:View {
    @ObservedObject var workspace:EnglishPaperWorkspace
    let attemptID:UUID
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paperHeader") private var header=false
    @AppStorage("paperFooter") private var footer=false
    @AppStorage("paperTeX") private var tex=true
    @AppStorage("paperFontSize") private var fontSize=11.0
    @AppStorage("paperMarginMM") private var marginMM=15.0
    @AppStorage("paperAnswerFontSize") private var answerFontSize=9.0
    @AppStorage("paperAnswerMarginMM") private var answerMarginMM=12.0
    @AppStorage("paperAnswerColumns") private var answerColumns=2
    @AppStorage("paperAnswerPagesPerSheet") private var answerPagesPerSheet=1
    @AppStorage("paperBlankPageWhenOdd") private var blankPageWhenOdd=false
    @AppStorage("paperTheme") private var theme="latex"
    @AppStorage("paperSectionBreaks") private var sectionBreaks=true
    @AppStorage("paperEnglishMaterials") private var includeMaterials=true
    @AppStorage("paperEnglishMeta") private var showMeta=true
    @AppStorage("paperEnglishAnswerSheet") private var answerSheet=false
    @State private var output:EnglishExportOutput = .paper
    @State private var selected:Set<String>
    @State private var selecting=false
    @State private var generating=false
    @State private var issue:String?
    @State private var rendered:ExercisePaper?
    @State private var document:URL?
    @State private var renderer=ExercisePDFRenderer()

    init(workspace:EnglishPaperWorkspace,attemptID:UUID) {
        self.workspace=workspace
        self.attemptID=attemptID
        _selected=State(initialValue:Set(workspace.attempt(attemptID)?.paper.questions.map(\.id) ?? []))
    }

    private var source:EnglishPaper? {workspace.attempt(attemptID)?.paper}

    private var materialCount:Int {
        guard includeMaterials, let source else {return 0}
        let sections=source.sections.filter { section in
            source.questions.contains { selected.contains($0.id) && $0.section.id == section.id }
        }
        return Set(sections.compactMap(\.materialID)).count
    }

    private var missingAnswers:[String] {
        guard let source else {return []}
        return source.questions.filter {question in
            selected.contains(question.id) && question.reference == nil && question.item.rubric == nil
        }.map { "第 \($0.number) 题" }
    }

    var body:some View {
        NavigationStack {
            Form {
                Section("输出内容") {
                    Picker("输出",selection:$output) {
                        ForEach(EnglishExportOutput.allCases) {Text($0.title).tag($0)}
                    }
                    Toggle("附加类型化答题卡",isOn:$answerSheet)
                        .disabled(output == .answers)
                    Toggle("包含阅读材料",isOn:$includeMaterials)
                        .disabled(output == .answers)
                    Toggle("题面显示题型与分值",isOn:$showMeta)
                        .disabled(output == .answers)
                    Text("答题卡按题型生成：选择题使用实际选项字母，填空题留横线，翻译与写作留答题行。")
                        .font(.caption).foregroundStyle(.secondary)
                    if output != .answers {
                        Text("将导出 \(selected.count) 道题" + (materialCount > 0 ? "，\(materialCount) 篇阅读材料" : ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if output != .answers, !includeMaterials {
                        Text("阅读材料已关闭，导出的 PDF 里不会出现文章。")
                            .font(.caption).foregroundStyle(AppTheme.warningText)
                    }
                }.disabled(generating)
                Section("题目与按篇选择") {
                    if let source {
                        Button {
                            selecting=true
                        } label: {
                            LabeledContent("选择题目与材料",value:"已选 \(selected.count) / \(source.questions.count) 题")
                        }.disabled(generating)
                        Text("整篇勾选会同时选择该篇材料下的所有题目；取消的题目会从题面、答案和答题卡同步移除。")
                            .font(.caption).foregroundStyle(.secondary)
                        if !missingAnswers.isEmpty {
                            Text("未提供参考答案："+missingAnswers.prefix(6).joined(separator:"、")+(missingAnswers.count>6 ? " 等" : ""))
                                .font(.caption).foregroundStyle(AppTheme.warningText)
                        }
                    } else {
                        Text("找不到试卷。").foregroundStyle(.secondary)
                    }
                }.disabled(generating)
                Section("版式") {
                    Picker("排版主题",selection:$theme) {
                        Text("LaTeX").tag("latex")
                        Text("知序").tag("classic")
                    }.pickerStyle(.segmented)
                    Toggle("每节另起页",isOn:$sectionBreaks)
                    Toggle("TeX 正文字体",isOn:$tex)
                    Stepper("字号 \(Int(fontSize)) pt",value:$fontSize,in:9...18)
                    Stepper("页边距 \(Int(marginMM)) mm",value:$marginMM,in:8...35)
                }.disabled(generating)
                Section("页眉与页脚") {
                    Toggle("显示页眉",isOn:$header)
                    Toggle("显示页脚／页码",isOn:$footer)
                }.disabled(generating)
                Section("答案附录") {
                    Stepper("字号 \(Int(answerFontSize)) pt",value:$answerFontSize,in:7...14)
                    Stepper("页边距 \(Int(answerMarginMM)) mm",value:$answerMarginMM,in:6...30)
                    Picker("分栏",selection:$answerColumns) {Text("单栏").tag(1);Text("双栏").tag(2)}
                    Picker("每张纸答案页数",selection:$answerPagesPerSheet) {Text("1 页").tag(1);Text("2 页").tag(2);Text("4 页").tag(4)}
                    Toggle("题目页为奇数时插入空白页",isOn:$blankPageWhenOdd)
                }.disabled(generating)
                if let issue {Text(issue).foregroundStyle(AppTheme.dangerText)}
                if let rendered {
                    Section {
                        LabeledContent("已选题目",value:"\(selected.count) 题")
                        if let count=rendered.answerCard?.count,count>0 {LabeledContent("答题卡条目",value:"\(count) 项")}
                        ForEach(rendered.warnings,id:\.self){Text($0).foregroundStyle(.secondary)}
                    }
                }
                Button {
                    issue=nil;rendered=nil;document=nil;generating=true
                } label: {
                    HStack {Text("生成 PDF");Spacer();if generating {ProgressView()}}
                }.disabled(generating || selected.isEmpty)
            }
            .background {ExerciseRenderHost(renderer:renderer).frame(width:1,height:1).opacity(0).accessibilityHidden(true)}
            .navigationTitle("导出英语试卷")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.cancellationAction){Button("完成"){dismiss()}}}
            .sheet(item:Binding(get:{document.map{ExportedExercise(url:$0)}},set:{document=$0?.url})) { exported in
                ExercisePDFPreview(url:exported.url)
            }
            .sheet(isPresented:$selecting) {
                if let source {EnglishQuestionSelectionView(paper:source,selected:$selected)}
            }
            .task(id:generating) {
                guard generating else {return}
                defer {generating=false}
                await generate()
            }
        }
    }

    @MainActor
    private func generate() async {
        guard let source else {issue="找不到试卷。";return}
        guard !selected.isEmpty else {issue="请至少选择一道题。";return}
        do {
            let content:[PrintBlock]
            if output == .answers {
                content=EnglishPaperPrint.solutions(source,selected:selected)
            } else {
                content=EnglishPaperPrint.blocks(source,answerSpace:output.answerSpace,selected:selected,
                                                 includeMaterials:includeMaterials,showMeta:showMeta)
            }
            guard !content.isEmpty else {issue="所选内容没有可打印的题目或答案。";return}
            if output != .answers, !content.contains(where: \.isQuestion) {
                issue="导出的题面为空，请重新勾选题目。";return
            }
            let appendix=output.appendsAnswers ? EnglishPaperPrint.solutions(source,selected:selected) : []
            let card=(answerSheet && output != .answers) ? EnglishPaperPrint.answerCard(source,selected:selected) : []
            if answerSheet,output != .answers,card.isEmpty {issue="所选题目没有可生成的答题卡内容。";return}
            let title=source.title+(output == .answers ? "（答案）" : "")
            var print=try await renderer.compose(title:title,sections:content,answers:appendix)
            print=print.withAnswerCard(card)
            rendered=print
            var style=ExercisePrintStyle()
            style.tex=tex
            style.fontSize=output == .answers ? answerFontSize:fontSize
            style.marginMM=output == .answers ? answerMarginMM:marginMM
            style.answerFontSize=answerFontSize
            style.answerMarginMM=answerMarginMM
            style.answerColumns=answerColumns
            style.answerPagesPerSheet=answerPagesPerSheet
            style.blankPageWhenOdd=blankPageWhenOdd
            style.answerSheet=answerSheet && output != .answers
            style.theme=theme
            style.sectionBreaks=sectionBreaks
            let data=try await renderer.export(print,header:header,footer:footer,style:style)
            try Task.checkCancellation()
            document=try EnglishPaperPrint.file(data,title:title,ext:"pdf")
        } catch is CancellationError {
        } catch {issue="试卷导出失败："+error.localizedDescription}
    }
}

private struct EnglishQuestionSelectionView:View {
    let paper:EnglishPaper
    @Binding var selected:Set<String>
    @Environment(\.dismiss) private var dismiss

    var body:some View {
        NavigationStack {
            List {
                ForEach(paper.documentParts) { part in
                    Section(part.title) {
                        ForEach(paper.sections.filter {part.sectionIDs.contains($0.id)}) { section in
                            let questions=paper.questions.filter {$0.section.id == section.id}
                            if !questions.isEmpty {
                                sectionRow(section,questions:questions)
                                ForEach(questions) { question in
                                    questionRow(question)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("选择题目与材料")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {Button("完成"){dismiss()}}
                ToolbarItem(placement:.primaryAction) {
                    Menu("批量") {
                        Button("全选", systemImage: "checkmark.circle"){selected=Set(paper.questions.map(\.id))}
                        Button("全部不选", systemImage: "circle"){selected.removeAll()}
                    }
                }
            }
            .safeAreaInset(edge:.bottom) {
                Text("已选 \(selected.count) / \(paper.questions.count) 题。答案与答题卡只包含所选题目。")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth:.infinity)
                    .padding(.vertical,10)
                    .background(AppTheme.pageBackground)
            }
        }
    }

    private func sectionRow(_ section:EnglishPaper.Section,questions:[EnglishPaper.Question]) -> some View {
        let count=questions.filter {selected.contains($0.id)}.count
        let icon=count == questions.count ? "checkmark.circle.fill" : count == 0 ? "circle" : "minus.circle"
        return Button {
            if count == questions.count {questions.forEach {selected.remove($0.id)}}
            else {questions.forEach {selected.insert($0.id)}}
        } label: {
            HStack(spacing:10) {
                Image(systemName:icon).foregroundStyle(.tint)
                VStack(alignment:.leading,spacing:2) {
                    Text(section.title).font(.headline).foregroundStyle(.primary)
                    Text("\(questions.count) 题"+(section.materialID == nil ? "" : "，含阅读材料"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(count == questions.count ? "整篇已选" : count == 0 ? "整篇未选" : "已选 \(count) 题")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }

    private func questionRow(_ question:EnglishPaper.Question) -> some View {
        let isSelected=selected.contains(question.id)
        return Button {
            if isSelected {selected.remove(question.id)} else {selected.insert(question.id)}
        } label: {
            HStack(alignment:.top,spacing:10) {
                Image(systemName:isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? AppTheme.accentText : Color.secondary)
                    .padding(.top,2)
                VStack(alignment:.leading,spacing:3) {
                    HStack(spacing:6) {
                        Text("第 \(question.number) 题").font(.subheadline.weight(.semibold))
                        Text(question.item.kind.title+"（\(question.item.points) 分）")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text(question.item.prompt.replacingOccurrences(of:"\n",with:" "))
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength:0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading,18)
    }
}
