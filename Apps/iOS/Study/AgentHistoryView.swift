import SwiftUI
import AICore

struct AgentHistoryView:View {
    @ObservedObject var store:AgentReportStore
    let onRemoveFromRecent:(UUID)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var archived=false
    @State private var deleting:UUID?
    private var visible:[AgentTaskReport]{store.reports.filter{($0.archivedAt != nil)==archived}}
    var body:some View {
        NavigationStack {
            VStack(spacing:0){
                Picker("对话",selection:$archived){Text("最近").tag(false);Text("已归档").tag(true)}.pickerStyle(.segmented).padding()
                if visible.isEmpty {
                    ContentUnavailableView(archived ? "暂无归档对话":"暂无 Agent 对话",systemImage:archived ? "archivebox":"clock.arrow.circlepath")
                }else{
                    List(visible){report in
                        NavigationLink{AgentReportDetailView(report:report)}label:{
                            VStack(alignment:.leading,spacing:5){
                                HStack(alignment:.firstTextBaseline){
                                    Text(report.command).font(.callout.weight(.medium)).lineLimit(2)
                                    Spacer(minLength:8)
                                    Text(report.status.title).font(.caption2).foregroundStyle(statusColor(report.status))
                                }
                                Text(report.summary+"（"+report.endedAt.formatted(date:.abbreviated,time:.shortened)+"）").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .swipeActions(edge:.trailing,allowsFullSwipe:false){
                            Button("删除",systemImage:"trash",role:.destructive){deleting=report.id}
                            Button(archived ? "恢复":"归档",systemImage:archived ? "tray.and.arrow.up":"archivebox"){if store.setArchived(report.id,!archived),!archived{onRemoveFromRecent(report.id)}}.tint(AppTheme.warningText)
                        }
                    }
                }
            }
            .navigationTitle("任务历史")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("完成"){dismiss()}}}
            .confirmationDialog("删除此任务及断点？",isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),titleVisibility:.visible){
                Button("删除",role:.destructive){if let id=deleting,store.delete(id){onRemoveFromRecent(id)};deleting=nil}
            }message:{Text("已创建的课程文件、笔记和暂存产物会保留。")}
            .safeAreaInset(edge:.bottom){if let issue=store.issue{Text(issue).font(.caption).foregroundStyle(AppTheme.dangerText).padding()}}
        }
    }
    private func statusColor(_ status:AgentTaskStatus)->Color {
        switch status {case .completed:return AppTheme.accentText;case .failed:return AppTheme.dangerText;case .cancelled:return .secondary}
    }
}

struct AgentReportDetailView:View {
    let report:AgentTaskReport
    var body:some View {
        List {
            Section("目标") {
                Text(report.command).font(.body).textSelection(.enabled)
                LabeledContent("状态",value:report.status.title)
                LabeledContent("服务",value:report.model)
                LabeledContent("请求",value:"\(report.diagnostics.count)")
                LabeledContent("Token",value:"\(report.totalTokens)")
            }
            if let result=report.result,!result.isEmpty {
                Section("结果") { AgentReplyMarkdown(value: result) }
            }
            if let issue=report.issue,!issue.isEmpty {
                Section("问题") {Text(issue).font(.body).foregroundStyle(AppTheme.dangerText).textSelection(.enabled)}
            }
            if !report.sources.isEmpty {
                Section("来源") {
                    ForEach(Array(report.sources.enumerated()),id:\.offset) { _,source in
                        VStack(alignment:.leading,spacing:2) {
                            Text(source.path).font(.caption).textSelection(.enabled)
                            if !source.courseID.isEmpty {Text(source.courseID).font(.caption2).foregroundStyle(.secondary)}
                        }
                    }
                }
            }
            if !report.artifacts.isEmpty {
                Section("产物") {
                    ForEach(report.artifacts) { artifact in
                        Label(artifact.title,systemImage:artifact.kind == "note" ? "note.text":"square.and.pencil")
                    }
                }
            }
            if !report.steps.isEmpty {
                Section {
                    DisclosureGroup("执行详情") {
                        ForEach(report.steps) { exchange in
                            AgentToolCallCard(step:step(exchange))
                        }
                    }
                }
            }
        }
        .navigationTitle("任务详情")
        .navigationBarTitleDisplayMode(.inline)
    }
    private func step(_ exchange:AgentExchange)->AgentStep {
        let kind:AgentStep.Kind = exchange.status == .ok ? .tool:exchange.status == .denied ? .denied:.error
        return .init(kind:kind,title:exchange.tool,detail:exchange.outcome.output,arguments:exchange.arguments,summary:exchange.summary)
    }
}
