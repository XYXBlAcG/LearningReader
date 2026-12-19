import SwiftUI

struct AgentWorkspaceView:View {
    @ObservedObject var notes:AgentNoteStore
    var initialCommand:String=""
    var initialNoteID:UUID?
    var showsClose:Bool=true
    var onClose:(()->Void)?
    var hubTab:Binding<AssistantTab>?=nil
    @State private var seeded=false
    @StateObject private var sessions=AgentConversationStore.shared
    var body:some View {
        Group {
            if let selected=sessions.selected {
                AgentConversationPanel(notes:notes,initialNoteID:initialNoteID,onClose:onClose,showsClose:showsClose,hubTab:hubTab,runner:sessions.runner(selected.id),sessions:sessions,conversationID:selected.id).id(selected.id)
            }else{
                ContentUnavailableView {
                    Label("还没有 Agent 会话",systemImage:"exclamationmark.triangle")
                } description: {
                    Text(sessions.issue ?? "新建一个会话后开始。")
                } actions: {
                    Button("新建会话"){sessions.create()}.buttonStyle(CompactPrimaryButtonStyle())
                }
                .toolbar(.hidden, for: .navigationBar)
                .overlay(alignment: .topTrailing) {
                    if showsClose, hubTab == nil, let onClose {
                        Button("完成"){onClose()}
                            .padding(.top, 8)
                            .padding(.trailing, 16)
                    }
                }
            }
        }
        .task{if !seeded,!initialCommand.isEmpty,let id=sessions.selectedID{sessions.updateDraft(id,initialCommand)};seeded=true}
    }
}

struct AgentConversationsView:View {
    @ObservedObject var store:AgentConversationStore
    @Environment(\.dismiss) private var dismiss
    @State private var archived=false
    @State private var deleting:UUID?
    @State private var editing:AgentConversation?
    @State private var title=""
    var body:some View {
        NavigationStack {
            List {
                Picker("范围",selection:$archived){Text("会话").tag(false);Text("已归档").tag(true)}.pickerStyle(.segmented)
                ForEach(store.conversations.filter{($0.archivedAt != nil)==archived}.sorted{$0.updatedAt>$1.updatedAt}){conversation in
                    Button {
                        if archived{store.archive(conversation.id,false)}
                        store.select(conversation.id);dismiss()
                    }label:{
                        HStack {
                            VStack(alignment:.leading,spacing:5){Text(conversation.title).foregroundStyle(.primary);Text(store.runningID==conversation.id ? "正在运行":conversation.updatedAt.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary)}
                            Spacer();if store.selectedID==conversation.id{Image(systemName:"checkmark")}
                        }
                    }
                    .contextMenu {
                        Button("重命名",systemImage:"pencil"){title=conversation.title;editing=conversation}
                        Button(archived ? "恢复":"归档",systemImage:"archivebox"){store.archive(conversation.id,!archived)}.disabled(store.runningID==conversation.id)
                        Button("删除",systemImage:"trash",role:.destructive){deleting=conversation.id}
                    }
                    .swipeActions(edge:.trailing,allowsFullSwipe:false){
                        Button("删除",role:.destructive){deleting=conversation.id}
                        Button(archived ? "恢复":"归档"){store.archive(conversation.id,!archived)}.tint(AppTheme.warningText).disabled(store.runningID==conversation.id)
                    }
                }
                if let issue=store.issue{Text(issue).foregroundStyle(AppTheme.dangerText)}
            }
            .navigationTitle("Agent 会话")
            .toolbar {
                ToolbarItem(placement:.cancellationAction){Button("完成"){dismiss()}}
                ToolbarItem(placement:.primaryAction){Button("新建会话",systemImage:"plus"){store.create();if store.issue==nil{dismiss()}}}
            }
            .sheet(item:$editing){conversation in
                NavigationStack{Form{TextEditor(text:$title).frame(minHeight:120)}.navigationTitle("会话标题").toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){editing=nil}};ToolbarItem(placement:.confirmationAction){Button("保存"){store.rename(conversation.id,title);if store.issue==nil{editing=nil}}.disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)}}}
            }
            .confirmationDialog("删除会话及其任务记录？",isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),titleVisibility:.visible){
                Button("删除",role:.destructive){if let id=deleting{store.delete(id)};deleting=nil}
            }message:{Text("会停止该会话正在运行的任务，保留已创建的课程文件、笔记和暂存产物。")}
        }
    }
}
