import SwiftUI
import AICore

struct HomeAIContext {
    let title: String
    let document: String
}

struct HomeAIView: View {
    let context: HomeAIContext?
    @EnvironmentObject private var workspace: AIWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @State private var includeContext = false
    @State private var conversation: AIConversation?
    @State private var issue: String?
    @State private var settings = false

    var body: some View {
        Group {
            if let conversation {
                AIConversationView(session: conversation, onMaterial: { material in
                    begin(material, action: .explain, includeDocument: false)
                })
            } else {
                ZStack {
                    AppBackground()
                    NavigationStack {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 16) {
                                Text("问 AI").font(.largeTitle.bold())
                                TextField("输入问题", text: $question, axis: .vertical)
                                    .lineLimit(4...10)
                                    .font(.title3)
                                    .padding(18)
                                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                                    .submitLabel(.send)
                                    .onSubmit { start() }
                                if let context {
                                    Toggle("使用当前章节", isOn: $includeContext)
                                        .tint(AppTheme.accent)
                                        .padding(.horizontal, 4)
                                    Text(context.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                sendButton
                                if let issue {
                                    HStack(alignment:.top,spacing:10) {
                                        Image(systemName:"exclamationmark.triangle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.orange)
                                            .padding(.top,2)
                                        Text(issue)
                                            .font(.callout)
                                            .foregroundStyle(.secondary)
                                            .textSelection(.enabled)
                                            .frame(maxWidth:.infinity,alignment:.leading)
                                        Button("重试"){start()}
                                            .buttonStyle(.bordered)
                                            .controlSize(.small)
                                    }
                                    .padding(12)
                                    .background(Color.orange.opacity(0.08),in:RoundedRectangle(cornerRadius:16,style:.continuous))
                                    Button("AI 设置") { settings = true }
                                        .buttonStyle(.bordered)
                                }
                            }
                            .frame(maxWidth: 520)
                            .frame(maxWidth: .infinity)
                            .padding(24)
                        }
                        .scrollDismissesKeyboard(.interactively)
                        .navigationTitle("")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
                        .dismissKeyboardToolbar()
                    }
                }
            }
        }
        .sheet(isPresented: $settings) { AISettingsView() }
    }

    @ViewBuilder private var sendButton: some View {
        if #available(iOS 26.0, *) {
            Button("发送") { start() }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } else {
            Button("发送") { start() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func start() {
        let value = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        guard workspace.settings.profile(forImage: false) != nil else {
            issue = "尚未配置 AI 服务。"
            return
        }
        let include = includeContext && context != nil
        let material = AIMaterial(
            title: include ? (context?.title ?? "问 AI") : "问 AI",
            text: value,
            document: include ? (context?.document ?? "") : ""
        )
        begin(material, action: .home, includeDocument: include)
    }

    private func begin(_ material: AIMaterial, action: AISelectionAction, includeDocument: Bool) {
        do {
            let session = try workspace.conversation(for: material, action: action, includeDocument: includeDocument, autoSave: false)
            session.retry()
            conversation?.stop()
            conversation = session
            issue = nil
        } catch {
            conversation?.stop()
            conversation = nil
            issue = error.localizedDescription
        }
    }
}
