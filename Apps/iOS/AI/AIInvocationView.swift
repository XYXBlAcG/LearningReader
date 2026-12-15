import SwiftUI
import AICore

struct AIInvocationView: View {
    @ObservedObject var invocation:AIInvocation
    var onOpenSource: ((StudySource) -> Void)? = nil
    @EnvironmentObject private var workspace:AIWorkspace
    @EnvironmentObject private var toast:ToastCenter
    @Environment(\.dismiss) private var dismiss
    @State private var settings=false
    @State private var expanded=false
    var body:some View {
        Group {
            if let conversation=invocation.conversation {
                if invocation.compact, !expanded {
                    ReaderSelectionAnswerView(invocation: invocation, session: conversation,
                                              onOpenSource: onOpenSource, onExpand: { expanded = true })
                } else {
                    AIConversationView(session: conversation) { command in
                        dismiss()
                        ZhixuIntentBridge.deliver(command)
                    }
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
                                if invocation.requestsComment || invocation.action.id == AISelectionAction.explainID {
                                    VStack(alignment: .leading, spacing: 7) {
                                        Text(invocation.action.hintTier == .check ? "你的思路" : "附言（选填）")
                                            .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                                        AssistantTextInput(title: invocation.action.hintTier == .check
                                                           ? "写下你已经想到的步骤，或卡住的地方"
                                                           : "你想具体问什么？",
                                                           text: $invocation.comment, lines: 2...5)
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
                            Button(startTitle) {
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
        .presentationDetents(presentationDetents)
        .presentationBackground(Color(uiColor: .systemBackground))
        .presentationDragIndicator(invocation.conversation == nil ? .visible : .hidden)
        .task { automaticallyStart() }
        .onChange(of:invocation.preparing) { automaticallyStart() }
        .sheet(isPresented:$settings) { AISettingsView() }
    }

    private var presentationDetents: Set<PresentationDetent> {
        if invocation.compact { return expanded ? [.large] : [.medium, .large] }
        return invocation.conversation == nil ? [.medium, .large] : [.large]
    }
    private var startTitle: String {
        if invocation.action.id == AISelectionAction.explainID { return "开始讲解" }
        if let tier = invocation.action.hintTier {
            return tier == .full ? "开始完整讲解" : tier.title
        }
        return "开始" + invocation.action.title
    }
    private func automaticallyStart() {
        if !invocation.preparing && !invocation.shouldReviewBeforeSending && invocation.issue == nil && invocation.conversation == nil { start() }
    }
    private func start() {
        invocation.start { material,action,include in
            try workspace.conversation(for:material,action:action,includeDocument:include,
                                       autoSave:invocation.autoSave, comment: invocation.comment,
                                       reasoning: invocation.reasoning, compact: invocation.compact)
        }
    }
}

struct ReaderSelectionAnswerView: View {
    @ObservedObject var invocation: AIInvocation
    @ObservedObject var session: AIConversation
    var onOpenSource: ((StudySource) -> Void)?
    var onExpand: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var transcriptHeight: Double = 1
    @State private var renderingIssue: String?
    @State private var followUp = ""
    @FocusState private var typing: Bool

    private var canOpenSource: Bool {
        guard let source = invocation.material?.source,
              !source.courseID.isEmpty, source.kind != "html", !source.path.isEmpty else { return false }
        return onOpenSource != nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let material = invocation.material {
                        VStack(alignment: .leading, spacing: 5) {
                            Label(material.title, systemImage: "quote.opening")
                                .font(.subheadline.weight(.semibold)).lineLimit(2)
                            FormulaSummary(source: material.text)
                                .font(.callout).lineLimit(4).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(.quaternary.opacity(0.42), in: .rect(cornerRadius: 14))
                    }
                    if session.running, session.answer.isEmpty {
                        AIProgressRow(startedAt: nil, thinking: session.thinking, answerEmpty: true,
                                      thoughtCompleted: session.thoughtCompleted, onStop: { session.stop() })
                    }
                    MarkdownContentView(markdown: session.answer, streaming: session.running,
                                        onHeight: { transcriptHeight = $0 },
                                        onIssue: { renderingIssue = $0 })
                        .frame(height: max(1, transcriptHeight))
                        .accessibilityLabel("解答")
                    if session.running, !session.answer.isEmpty {
                        AIProgressRow(startedAt: nil, thinking: session.thinking, answerEmpty: false,
                                      thoughtCompleted: session.thoughtCompleted, onStop: { session.stop() })
                    }
                    if let issue = session.issue ?? renderingIssue {
                        Text(issue).font(.caption).foregroundStyle(.orange)
                        Button("重试", systemImage: "arrow.clockwise") { session.retry() }
                            .font(.caption)
                            .buttonStyle(.bordered)
                    }
                    actionBar
                }
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AppTheme.pageBackground)
            .safeAreaInset(edge: .bottom, spacing: 0) { followUpBar }
            .navigationTitle(session.actionTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("继续阅读") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("展开对话", systemImage: "arrow.up.left.and.arrow.down.right") { onExpand() }
                        .accessibilityLabel("展开完整对话")
                }
            }
        }
    }

    private var actionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if session.currentHintLevel != .full, session.canRequestHint {
                    Button("完整讲解", systemImage: "book") { session.requestHint(.full) }
                        .buttonStyle(.bordered)
                }
                if session.canRequestHint {
                    Menu {
                        ForEach(AIHintTier.allCases.filter { $0 != .full }) { tier in
                            Button(tier.title) {
                                let attempt = followUp.trimmingCharacters(in: .whitespacesAndNewlines)
                                session.requestHint(tier, attempt: tier == .check ? attempt : nil)
                            }
                        }
                    } label: {
                        Label("分级提示", systemImage: "lightbulb")
                    }
                    .buttonStyle(.bordered)
                }
                if canOpenSource, let source = invocation.material?.source {
                    Button("查看原文", systemImage: "doc.text.magnifyingglass") {
                        onOpenSource?(source)
                    }
                    .buttonStyle(.bordered)
                }
                Button("继续追问", systemImage: "text.bubble") { typing = true }
                    .buttonStyle(.bordered)
            }
        }
    }

    private var followUpBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            AssistantTextInput(title: "继续追问，或写下你的思路", text: $followUp, lines: 1...3)
                .focused($typing)
            Button("发送", systemImage: "arrow.up.circle.fill") { sendFollowUp() }
                .labelStyle(.iconOnly)
                .font(.title2)
                .disabled(session.running || followUp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("发送追问")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func sendFollowUp() {
        let value = followUp.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !session.running else { return }
        session.followUp(value)
        followUp = ""
        typing = false
    }
}
