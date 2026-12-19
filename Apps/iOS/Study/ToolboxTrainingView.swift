import SwiftUI
import LearningCore
import PracticeCore
import AICore

extension ToolboxCard {
    func recalls(courseID:String)->[RecallExercise] {
        guard status=="ready" else{return []}
        let fields=ToolboxRecall.fields(body)
        return ToolboxRecallKind.allCases.compactMap{kind in
            guard let answer=fields[kind],!answer.isEmpty else{return nil}
            return .init(title:name+"："+kind.title,question:kind.question(name:name),answer:answer,source:StudySource(courseID:courseID,kind:"toolbox",path:id,anchor:kind.rawValue,fingerprint:StudySource.hash(body)))
        }
    }
}

struct ToolboxTrainingView:View {
    let card:ToolboxCard
    let courseID:String
    @EnvironmentObject private var practice:PracticeWorkspace
    @EnvironmentObject private var toast:ToastCenter
    @Environment(\.dismiss) private var dismiss
    @State private var selected=Set(ToolboxRecallKind.allCases.map(\.rawValue))
    @State private var reviewID:UUID?
    private var recalls:[RecallExercise]{card.recalls(courseID:courseID)}
    private var records:[PracticeItem]{practice.items.filter{$0.kind=="toolbox" && $0.source?.courseID==courseID && $0.source?.path==card.id}}
    var body:some View {
        NavigationStack {
            Form {
                Section{
                    ForEach(recalls,id:\.source.anchor){recall in
                        VStack(alignment:.leading,spacing:8){
                            Toggle(recall.title.components(separatedBy:"：").last ?? recall.title,isOn:Binding(get:{selected.contains(recall.source.anchor)},set:{if $0{selected.insert(recall.source.anchor)}else{selected.remove(recall.source.anchor)}}))
                            Text(recall.question).font(.caption).foregroundStyle(.secondary)
                            if let item=records.first(where:{$0.source?.anchor==recall.source.anchor}){
                                HStack{Text(item.scheduled ? "已安排 "+item.card.due.formatted(date:.abbreviated,time:.omitted):"已暂停").font(.caption);Spacer();Button(item.scheduled ? "暂停":"恢复"){practice.update(item){$0.scheduled.toggle()}}.buttonStyle(.bordered).controlSize(.small)}
                            }
                        }
                    }
                } header:{FormulaSummary(source:card.name)} footer:{Text("先回忆，再显示参考内容；选择不会、模糊或掌握。更新卡片内容不会重置复习进度。")}
                Section {
                    Button("将所选训练加入复习") {save(start:false)}.disabled(selected.isEmpty)
                    Button("开始所选回忆训练") {save(start:true)}.disabled(selected.isEmpty)
                }
                if let issue=practice.issue{Text(issue).foregroundStyle(AppTheme.dangerText)}
            }
            .navigationTitle("回忆训练").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
            .navigationDestination(isPresented:Binding(get:{reviewID != nil},set:{if !$0{reviewID=nil}})){
                if let reviewID{PracticeDetailView(id:reviewID,queue:records.filter{selected.contains($0.source?.anchor ?? "")}.map(\.id))}
            }
        }
    }
    private func save(start:Bool){
        practice.saveToolboxRecalls(recalls.filter{selected.contains($0.source.anchor)},enroll:true)
        guard practice.issue==nil else{return}
        toast.show("已安排 \(selected.count) 项回忆训练",icon:"checkmark.circle")
        if start{reviewID=records.first{selected.contains($0.source?.anchor ?? "") }?.id}
    }
}
