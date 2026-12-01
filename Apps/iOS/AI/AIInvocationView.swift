import SwiftUI
import AICore

struct AIInvocationView: View {
    @ObservedObject var invocation:AIInvocation
    @EnvironmentObject private var workspace:AIWorkspace
    @EnvironmentObject private var toast:ToastCenter
    @Environment(\.dismiss) private var dismiss
    @State private var settings=false
    var body:some View {
        Group {
            if let conversation=invocation.conversation {
                AIConversationView(session: conversation) { command in
                    dismiss()
                    ZhixuIntentBridge.deliver(command)
                }
            } else {
                NavigationStack {
                    VStack(alignment:.leading,spacing:20) {
                        if invocation.preparing { ProgressView("正在读取选区与文章") }
                        else if let issue=invocation.issue {
                            Image(systemName:"exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                            HStack(alignment:.top,spacing:12) {
                                Text(issue)
                                    .textSelection(.enabled)
                                    .frame(maxWidth:.infinity,alignment:.leading)
                                if invocation.material != nil {
                                    Button("重试") { start() }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                }
                            }
                            Button("复制诊断") {
                                UIPasteboard.general.string = invocation.action.title + "\n" + issue
                                toast.show("已复制诊断", icon: QuestionActionIcon.copy.symbol)
                            }
                            Button("AI 设置") { settings=true }
                        } else if let material=invocation.material {
                            Text(material.title).font(.headline).lineLimit(2)
                            Text(material.text).font(.callout).lineLimit(5).foregroundStyle(.secondary)
                            if invocation.needsContextChoice {
                                Toggle("使用整篇文章作为上下文",isOn:$invocation.includeDocument)
                            }
                            if invocation.action.id == AISelectionAction.explainID {
                                TextField("你想具体问什么（可留空）", text: $invocation.comment, axis: .vertical)
                                    .lineLimit(1...4)
                                    .textFieldStyle(.roundedBorder)
                            }
                            Button("开始"+invocation.action.title) { start() }.buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(24).frame(maxWidth:.infinity,maxHeight:.infinity)
                    .background(AppTheme.pageBackground)
                    .navigationTitle(invocation.action.title).navigationBarTitleDisplayMode(.inline)
                    .toolbarBackground(AppTheme.pageBackground,for:.navigationBar)
                    .toolbarBackground(.visible,for:.navigationBar)
                    .toolbar { ToolbarItem(placement:.cancellationAction) { Button("取消") { invocation.cancel();dismiss() } } }
                }
            }
        }
        .task { automaticallyStart() }
        .onChange(of:invocation.preparing) { automaticallyStart() }
        .sheet(isPresented:$settings) { AISettingsView() }
    }
    private func automaticallyStart() {
        if !invocation.preparing && !invocation.shouldReviewBeforeSending && invocation.issue == nil && invocation.conversation == nil { start() }
    }
    private func start() {
        invocation.start { material,action,include in try workspace.conversation(for:material,action:action,includeDocument:include,autoSave:invocation.autoSave, comment: invocation.comment) }
    }
}
