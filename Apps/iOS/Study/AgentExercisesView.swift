import SwiftUI
import AICore

struct AgentExercisesView:View {
    @EnvironmentObject private var ai:AIWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var items:[AgentExerciseDraft]=[]
    @State private var staged:[AgentStagedOutput]=[]
    @State private var issue:String?
    var body:some View {
        NavigationStack{List{
            if let issue{Text(issue).foregroundStyle(AppTheme.dangerText)}
            if !staged.isEmpty {Section("暂存产物"){
                ForEach(staged){output in
                    NavigationLink(output.title){MarkdownContentView(markdown:output.body).navigationTitle(output.title).navigationBarTitleDisplayMode(.inline)}
                }
            }}
            ForEach(items){item in Section(item.title){
                Text("AI 草稿（尚未核验）").font(.caption).foregroundStyle(.secondary)
                MarkdownContentView(markdown:item.question+"\n\n## 参考答案\n\n"+item.answer).frame(minHeight:240)
                Button("我已核对，加入复习"){
                    do{
                        let data=try JSONSerialization.data(withJSONObject:["id":item.id.uuidString,"title":item.title,"question":item.question,"answer":item.answer,"kind":item.kind])
                        let draft=try JSONDecoder().decode(AIStudyItemDraft.self,from:data)
                        ai.practice.addGenerated([draft],source:item.source);issue=ai.practice.issue
                    }catch{issue=error.localizedDescription}
                }
            }}
        }.navigationTitle("Agent 习题草稿").toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}.task{do{items=try AgentToolWorkspace.shared.drafts();staged=try AgentToolWorkspace.shared.staging.list()}catch{issue=error.localizedDescription}}
    }
    }
}
