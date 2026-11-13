import SwiftUI
import AICore

struct AgentHistoryView:View {
    @ObservedObject var store:AgentReportStore
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        NavigationStack {
            Group {
                if store.reports.isEmpty {
                    ContentUnavailableView("暂无 Agent 任务",systemImage:"clock.arrow.circlepath",description:Text("完成或中断的 Agent 任务会保存在这里。"))
                }else{
                    List(store.reports) { report in
                        NavigationLink {
                            AgentReportDetailView(report:report)
                        } label: {
                            VStack(alignment:.leading,spacing:5) {
                                HStack(alignment:.firstTextBaseline) {
                                    Text(report.command).font(.callout.weight(.medium)).lineLimit(2)
                                    Spacer(minLength:8)
                                    Text(report.status.title).font(.caption2).foregroundStyle(statusColor(report.status))
                                }
                                Text(report.summary+" · "+report.endedAt.formatted(date:.abbreviated,time:.shortened))
                                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Agent 任务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.cancellationAction){Button("完成"){dismiss()}}}
            .safeAreaInset(edge:.bottom){if let issue=store.issue{Text(issue).font(.caption).foregroundStyle(.red).padding()}}
        }
    }
    private func statusColor(_ status:AgentTaskStatus)->Color {
        switch status {
        case .completed:return .green
        case .failed:return .orange
        case .cancelled:return .secondary
        }
    }
}

private struct AgentReportDetailView:View {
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
                Section("结果") {Text(result).font(.body).textSelection(.enabled)}
            }
            if let issue=report.issue,!issue.isEmpty {
                Section("问题") {Text(issue).font(.body).foregroundStyle(.red).textSelection(.enabled)}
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
                Section("步骤") {
                    ForEach(report.steps) { exchange in
                        AgentToolCallCard(step:step(exchange))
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
