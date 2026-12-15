import SwiftUI
import LearningCore
import AICore

struct ToolboxContext {
    let snapshot:CourseSnapshot
    let courseID:String
    let open:(ReaderDocumentTarget)->Void
}
private struct ToolboxContextKey:EnvironmentKey{static let defaultValue:ToolboxContext?=nil}
extension EnvironmentValues {
    var toolboxContext:ToolboxContext?{get{self[ToolboxContextKey.self]}set{self[ToolboxContextKey.self]=newValue}}
}
struct ToolboxQuestion:Identifiable {
    let id=UUID()
    let path:String
    let number:Int?
}
struct QuestionToolboxButton:View {
    let source:StudySource?
    @Environment(\.toolboxContext) private var context
    @State private var showing=false
    var body:some View {
        if let source,["exercise","toolbox"].contains(source.kind),let context,source.courseID==context.courseID {
            Button(source.kind=="toolbox" ? "查看工具原卡":"查看关联工具",systemImage:"wrench.and.screwdriver"){showing=true}
                .sheet(isPresented:$showing){Group{if source.kind=="toolbox"{ToolboxView(snapshot:context.snapshot,courseID:context.courseID,onOpen:context.open,filterIDs:[source.path])}else{QuestionToolboxView(context:context,question:.init(path:source.path,number:source.questionNumber ?? Int(source.anchor)))}}.environment(\.font,nil)}
        }
    }
}
struct QuestionToolboxView:View {
    let context:ToolboxContext
    let question:ToolboxQuestion
    @State private var ids:Set<String>?
    @State private var issue:String?
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        Group {
            if let ids,!ids.isEmpty{ToolboxView(snapshot:context.snapshot,courseID:context.courseID,onOpen:context.open,filterIDs:ids)}
            else{NavigationStack{
                Group{if let ids,ids.isEmpty{ContentUnavailableView("这道题尚未绑定工具",systemImage:"wrench.and.screwdriver",description:Text("可以返回解题工具箱自行选卡。"))}else if let issue{ContentUnavailableView("无法读取关联工具",systemImage:"exclamationmark.triangle",description:Text(issue))}else{ProgressView("正在查找关联工具…")}}
                    .navigationTitle("关联工具").toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
            }}
        }.task(id:question.id){
            do{let catalog=try await ToolboxCatalogCache.shared.catalog(context.snapshot);try Task.checkCancellation();ids=catalog.toolIDs(path:question.path,number:question.number)}catch is CancellationError{}catch{issue=error.localizedDescription}
        }
    }
}
