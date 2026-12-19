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
    @State private var detentPosition: PresentationDetent = .medium
    @FocusState private var typing: Bool
    var body:some View {
        ZStack {
            if let conversation=invocation.conversation {
                Group {
                    if invocation.compact, !expanded {
                        ReaderSelectionAnswerView(invocation: invocation, session: conversation,
                                                  onOpenSource: onOpenSource, onExpand: { expanded = true })
                    } else {
                        AIConversationView(session: conversation) { command in
                            dismiss()
                            ZhixuIntentBridge.deliver(command)
                        }
                    }
                }
                .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.985)),
                                        removal: .opacity))
            } else {
                NavigationStack {
                    ScrollView {
                        VStack(alignment:.leading,spacing:18) {
                            if invocation.preparing { ProgressView("正在读取选区与文章") }
                            else if let issue=invocation.issue {
                                Image(systemName:"exclamationmark.triangle").font(.largeTitle).foregroundStyle(AppTheme.dangerText)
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
                                .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: StudyAppearance.radiusSmallCard))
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
                                if invocation.action.hintTier != nil || invocation.hintLevel != nil {
                                    Text("提示层级会写入系统提示词，只有点击「发送」后才会请求 AI。")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .frame(maxWidth: 580, alignment: .leading)
                        .padding(20)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .background(AppTheme.pageBackground)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if invocation.material != nil && invocation.issue == nil && !invocation.preparing {
                            VStack(alignment: .leading, spacing: 6) {
                                if invocation.action.hintTier != nil || invocation.hintLevel != nil {
                                    hintMenu
                                } else if typing {
                                    HStack(spacing: 0) {
                                        Spacer(minLength: 0)
                                        KeyboardDismissButton { typing = false }
                                    }
                                }
                                AssistantComposer(title: composerTitle,
                                                  text: $invocation.comment,
                                                  sendLabel: startTitle,
                                                  canSend: true,
                                                  sendDisabled: invocation.preparing,
                                                  sending: false,
                                                  focus: $typing,
                                                  onSubmit: { start() })
                            }
                            .frame(maxWidth: 580)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity)
                            .background(AppTheme.pageBackground, ignoresSafeAreaEdges: .bottom)
                        }
                    }
                    .navigationTitle(invocation.action.title).navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("取消") { invocation.cancel(); dismiss() } }
                        if invocation.needsContextChoice, invocation.action.id == AISelectionAction.explainID {
                            ToolbarItem(placement: .primaryAction) {
                                Menu("讲解选项", systemImage: "ellipsis") {
                                    Button("以后直接讲解选区", systemImage: "bolt") {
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
        .animation(.snappy(duration: 0.36), value: invocation.conversation?.id)
        .presentationDetents(presentationDetents, selection: detentSelection)
        .presentationBackground(AppTheme.pageBackground)
        .presentationDragIndicator(invocation.conversation == nil ? .visible : .hidden)
        .task { automaticallyStart() }
        .onChange(of:invocation.preparing) { automaticallyStart() }
        .sheet(isPresented:$settings) { AISettingsView() }
    }

    private var usesLargeDetentOnly: Bool {
        if invocation.compact { return expanded }
        return invocation.conversation != nil
    }

    private var detentSelection: Binding<PresentationDetent> {
        Binding(get: {
            if usesLargeDetentOnly { return .large }
            return detentPosition == .large ? .large : .medium
        }, set: { newValue in
            guard !usesLargeDetentOnly else { return }
            detentPosition = newValue == .large ? .large : .medium
        })
    }

    private var presentationDetents: Set<PresentationDetent> {
        if invocation.compact { return expanded ? [.large] : [.medium, .large] }
        return invocation.conversation == nil ? [.medium, .large] : [.large]
    }

    private var composerTitle: String {
        let isCheck = invocation.hintLevel == .check
        if isCheck { return "写下你已经想到的步骤，或卡住的地方" }
        if invocation.action.id == AISelectionAction.explainID { return "附言（选填）" }
        return "补充问题（选填）"
    }

    private var hintMenu: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(AIHintTier.allCases) { tier in
                    Button {
                        invocation.hintLevel = tier
                    } label: {
                        if invocation.hintLevel == tier {
                            Label(tier.title, systemImage: "checkmark")
                        } else {
                            Text(tier.title)
                        }
                    }
                }
            } label: {
                Label(invocation.hintLevel?.title ?? "提示层级", systemImage: "lightbulb")
                    .lineLimit(1)
                    .foregroundStyle(invocation.hintLevel == nil ? Color.secondary : AppTheme.accentText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .studyChip(active: invocation.hintLevel != nil)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("提示层级")
            .accessibilityValue(invocation.hintLevel?.title ?? "不指定")
            if invocation.hintLevel != nil {
                Button {
                    invocation.hintLevel = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除提示层级")
            }
            Spacer(minLength: 0)
            if typing {
                KeyboardDismissButton { typing = false }
            }
        }
        .font(.caption)
    }
    private var startTitle: String {
        if invocation.action.hintTier != nil || invocation.hintLevel != nil { return "发送" }
        if invocation.action.id == AISelectionAction.explainID { return "开始讲解" }
        return "开始" + invocation.action.title
    }
    private func automaticallyStart() {
        if !invocation.preparing && !invocation.shouldReviewBeforeSending && invocation.issue == nil && invocation.conversation == nil { start() }
    }
    private func start() {
        typing = false
        withAnimation(.snappy(duration: 0.36)) {
            invocation.start { material,action,include in
                let tier = invocation.hintLevel
                let resolvedAction = tier?.action ?? action
                return try workspace.conversation(for:material,action:resolvedAction,includeDocument:include,
                                                  autoSave:invocation.autoSave, comment: invocation.comment,
                                                  reasoning: invocation.reasoning, compact: invocation.compact,
                                                  hintLevel: tier)
            }
        }
    }
}

struct ReaderSelectionAnswerView: View {
    @ObservedObject var invocation: AIInvocation
    @ObservedObject var session: AIConversation
    var onOpenSource: ((StudySource) -> Void)?
    var onExpand: () -> Void
    @EnvironmentObject private var workspace: AIWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var transcriptHeight: Double = 1
    @State private var renderingIssue: String?
    @State private var followUp = ""
    @State private var selectedHint: AIHintTier?
    @State private var nextSuggestions: [String] = []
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
                        .background(.quaternary.opacity(0.42), in: .rect(cornerRadius: StudyAppearance.radiusSmallCard))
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
                        Text(issue).font(.caption).foregroundStyle(AppTheme.dangerText)
                        Button("重试", systemImage: "arrow.clockwise") { session.retry() }
                            .font(.caption)
                            .buttonStyle(.bordered)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    if !session.running, !nextSuggestions.isEmpty {
                        AISuggestionList(title: "接下来可以问", suggestions: nextSuggestions) { text in
                            followUpWithSuggestion(text)
                        }
                        .transition(.opacity)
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
            .task(id: suggestionKey) { await refreshSuggestions() }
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
                if canOpenSource, let source = invocation.material?.source {
                    Button("查看原文", systemImage: "doc.text.magnifyingglass") {
                        onOpenSource?(source)
                    }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                Button("继续追问", systemImage: "text.bubble") { typing = true }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
    }

    private var followUpBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(AIHintTier.allCases) { tier in
                        Button {
                            selectedHint = tier
                            typing = true
                        } label: {
                            if selectedHint == tier {
                                Label(tier.title, systemImage: "checkmark")
                            } else {
                                Text(tier.title)
                            }
                        }
                    }
                    if selectedHint != nil {
                        Divider()
                        Button("不指定提示层级", systemImage: "minus.circle") { selectedHint = nil }
                    }
                } label: {
                    Label(selectedHint?.title ?? "提示层级", systemImage: "lightbulb")
                        .foregroundStyle(selectedHint == nil ? Color.secondary : AppTheme.accentText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .studyChip(active: selectedHint != nil)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(session.running)
                .accessibilityLabel("提示层级")
                .accessibilityValue(selectedHint?.title ?? "不指定")
                if let selectedHint {
                    Text("发送时作为系统提示")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Button {
                        self.selectedHint = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("清除提示层级")
                    .accessibilityValue(selectedHint.title)
                }
                Spacer(minLength: 0)
                if typing {
                    KeyboardDismissButton { typing = false }
                }
            }
            .font(.caption)
            AssistantComposer(title: "继续追问，或写下你的思路",
                              text: $followUp,
                              sendLabel: "发送",
                              canSend: !followUp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedHint != nil,
                              sendDisabled: session.running || (followUp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && selectedHint == nil),
                              sending: session.running,
                              focus: $typing,
                              onSubmit: { sendFollowUp() })
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(AppTheme.pageBackground)
    }

    private func sendFollowUp() {
        let value = followUp.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !session.running, !value.isEmpty || selectedHint != nil else { return }
        let content = value.isEmpty ? "请按所选提示层级继续回答。" : value
        session.followUp(content, hintLevel: selectedHint)
        followUp = ""
        selectedHint = nil
        typing = false
    }

    private var suggestionKey: String {
        let profile = workspace.settings.suggestionProfile()?.id.uuidString ?? "none"
        return [
            profile,
            session.id.uuidString,
            session.currentVersion?.id.uuidString ?? "-",
            session.currentVersion?.status.rawValue ?? "-",
            session.running ? "running" : "idle",
            invocation.material?.source?.path ?? "-"
        ].joined(separator: "|")
    }

    private func refreshSuggestions() async {
        guard workspace.settings.suggestionProfile() != nil, !session.running else {
            nextSuggestions = []
            return
        }
        let material = invocation.material
        let excerpt = [material?.text, session.answer].compactMap { $0 }.joined(separator: "\n\n")
        guard !excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            nextSuggestions = []
            return
        }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let recent = session.chatTurns.filter { $0.role == .user }.map(\.text)
        let input = AIQuestionSuggestionInput(title: material?.title ?? session.title,
                                              excerpt: String(excerpt.prefix(6_000)),
                                              recentQuestions: recent,
                                              latestQuestion: session.record.question,
                                              latestAnswer: session.answer)
        let found = await AIQuestionSuggester.suggestions(from: workspace.settings,
                                                          key: { try workspace.key(for: $0) },
                                                          input: input)
        guard !Task.isCancelled, !session.running else { return }
        withAnimation(.easeInOut(duration: 0.2)) { nextSuggestions = found }
    }

    private func followUpWithSuggestion(_ text: String) {
        guard !session.running else { return }
        session.followUp(text)
        typing = false
    }
}
