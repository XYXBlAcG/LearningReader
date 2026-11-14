import SwiftUI
import PracticeCore
import LearningCore
import AICore
import UniformTypeIdentifiers

struct PracticeLibraryView:View {
    let model:ReaderModel?
    @State private var sourceLabels:[String:String]=[:]
    var courseTitles: [String: String] = [:]
    @EnvironmentObject private var practice:PracticeWorkspace
    @EnvironmentObject private var library:StudyWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var filter=0
    @State private var exporting=false
    @State private var search = ""
    @State private var course = ""
    @State private var kind = ""
    init(courseTitles:[String:String]=[:],initialFilter:Int=0,model:ReaderModel?=nil){self.model=model;self.courseTitles=courseTitles;_filter=State(initialValue:initialFilter)}
    private var visible:[PracticeItem] {
        practice.items
            .filter { item in
                switch filter {
                case 0: return item.scheduled && item.card.due <= Date()
                case 1: return item.favorite
                default: return item.mistake
                }
            }
            .filter { (course.isEmpty || $0.source?.courseID == course) && (kind.isEmpty || $0.kind == kind) }
            .filter { search.isEmpty || ($0.title + $0.question + ($0.source.map{sourceLabels[PracticeSourceLabels.key($0)] ?? $0.path} ?? "")).localizedCaseInsensitiveContains(search) }
            .sorted { $0.card.due < $1.card.due }
    }
    var body:some View {
        NavigationStack {
            List {
                Picker("范围",selection:$filter){Text("今日复习").tag(0);Text("收藏").tag(1);Text("错题集").tag(2)}.pickerStyle(.segmented)
                Picker("来源课程", selection: $course) {
                    Text("全部课程").tag("")
                    ForEach(Array(Set(practice.items.compactMap { $0.source?.courseID })).sorted(), id: \.self) { id in
                        Text(courseTitles[id] ?? "课程 " + String(id.suffix(6))).tag(id)
                    }
                }
                Picker("类型", selection: $kind) { Text("全部").tag(""); Text("题目").tag("question"); Text("知识点").tag("knowledge"); Text("工具卡").tag("toolbox") }
                if filter == 0 {
                    Text("到期 \(visible.count) 题 · 每轮最多 \(practice.settings.dailyLimit) 题").foregroundStyle(.secondary)
                    if let id = practice.session?.current ?? visible.first?.id {
                        NavigationLink(practice.session?.current == nil ? "开始本轮" : "继续本轮") { PracticeDetailView(id: id, queue: visible.map(\.id)) }
                    } else { ContentUnavailableView("暂无到期题目", systemImage: "checkmark.circle") }
                }
                ForEach(Array(visible.prefix(filter==0 ? practice.settings.dailyLimit : visible.count))){item in
                    NavigationLink{PracticeDetailView(id:item.id, queue: visible.map(\.id))}label:{VStack(alignment:.leading,spacing:5){
                        FormulaSummary(source:item.title)
                        if let source=item.source {
                            FormulaSummary(source:sourceLabels[PracticeSourceLabels.key(source)] ?? PracticeSourceLabels.fallback(source)).font(.caption).foregroundStyle(.secondary)
                            Text(courseTitles[source.courseID] ?? "本地学习内容").font(.caption2).foregroundStyle(.secondary)
                        }
                        Text(item.card.due.formatted()).font(.caption2).foregroundStyle(.secondary)
                    }}
                }

            }.navigationTitle("学习记录")
            .task(id:(model?.snapshot?.id ?? "")+practice.items.compactMap{$0.source.map{PracticeSourceLabels.key($0)}}.sorted().joined()) {
                guard let model else{return}
                var loaded:[String:String]=[:]
                for courseID in Set(practice.items.compactMap{$0.source?.courseID}) {
                    do {
                        let snapshot=try await model.agentSnapshot(courseID:courseID)
                        let labels=try await BackgroundWork.run{try PracticeSourceLabels.labels(snapshot:snapshot,courseID:courseID)}
                        try Task.checkCancellation()
                        loaded.merge(labels){_,new in new}
                    }catch is CancellationError{return}catch{}
                }
                sourceLabels=loaded
            }
            .searchable(text: $search, prompt: "搜索题目或来源")
            .toolbar {
                ToolbarItem(placement:.cancellationAction){Button("完成"){dismiss()}}
                ToolbarItem(placement:.primaryAction){Button("导出摘要"){exporting=true}}
            }
            .fileExporter(isPresented:$exporting,document:StudyDataDocument(data:Data((practice.summary()+"\n\n## 已保存的 AI 讲解\n\n"+library.records.map{$0.title+" · "+$0.updatedAt.formatted()}.joined(separator:"\n")).utf8)),contentType:UTType(importedAs:"net.daringfireball.markdown"),defaultFilename:"知序学习摘要.md"){result in if case .failure(let error)=result {practice.issue=error.localizedDescription}}
            .alert("学习记录",isPresented:Binding(get:{practice.issue != nil},set:{if !$0 {practice.issue=nil}})){Button("知道了"){practice.issue=nil}}message:{Text(practice.issue ?? "")}
        }
    }
}
