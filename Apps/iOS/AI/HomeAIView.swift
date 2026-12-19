import SwiftUI
import UIKit
import AICore
import Combine
import LearningCore
import PracticeCore
import UniformTypeIdentifiers

struct HomeAIContext {
    let title: String
    let document: String
    let source: StudySource

    init?(snapshot: CourseSnapshot?, location: LearningLocation) {
        guard let document = snapshot?.course.documents.first(where: { $0.kind.rawValue == location.kind && $0.path == location.path }),
              !document.source.isEmpty else { return nil }
        title = location.title
        self.document = document.source
        source = .init(courseID: location.courseID, kind: location.kind, path: location.path, courseKey: location.courseKey)
    }
}

struct HomeAIView: View {
    let context: HomeAIContext?
    var showsClose = true
    var onClose: (() -> Void)? = nil
    var temporary = false
    var presentedSession: AIConversation?
    var hubTab: Binding<AssistantTab>? = nil
    var onOpenHistory: (() -> Void)? = nil
    var onHandoffToAgent: ((String) -> Void)? = nil
    var onOpenCitation: ((AICitationSource) -> Void)? = nil
    @EnvironmentObject private var workspace: AIWorkspace
    @EnvironmentObject private var library: StudyWorkspace
    @EnvironmentObject private var practice: PracticeWorkspace
    @EnvironmentObject private var toast: ToastCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.hubBottomInset) private var hubBottomInset
    @State private var question = ""
    @State private var pendingHint: AIHintTier?
    @State private var includeContext = true
    @StateObject private var local = TemporaryAIChat()
    @ObservedObject private var relay = AssistantRelayClient.shared
    @State private var relayFallbackResult: AssistantRelayResult?
    @State private var relayError: String?
    @State private var choosingRelayFolder = false
    @State private var showsRelayLink = false
    private var conversation: AIConversation? {
        temporary ? local.session : (viewingOriginal ? presentedSession : nil) ?? workspace.homeConversation
    }
    private var visibleConversation: AIConversation? { choosingNew ? nil : conversation }
    @State private var choosingNew = false
    @State private var showingOriginal = false
    @State private var update = 0
    @ObservedObject private var tasks = AssistantBackgroundTasks.shared
    @State private var studyItemTask: UUID?
    @State private var generatedStudyItems: AssistantStudyItems?
    private var studyItemActivity: AssistantBackgroundTasks.Activity? { tasks.activities.first { $0.id == studyItemTask } }
    private var generatingStudyItems: Bool { studyItemActivity?.state.isActive == true }
    @State private var issue: String?
    @State private var settings = false
    @State private var attachments = AIAttachmentDraft()
    @State private var attachmentIssue: String?
    @State private var quickPhoto: AIImageSource?
    @State private var quote: String?
    @State private var showTemporary = false
    @FocusState private var typing: Bool
    @State private var renderingIssue: String?
    @State private var transcriptHeight: Double = 1
    @State private var runStartedAt: Date?
    @State private var showsContext = false
    @State private var quickNumbers: [Int] = []
    @State private var quickQuestion: Int?
    @State private var nextSuggestions: [String] = []
    @AppStorage(AIAskReasoning.storageKey) private var askReasoningRaw = AIAskReasoning.defaultSelection.rawValue
    @AppStorage(AIAskReasoning.explicitKey) private var askReasoningExplicit = false

    private var embedded: Bool { hubTab != nil }
    private var askProfile: AIProfile? { workspace.settings.profile(forImage: false) }
    private var reasoningProfile: AIProfile? { visibleConversation?.profile ?? askProfile }
    private var askReasoning: AIAskReasoning { .resolved(rawValue: askReasoningRaw, for: reasoningProfile) }
    private var reasoningIsExplicit: Bool { askReasoningExplicit && reasoningProfile != nil }

    var body: some View {
        let _ = update
        return NavigationStack {
            navigationWithRelayLifecycle
        }
    }

    private var navigationChrome: some View {
        conversationBody
            .overlay(alignment: .topTrailing) {
                if embedded { chatActions.padding(.top, 8).padding(.trailing, 14) }
            }
            .background(AppTheme.pageBackground.ignoresSafeArea())
            .navigationTitle(temporary ? "临时对话" : "问 AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(AppTheme.pageBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar(embedded ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                if !embedded, showsClose {
                    ToolbarItem(placement: .cancellationAction) { Button("完成") { close() } }
                }
                if !embedded {
                    ToolbarItem(placement: .primaryAction) { menu }
                }
            }
    }

    private var navigationWithRelayLifecycle: some View {
        relayChangeModifiers(relaySheetModifiers(navigationChrome))
    }

    private func relaySheetModifiers<Content: View>(_ content: Content) -> some View {
        content
            .sheet(isPresented: $settings) { AISettingsView() }
            .sheet(isPresented: $showsRelayLink) {
                MacRelayLinkSheet(relay: relay, onChooseFolder: {
                    showsRelayLink = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { choosingRelayFolder = true }
                }, onDismiss: { showsRelayLink = false })
            }
            .sheet(isPresented: $showTemporary) { HomeAIView(context: context, temporary: true) }
            .sheet(isPresented: $showingOriginal) {
                if let session = visibleConversation {
                    NavigationStack {
                        StudyComparisonView(question: session.record.question, image: session.record.initial.image) {
                            MarkdownContentView(markdown: session.answer)
                        }
                        .navigationTitle("题目与讲解")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("完成") { showingOriginal = false } }
                    }
                }
            }
            .sheet(isPresented: Binding(get: { generatedStudyItems != nil }, set: { if !$0 { generatedStudyItems = nil } })) {
                if let generatedStudyItems { GeneratedStudyItemsView(items: generatedStudyItems.items, source: generatedStudyItems.source) }
            }
            .fileImporter(isPresented: $choosingRelayFolder, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let url):
                    do {
                        try relay.chooseFolder(url)
                        toast.show("已设置 Mac 接力文件夹", icon: "desktopcomputer")
                        Task { await relay.poll() }
                    } catch { relayError = error.localizedDescription }
                case .failure(let error):
                    relayError = error.localizedDescription
                }
            }
            .alert("Mac 接力", isPresented: Binding(
                get: { relayError != nil },
                set: { if !$0 { relayError = nil } }
            )) {
                Button("知道了") { relayError = nil }
            } message: {
                Text(relayError ?? "")
            }
            .sheet(item: $relayFallbackResult) { result in
                NavigationStack {
                    MarkdownContentView(markdown: result.markdown ?? "")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .ignoresSafeArea(edges: .bottom)
                        .navigationTitle(result.title ?? "Mac 的回答")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("完成") { relayFallbackResult = nil }
                            }
                        }
                }
            }
    }

    private func relayChangeModifiers<Content: View>(_ content: Content) -> some View {
        content
            .onChange(of: studyItemActivity?.state) { _, state in
                if state == .complete, let id = studyItemTask {
                    generatedStudyItems = try? AssistantResultStore.shared.load(AssistantStudyItems.self, id: id)
                }
            }
            .task {
                if !temporary && presentedSession == nil { workspace.restoreHomeConversation() }
                if !temporary {
                    await relay.poll()
                    relay.refreshFolderName()
                    importRelayResults(relay.unreadResults)
                }
            }
            .onReceive(relay.$unreadResults) { if !temporary { importRelayResults($0) } }
            .onChange(of: visibleConversation?.running) { _, running in
                if running != true, !temporary { importRelayResults(relay.unreadResults) }
            }
            .onChange(of: workspace.homeConversation?.id) { _, id in
                guard embedded else { return }
                if id == nil {
                    choosingNew = true
                } else {
                    choosingNew = false
                    viewingOriginal = false
                }
                resetComposer()
            }
            .onReceive(visibleConversation?.objectWillChange.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()) {
                update &+= 1
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, !temporary { Task { await relay.poll() } }
                if !temporary && phase != .active {
                    workspace.flushHomeConversation()
                    if let conversation { library.flush(conversation.id) }
                }
            }
            .onDisappear {
                if temporary { local.close() }
                else {
                    workspace.flushHomeConversation()
                    if let conversation { library.flush(conversation.id) }
                }
            }
    }

    private var conversationBody: some View {
        VStack(spacing: 0) {
            Group {
                if let session = visibleConversation { chat(session).id(session.id) }
                else { emptyState }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            composer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .task(id: suggestionKey) { await refreshSuggestions() }
    }

    private var suggestionKey: String {
        let profile = workspace.settings.suggestionProfile()?.id.uuidString ?? "none"
        let session = visibleConversation
        return [
            profile,
            session?.id.uuidString ?? "empty",
            session?.currentVersion?.id.uuidString ?? "-",
            session?.currentVersion?.status.rawValue ?? "-",
            session?.running == true ? "running" : "idle",
            quickQuestion.map(String.init) ?? "-",
            context?.source.path ?? "-",
            includeContext ? "ctx" : "noctx"
        ].joined(separator: "|")
    }

    private func suggestionInput(for session: AIConversation?) -> AIQuestionSuggestionInput {
        let baseTitle = session?.title ?? context?.title ?? "问 AI"
        let title = baseTitle + (quickQuestion.map { " · 第 \($0) 题" } ?? "")
        let excerpt: String
        if let session {
            excerpt = session.record.initial.text + "\n" + session.answer
        } else {
            excerpt = (includeContext ? context?.document : nil) ?? ""
        }
        let recent = session?.chatTurns.filter { $0.role == .user }.map(\.text) ?? []
        return AIQuestionSuggestionInput(title: title, excerpt: String(excerpt.prefix(6_000)),
                                         recentQuestions: recent,
                                         latestQuestion: session?.record.question,
                                         latestAnswer: session?.answer)
    }

    private func refreshSuggestions() async {
        guard workspace.settings.suggestionProfile() != nil else {
            nextSuggestions = []
            return
        }
        let session = visibleConversation
        guard session?.running != true else {
            nextSuggestions = []
            return
        }
        let input = suggestionInput(for: session)
        guard !input.excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            nextSuggestions = []
            return
        }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let found = await AIQuestionSuggester.suggestions(from: workspace.settings,
                                                          key: { try workspace.key(for: $0) },
                                                          input: input)
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 0.2)) { nextSuggestions = found }
    }

    @State private var viewingOriginal = true



    private func viewingConversation() {
        choosingNew = false
        viewingOriginal = true
        resetComposer()
    }

    private func chat(_ session: AIConversation) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let image = session.record.initial.image {
                        AIOriginalImage(image: image) { showingOriginal = true }
                    }
                    MarkdownContentView(markdown: "", turns: session.chatTurns, followsOutput: true, streaming: session.running,
                                        onHeight: { transcriptHeight = $0 }, onIssue: { renderingIssue = $0 },
                                        onQuote: selectQuote, acceptsQuiz: true,
                                        quizResponseComplete: session.currentVersion?.status == .complete,
                                        quizHistory: quizHistory(session.id),
                                        onQuizAnswer: { record in
                                            guard !temporary else { return }
                                            practice.saveChoices([record], source: StudySource(courseID: session.record.source?.courseID ?? "",
                                                kind: "aiChoice", path: session.id.uuidString))
                                        })
                        .id(session.id)
                        .frame(height: max(1, transcriptHeight))
                    relayPendingCards(for: session.id)
                    if session.running {
                        AIProgressRow(startedAt: runStartedAt, thinking: session.thinking, answerEmpty: session.answer.isEmpty,
                                      thoughtCompleted: session.thoughtCompleted, onStop: { session.stop() })
                    }
                    if session.currentVersion?.status == .complete, session.answer.contains(AIQuiz.fence),
                       AIQuiz.parse(session.answer, complete: true).invalid {
                        Button("重新生成可作答版本", systemImage: "arrow.clockwise") { send(AIPracticePrompts.repairChoices) }
                            .buttonStyle(.bordered)
                    }
                    status(session)
                    if !session.running, !nextSuggestions.isEmpty {
                        AISuggestionList(title: "猜你想接着问", suggestions: nextSuggestions) { text in
                            send(text)
                        }
                        .transition(.opacity)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.top, embedded ? 52 : 16)
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .modifier(AssistantAutoFollow(revision: session.currentVersion?.id, bottomID: "bottom", proxy: proxy))
            .onChange(of: session.running) { _, running in
                runStartedAt = running ? .now : nil
            }
            .onAppear {
                if session.running, runStartedAt == nil { runStartedAt = Date() }
            }
        }
    }

    @ViewBuilder private func status(_ session: AIConversation) -> some View {
        if session.canContinueHint {
            Button("继续完整讲解", systemImage: "lightbulb") { session.continueExplanation() }
                .buttonStyle(.bordered)
        }
        if !session.citations.isEmpty {
            DisclosureGroup("来源") {
                Text("以下编号对应课程原文段落；未标注编号的内容由 AI 补充，请对照原文核实。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                ForEach(session.citations) { source in
                    Button {
                        if let onOpenCitation, source.canOpen {
                            onOpenCitation(source)
                        } else {
                            UIPasteboard.general.string = [source.path, source.title].filter { !$0.isEmpty }.joined(separator: "\n")
                            toast.show("已复制来源", icon: QuestionActionIcon.copy.symbol)
                        }
                    } label: {
                        LabeledContent(source.title, value: source.canOpen ? "[\(source.id)]  原文 ›" : "[\(source.id)]")
                    }.buttonStyle(.plain)
                }
            }.font(.caption)
        }
        if generatingStudyItems { ProgressView("正在整理闪卡与题目").font(.caption) }
        if let problem = studyItemActivity?.issue { messageRow(problem, icon: "exclamationmark.triangle", tint: AppTheme.dangerText) }
        if let issue = session.issue {
            messageRow(issue, icon: "exclamationmark.triangle.fill", tint: AppTheme.dangerText, retry: { session.retry() })
        }
        if let renderingIssue {
            messageRow(renderingIssue, icon: "exclamationmark.triangle", tint: AppTheme.dangerText)
        }
        if let issue {
            messageRow(issue, icon: "exclamationmark.triangle.fill", tint: AppTheme.dangerText, retry: { send() })
        }
    }

    private var emptyState: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("今天想弄懂什么？")
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    Text("可以直接提问，也可以从下面的问题开始。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if workspace.settings.profiles.isEmpty {
                    Button { settings = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "sparkles")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(AppTheme.accentText)
                                .frame(width: 40, height: 40)
                                .background(AppTheme.accentSurface, in: Circle())
                            VStack(alignment: .leading, spacing: 3) {
                                Text("先连接一个文字模型").font(.callout.weight(.semibold))
                                Text("配置服务、API Key 和模型 ID 后即可开始讲解。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: StudyAppearance.radiusNested))
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                }
                if quickNumbers.count >= 2 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            quickQuestionButton("本节", number: nil)
                            ForEach(quickNumbers, id: \.self) { number in
                                quickQuestionButton("第 \(number) 题", number: number)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                AISuggestionList(title: nextSuggestions.isEmpty ? nil : "猜你想问",
                                 suggestions: nextSuggestions.isEmpty ? quickSuggestions : nextSuggestions) { text in
                    send(text)
                }
                relayPendingCards(for: nil)
                if let issue {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(AppTheme.dangerText).padding(.top, 2)
                        Text(issue).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        Spacer(minLength: 0)
                        Button("AI 设置") { settings = true }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, embedded ? 52 : 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .task(id: context?.source.path) {
            let numbers = AIQuickQuestions.questionNumbers(in: context?.document ?? "",
                                                           title: context?.title ?? "",
                                                           path: context?.source.path ?? "")
            quickNumbers = numbers
            if let quickQuestion, !numbers.contains(quickQuestion) { self.quickQuestion = nil }
        }
    }

    private var quickSuggestions: [String] {
        AIQuickQuestions.suggestions(questionNumbers: quickNumbers, selected: quickQuestion)
    }

    private func quickQuestionButton(_ title: String, number: Int?) -> some View {
        let active = quickQuestion == number
        return Button {
            quickQuestion = number
        } label: {
            Text(title)
                .font(.callout.weight(active ? .semibold : .regular))
                .foregroundStyle(active ? AppTheme.accentText : Color.primary)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .studyChip(active: active)
                .studyHitArea()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(number.map { "针对第 \($0) 题提问" } ?? "针对本节提问")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func quizHistory(_ sessionID: UUID) -> [String: [ChoicePracticeAttempt]] {
        guard !temporary else { return [:] }
        return practice.items.reduce(into: [:]) { history, item in
            if let source = item.source, source.kind == "aiChoice", source.path == sessionID.uuidString, let record = item.choice {
                history[source.anchor] = record.attempts
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            AIAttachmentTray(draft: $attachments, issue: attachmentIssue, disabled: visibleConversation?.running == true)
            AssistantComposer(title: visibleConversation == nil ? "输入问题" : "继续追问",
                              text: $question,
                              sendLabel: "发送",
                              canSend: hasComposerContent,
                              sendDisabled: sendDisabled,
                              sending: attachments.loading || visibleConversation?.running == true,
                              focus: $typing,
                              sendMenuItems: temporary ? [] : sendMenuItems,
                              onSubmit: { send() }) {
                HStack(spacing: 0) {
                    AIAttachmentAddMenu(draft: $attachments, disabled: visibleConversation?.running == true,
                                        issue: $attachmentIssue)
                    if visibleConversation != nil {
                        Button {
                            quickPhoto = .camera
                        } label: {
                            Image(systemName: "camera")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(Color.secondary)
                                .frame(width: 34, height: 34)
                                .contentShape(Rectangle())
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("继续拍一张")
                        .accessibilityHint("拍照并添加到当前对话")
                        .disabled(visibleConversation?.running == true || attachments.loading)
                    }
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            contextChip
                            reasoningChip
                            hintChip
                        }
                    }
                    if typing {
                        KeyboardDismissButton { typing = false }
                    }
                }
                AIQuotePreview(quote: $quote)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: 720)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .tint(AppTheme.primaryFill)
        .background(AppTheme.pageBackground, ignoresSafeAreaEdges: .bottom)
        .sheet(item: $quickPhoto) { value in
            AIPhotoFlow(source: value, purpose: .attachment) { image in
                attachments.image = image
                attachmentIssue = nil
                quickPhoto = nil
            }
        }
    }

    private var hasComposerContent: Bool {
        !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty || quote != nil
            || (visibleConversation != nil && pendingHint != nil)
    }

    private var sendDisabled: Bool {
        attachments.loading || visibleConversation?.running == true || (visibleConversation?.answer.isEmpty ?? false)
    }

    private var sendMenuItems: [AssistantSendMenuItem] {
        [
            AssistantSendMenuItem(title: "交给 Mac 回答", systemImage: "desktopcomputer",
                                  disabled: macSendDisabled || !attachments.isEmpty
                                      || visibleConversation?.record.initial.image != nil) { sendToMac() },
            AssistantSendMenuItem(title: "Mac 接力设置与状态…", systemImage: "gearshape") {
                showsRelayLink = true
            },
            AssistantSendMenuItem(title: "选择 Mac 接力文件夹…", systemImage: "folder") {
                choosingRelayFolder = true
            }
        ]
    }

    private var macSendDisabled: Bool {
        let empty = question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hintOnly = visibleConversation != nil && pendingHint != nil
        return (empty && !hintOnly) || attachments.loading || visibleConversation?.running == true
            || (visibleConversation?.answer.isEmpty ?? false)
    }

    private var hintChip: some View {
        HStack(spacing: 4) {
            Menu {
                Picker("提示层级", selection: $pendingHint) {
                    Text("不指定").tag(nil as AIHintTier?)
                    ForEach(AIHintTier.allCases) { tier in
                        Text(tier.title).tag(Optional(tier))
                    }
                }
            } label: {
                Label(pendingHint?.title ?? "提示层级", systemImage: "lightbulb")
                    .lineLimit(1)
                    .foregroundStyle(pendingHint == nil ? Color.secondary : AppTheme.accentText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .studyChip(active: pendingHint != nil)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("提示层级")
            .accessibilityValue(pendingHint?.title ?? "不指定")
            if let pendingHint {
                Button { self.pendingHint = nil } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除提示层级")
                .accessibilityValue(pendingHint.title)
            }
        }
    }

    private var relayChipText: String {
        if !relay.isConfigured {
            return relay.folderIssue != nil ? "接力文件夹不可用" : "连接 Mac"
        }
        if relay.pendingCount > 0 {
            return (relay.macOnline ? "Mac 在线" : "Mac 离线") + " \(relay.pendingCount) 个进行中"
        }
        return relay.macOnline ? "Mac 在线" : "Mac 离线"
    }

    @ViewBuilder private func relayPendingCards(for conversationID: UUID?) -> some View {
        let tasks = relay.pendingTasks.filter { task in
            guard task.mode == "answer" else { return false }
            if let conversationID { return task.conversationID == conversationID.uuidString }
            return (task.conversationID ?? "").isEmpty
        }.sorted { $0.createdAt < $1.createdAt }
        if !tasks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(tasks) { task in
                    MacAnswerPendingCard(task: task, progress: relay.progress[task.id], online: relay.macOnline) {
                        relay.cancelTask(task.id)
                    }
                }
            }
        }
    }

    @ViewBuilder private var contextChip: some View {
        if context != nil || contextStatus != "未带入本节" {
            let chapter = visibleConversation?.record.initial.chapter
            let location = visibleConversation == nil ? context?.source : (chapter?.source ?? visibleConversation?.record.source)
            Button {
                showsContext = true
            } label: {
                Label(visibleConversation == nil && includeContext
                        ? "已带入本节「\(context?.title ?? "")」"
                        : contextStatus, systemImage: "doc.text")
                    .lineLimit(1)
                    .foregroundStyle(visibleConversation == nil && includeContext ? AppTheme.accentText : Color.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .studyChip(active: visibleConversation == nil && includeContext)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("查看章节上下文")
            .popover(isPresented: $showsContext) {
                VStack(alignment: .leading, spacing: 12) {
                    if visibleConversation == nil {
                        Toggle("带入本节", isOn: $includeContext)
                        if let context { Text(context.title).font(.headline) }
                    } else { Text(contextStatus).font(.headline) }
                    if let location { Text(location.path).font(.footnote).foregroundStyle(.secondary) }
                    Button("完成") { showsContext = false }
                }
                .padding(20)
                .frame(idealWidth: 300)
                .presentationCompactAdaptation(.popover)
            }
        }
    }

    private var contextStatus: String {
        guard let session = visibleConversation else { return "未带入本节" }
        let initial = session.record.initial
        if let chapter = initial.chapter {
            let current = context?.source
            let isCurrent = current?.path == chapter.source.path && current?.kind == chapter.source.kind
                && current?.courseID == chapter.source.courseID
            return (current == nil ? "已带入章节「\(chapter.title)」"
                    : isCurrent ? "已带入本节「\(chapter.title)」"
                    : "使用其他章节「\(chapter.title)」")
        }
        guard initial.presentation == nil, let document = initial.requestDocument else { return "未带入本节" }
        if let context, document == context.document || document.hasPrefix(context.document + "\n\n") {
            return "已带入本节「\(context.title)」"
        }
        if session.record.source?.courseID.isEmpty == false, let title = initial.requestSourceTitle {
            return "已带入章节「\(title)」"
        }
        if let title = initial.requestSourceTitle, title != "问 AI", title != "用户提供的材料" {
            return "使用其他章节「\(title)」"
        }
        return "未带入本节"
    }

    private var reasoningChip: some View {
        Menu {
            Picker("思考强度", selection: Binding(get: { askReasoning }, set: {
                askReasoningRaw = $0.rawValue
                askReasoningExplicit = true
            })) {
                ForEach(AIAskReasoning.options(for: reasoningProfile)) { option in
                    Text(option.title).tag(option)
                }
            }
        } label: {
            Label("思考：\(askReasoning.title)", systemImage: "brain")
                .lineLimit(1)
                .foregroundStyle(reasoningIsExplicit ? AppTheme.accentText : Color.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .studyChip(active: reasoningIsExplicit)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(reasoningProfile == nil)
        .accessibilityLabel("思考强度")
        .accessibilityValue(askReasoning.title)
    }

    private var chatActions: some View {
        HStack(spacing: 0) {
            if !temporary, let onOpenHistory {
                Button {
                    onOpenHistory()
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 17, weight: .regular))
                        .frame(width: 36, height: 36)
                        .background(AppTheme.surface, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                .accessibilityLabel("所有对话")
            }
            menu
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .background(AppTheme.surface, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
    }

    private var menu: some View {
        Menu {
            if let session = visibleConversation {
                if !temporary {
                    Button("保存到本地", systemImage: "square.and.arrow.down") { save() }.disabled(!session.record.hasAnswer)
                    Button("生成闪卡与题目", systemImage: "rectangle.stack.badge.plus") { generateStudyItems(session) }
                        .disabled(session.running || session.answer.isEmpty || generatingStudyItems)
                }
                Button("再出两道题练手", systemImage: "checklist") { send(AIPracticePrompts.practiceQuestions) }
                    .disabled(session.running || !session.record.hasAnswer)
                Button("查看题目与讲解", systemImage: "rectangle.split.1x2") { showingOriginal = true }
                Button("复制回答", systemImage: QuestionActionIcon.copy.symbol) { copy() }.disabled(session.answer.isEmpty)
                if let onHandoffToAgent, !session.answer.isEmpty {
                    Button("交给 Agent", systemImage: "wand.and.stars") {
                        onHandoffToAgent(AssistantHandoff.agentCommand(question: session.record.question, answer: session.answer))
                    }
                }
                Button("重新回答", systemImage: "arrow.clockwise") { session.retry() }.disabled(session.running)
                Button("新对话", systemImage: "square.and.pencil") { newConversation() }
            }
            if !temporary {
                Divider()
                Button("Mac 接力设置与状态…", systemImage: "desktopcomputer") { showsRelayLink = true }
                Button("选择 Mac 接力文件夹…", systemImage: "folder") { choosingRelayFolder = true }
                Divider()
                Button("临时对话", systemImage: "bubble.left") { showTemporary = true }
            }
            Button("AI 设置", systemImage: "gearshape") { settings = true }
        } label: {
            Image(systemName: "ellipsis").appMenuIcon()
        }
    }

    private func generateStudyItems(_ session: AIConversation) {
        do {
            let id = UUID()
            let input = AssistantModelInput(try session.studyItemsRequest())
            let result = AssistantModelResult.studyItems(source: session.record.source, sourceText: session.record.initial.text + "\n" + session.transcript)
            studyItemTask = id
            tasks.start(.init(kind: .studyItems, id: id), detail: session.title, input: .model(input, result)) {
                try await AssistantModelJob.run(input, result: result, id: id, ai: workspace)
            }
        } catch { issue = error.localizedDescription }
    }

    private func messageRow(_ text: String, icon: String, tint: Color, retry: (() -> Void)? = nil) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).font(.caption).foregroundStyle(tint).padding(.top, 2)
            Text(text).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            Spacer(minLength: 0)
            if let retry {
                Button("重试", action: retry).buttonStyle(.bordered).controlSize(.small)
            }
        }
    }

    private func scopedQuestion(_ text: String) -> String {
        guard let number = quickQuestion, !text.isEmpty else { return text }
        let prefix = "第 \(number) 题"
        return text.contains(prefix) ? text : prefix + "：" + text
    }

    private func sendToMac() {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let hintOnly = visibleConversation != nil && pendingHint != nil
        guard !text.isEmpty || hintOnly else { return }
        guard attachments.isEmpty else {
            relayError = "Mac 接力暂不支持图片或附件，请只发送文字问题。"
            return
        }
        guard relay.isConfigured else {
            relayError = relay.folderIssue ?? AssistantRelayError.notConfigured.localizedDescription
            choosingRelayFolder = true
            return
        }
        let content = text.isEmpty ? "请按所选提示层级继续回答。" : scopedQuestion(text)
        let quoteText = quote.map { "引用内容：\n" + $0 }
        let prompt = [content, quoteText].compactMap { $0 }.joined(separator: "\n\n")
        let session = visibleConversation
        if let session, session.record.initial.image != nil {
            relayError = "这个会话包含图片，Mac 接力暂不支持图片；请继续在 iPhone 上本地提问。"
            return
        }
        let history = session.map(relayHistory) ?? []
        // Continuations must reuse the document stored in the original
        // conversation, not whichever document happens to be open now.
        let document: String?
        if let session {
            document = session.record.initial.requestDocument
        } else {
            document = includeContext ? context?.document : nil
        }
        let title = session?.title ?? context?.title
        do {
            try relay.enqueueAnswer(prompt: prompt, document: document, title: title,
                                     conversationID: session?.id, history: history,
                                     hintTier: pendingHint)
            resetComposer()
            toast.show(relay.macOnline ? "已交给 Mac，等待回答" : "已加入 Mac 队列，Mac 上线后处理", icon: "desktopcomputer")
        } catch {
            relayError = error.localizedDescription
        }
    }

    private func relayHistory(_ session: AIConversation) -> [AssistantRelayMessage] {
        session.chatTurns.compactMap { turn in
            let text = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return AssistantRelayMessage(role: turn.role == .assistant ? "assistant" : "user", text: text)
        }
    }

    private func importRelayResults(_ results: [AssistantRelayResult]) {
        for result in results {
            guard relay.unreadResults.contains(where: { $0.taskID == result.taskID }) else { continue }
            let mode = AssistantRelayClient.resultMode(result)
            // CET artifacts and course tasks are presented by their own screens,
            // not turned into an Ask AI answer.
            if result.artifacts != nil || mode == "cet-import" || mode == "course-task" { continue }
            switch result.status {
            case .failed:
                relay.consume(result)
                relayError = result.error ?? "Mac 未能回答这个问题。"
                toast.show("Mac 接力失败", icon: "exclamationmark.triangle")
            case .cancelled:
                relay.consume(result)
                toast.show("Mac 任务已取消", icon: "stop.circle")
            case .done:
                guard let markdown = result.markdown?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !markdown.isEmpty else { continue }
                let targetID = result.conversationID.flatMap(UUID.init(uuidString:))
                let prompt = (result.prompt?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
                    $0.isEmpty ? nil : $0
                } ?? (result.title ?? "Mac 接力回答")
                let hintLevel = result.hintTier.flatMap(AIHintTier.init(rawValue:))
                if let session = visibleConversation, let targetID, session.id == targetID {
                    if session.running { continue }
                    if session.appendRelayTurn(prompt: prompt, answer: markdown, taskID: result.taskID,
                                               completedAt: result.completedAt, model: result.cli ?? "Mac",
                                               hintTier: hintLevel) {
                        relay.consume(result)
                        if !temporary {
                            choosingNew = false
                            viewingOriginal = false
                        }
                        toast.show("Mac 已回答", icon: "desktopcomputer")
                        continue
                    }
                }
                let task = AssistantRelayTask(id: result.taskID, createdAt: result.completedAt,
                                              deviceID: result.deviceID ?? "", prompt: prompt,
                                              document: result.document, title: result.title,
                                              mode: "answer", conversationID: result.conversationID,
                                              hintTier: result.hintTier, history: result.history)
                let placement = workspace.placeRelayAnswer(task: task, result: result)
                switch placement {
                case .busy:
                    continue
                case .current, .rebuilt:
                    relay.consume(result)
                    if !temporary {
                        choosingNew = false
                        viewingOriginal = false
                    }
                    toast.show("Mac 已回答", icon: "desktopcomputer")
                case .stored:
                    relay.consume(result)
                    toast.show("Mac 回答已保存到原会话", icon: "desktopcomputer")
                case .fallback:
                    relay.consume(result)
                    let title = (result.title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
                        $0.isEmpty ? nil : $0
                    } ?? String(prompt.prefix(60))
                    var record = StudyRecord(
                        material: AIMaterial(title: title, text: prompt, question: prompt),
                        initial: AIMessage(role: .user, text: prompt),
                        system: "这是由 Mac 接力回答的内容。",
                        action: AISelectionAction(title: "Mac 接力", prompt: "")
                    )
                    record.id = result.taskID
                    record.createdAt = result.completedAt
                    record.updatedAt = result.completedAt
                    var version = StudyVersion(input: [], model: result.cli ?? "Mac", service: "Mac 接力")
                    version.answer = markdown
                    version.status = .complete
                    version.relayTaskID = result.taskID
                    record.versions = [version]
                    workspace.study.save(record)
                    relayFallbackResult = result
                }
            }
        }
    }

    private func send(_ value: String? = nil) {
        let text = (value ?? question).trimmingCharacters(in: .whitespacesAndNewlines)
        let hintOnlyFollowUp = visibleConversation != nil && pendingHint != nil
        guard !attachments.loading, !text.isEmpty || !attachments.isEmpty || quote != nil || hintOnlyFollowUp else { return }
        do {
            if let conversation = visibleConversation {
                guard !conversation.running, !conversation.answer.isEmpty else { return }
                conversation.reasoningOverride = askReasoning.reasoning(for: conversation.profile)
                let content = text.isEmpty ? "请按所选提示层级继续回答。" : scopedQuestion(text)
                try conversation.followUp(attachments.message(content, quote: quote), hintLevel: pendingHint)
            } else {
                let content = scopedQuestion(text)
                let chapter = includeContext ? context : nil
                let material = try attachments.material(content, title: chapter?.title ?? "问 AI",
                                                        context: chapter?.document ?? "", quote: quote,
                                                        chapter: chapter.map { .init(source: $0.source, title: $0.title) })
                let reasoning = askReasoning.reasoning(for: askProfile)
                if temporary {
                    let session = try workspace.conversation(for: material, action: .home, includeDocument: !material.document.isEmpty,
                                                            autoSave: false, temporary: true, reasoning: reasoning,
                                                            hintLevel: pendingHint)
                    local.start(session)
                } else {
                    try workspace.beginHomeConversation(for: material, includeDocument: !material.document.isEmpty,
                                                       reasoning: reasoning, hintLevel: pendingHint)
                    viewingOriginal = false
                }
                choosingNew = false
            }
            question = ""
            attachments = AIAttachmentDraft()
            attachmentIssue = nil
            quote = nil
            pendingHint = nil
            issue = nil
        } catch {
            issue = error.localizedDescription
        }
    }

    private func selectQuote(_ text: String) {
        quote = text
        typing = true
    }

    private func newConversation() {
        if temporary { local.close() }
        else { workspace.deselectHomeConversation() }
        choosingNew = true
        resetComposer()
    }

    private func resetComposer() {
        quote = nil
        question = ""
        pendingHint = nil
        quickQuestion = nil
        attachments = AIAttachmentDraft()
        attachmentIssue = nil
        issue = nil
        renderingIssue = nil
        transcriptHeight = 1
    }

    private func close() {
        if temporary { local.close() }
        else { workspace.flushHomeConversation() }
        if let onClose { onClose() } else { dismiss() }
    }

    private func save() {
        guard let conversation = visibleConversation else { return }
        library.save(conversation.record)
        if library.issue == nil { toast.show("已保存到本地") }
    }

    private func copy() {
        guard let conversation = visibleConversation, !conversation.answer.isEmpty else { return }
        let answer = AIQuiz.parse(conversation.answer, complete: true)
        let questions: [String] = answer.quiz?.questions.enumerated().map { index, question in
            let options = zip("ABCDEF", question.options).map { "- \($0.0). \($0.1)" }
            return (["### 第 \(index + 1) 题", question.stem] + options).joined(separator: "\n")
        } ?? []
        UIPasteboard.general.string = ([answer.body] + questions).filter { !$0.isEmpty }.joined(separator: "\n\n")
        toast.show("已复制回答", icon: QuestionActionIcon.copy.symbol)
    }
}


private struct AIOriginalImage: View {
    let image: AIImage
    let open: () -> Void
    @State private var original: UIImage?

    var body: some View {
        Group {
            if let original {
                Button(action: open) {
                    Image(uiImage: original).resizable().scaledToFit()
                        .frame(maxWidth: 180, maxHeight: 140)
                        .clipShape(RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("查看原始题图")
            }
        }
        .task { if original == nil { original = UIImage(data: image.data) } }
    }
}

@MainActor
private final class TemporaryAIChat: ObservableObject {
    @Published private(set) var session: AIConversation?

    func start(_ session: AIConversation) {
        self.session = session
        session.onUpdate = { [weak self] _ in self?.objectWillChange.send() }
        session.retry()
    }

    func close() {
        session?.stop()
        session = nil
    }
}
