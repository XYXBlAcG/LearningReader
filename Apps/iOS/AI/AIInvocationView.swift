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
                    ScrollView {
                        VStack(alignment:.leading,spacing:18) {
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
                                VStack(alignment: .leading, spacing: 6) {
                                    Label(material.title, systemImage: "quote.opening")
                                        .font(.subheadline.weight(.semibold)).lineLimit(2)
                                    FormulaSummary(source: material.text)
                                        .font(.callout).lineLimit(5).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 14))
                                if invocation.needsContextChoice {
                                    Picker("发送给 AI 的内容", selection: $invocation.includeDocument) {
                                        Text("仅选区").tag(false)
                                        Text("整篇文章").tag(true)
                                    }
                                    .pickerStyle(.segmented)
                                } else if invocation.action.id == AISelectionAction.explainID {
                                    Label(invocation.includeDocument ? "包含整篇文章" : "仅发送选区", systemImage: "doc.text")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                                if invocation.action.id == AISelectionAction.explainID {
                                    VStack(alignment: .leading, spacing: 7) {
                                        Text("附言（选填）").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                                        AssistantTextInput(title: "你想具体问什么？", text: $invocation.comment, lines: 2...5)
                                            .submitLabel(.send)
                                            .onSubmit { start() }
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: 580, alignment: .leading)
                        .padding(20)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .background(AppTheme.pageBackground)
                    .safeAreaInset(edge: .bottom) {
                        if invocation.material != nil && invocation.issue == nil && !invocation.preparing {
                            Button(invocation.action.id == AISelectionAction.explainID ? "开始讲解" : "开始" + invocation.action.title) {
                                start()
                            }
                            .buttonStyle(.glassProminent)
                            .controlSize(.large)
                            .tint(AppTheme.accent)
                            .padding(14)
                        }
                    }
                    .navigationTitle(invocation.action.title).navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("取消") { invocation.cancel(); dismiss() } }
                        if invocation.needsContextChoice, invocation.action.id == AISelectionAction.explainID {
                            ToolbarItem(placement: .primaryAction) {
                                Menu("讲解选项", systemImage: "ellipsis") {
                                    Button("以后直接讲解选区") {
                                        var settings = workspace.settings
                                        settings.askForContext = false
                                        settings.includeDocumentByDefault = false
                                        workspace.update(settings)
                                        invocation.includeDocument = false
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .presentationDetents(invocation.conversation == nil ? [.medium, .large] : [.large])
        .presentationBackground(Color(uiColor: .systemBackground))
        .presentationDragIndicator(invocation.conversation == nil ? .visible : .hidden)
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
