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
    @State private var includeContext = true
    @StateObject private var local = TemporaryAIChat()
    @ObservedObject private var relay = AssistantRelayClient.shared
    @State private var relayConversation: AIConversation?
    @State private var relayFallbackResult: AssistantRelayResult?
    @State private var relayError: String?
    @State private var choosingRelayFolder = false
    private var conversation: AIConversation? {
        if !temporary, let relayConversation { return relayConversation }
        return temporary ? local.session : (viewingOriginal ? presentedSession : nil) ?? workspace.homeConversation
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
    @State private var quote: String?
    @State private var showTemporary = false
    @FocusState private var typing: Bool
    @State private var renderingIssue: String?
    @State private var transcriptHeight: Double = 1
    @State private var runStartedAt: Date?
    @State private var showsContext = false
    @AppStorage(AIAskReasoning.storageKey) private var askReasoningRaw = AIAskReasoning.defaultSelection.rawValue

    private var embedded: Bool { hubTab != nil }
    private var askProfile: AIProfile? { workspace.settings.profile(forImage: false) }
    private var reasoningProfile: AIProfile? { visibleConversation?.profile ?? askProfile }
    private var askReasoning: AIAskReasoning { .resolved(rawValue: askReasoningRaw, for: reasoningProfile) }

    var body: some View {
        let _ = update
        NavigationStack {
            conversationBody
                .overlay(alignment: .topTrailing) {
                    if embedded { chatActions.padding(.top, 8).padding(.trailing, 14) }
                }
                .background(Color(uiColor: .systemBackground).ignoresSafeArea())
                .navigationTitle(temporary ? "临时对话" : "问 AI")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(Color(uiColor: .systemBackground), for: .navigationBar)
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
            .sheet(isPresented: $settings) { AISettingsView() }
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
            .onChange(of: studyItemActivity?.state) { _, state in
                if state == .complete, let id = studyItemTask {
                    generatedStudyItems = try? AssistantResultStore.shared.load(AssistantStudyItems.self, id: id)
                }
            }
            .task { if !temporary && presentedSession == nil { workspace.restoreHomeConversation() } }
            .task { if !temporary { await relay.poll(); relay.refreshFolderName() } }
            .onReceive(relay.$unreadResults) { if !temporary { importRelayResults($0) } }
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
    }

    private var conversationBody: some View {
        Group {
            if let session = visibleConversation { chat(session).id(session.id) }
            else { emptyState }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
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
                                        onQuote: selectQuote, acceptsQuiz: true, horizontalPaging: embedded,
                                        quizResponseComplete: session.currentVersion?.status == .complete,
                                        quizHistory: quizHistory(session.id),
                                        onQuizAnswer: { record in
                                            guard !temporary else { return }
                                            practice.saveChoices([record], source: StudySource(courseID: session.record.source?.courseID ?? "",
                                                kind: "aiChoice", path: session.id.uuidString))
                                        })
                        .id(session.id)
                        .frame(height: max(1, transcriptHeight))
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
                    Color.clear.frame(height: 1).id("bottom")
                }
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.top, 16)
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
        if let problem = studyItemActivity?.issue { messageRow(problem, icon: "exclamationmark.triangle", tint: .orange) }
        if let issue = session.issue {
            messageRow(issue, icon: "exclamationmark.triangle.fill", tint: .orange, retry: { session.retry() })
        }
        if let renderingIssue {
            messageRow(renderingIssue, icon: "exclamationmark.triangle", tint: .orange)
        }
        if let issue {
            messageRow(issue, icon: "exclamationmark.triangle.fill", tint: .orange, retry: { send() })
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
                                .foregroundStyle(AppTheme.accent)
                                .frame(width: 40, height: 40)
                                .background(AppTheme.accent.opacity(0.14), in: Circle())
                            VStack(alignment: .leading, spacing: 3) {
                                Text("先连接一个文字模型").font(.callout.weight(.semibold))
                                Text("配置服务、API Key 和模型 ID 后即可开始讲解。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.accent)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppTheme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 18))
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                }
                VStack(spacing: 0) {
                    suggestion("解释这一节的核心概念")
                    suggestion("给我一个具体例子")
                    suggestion("这道题应该从哪里开始？")
                    suggestion("出两道题让我练手")
                }
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                if let issue {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange).padding(.top, 2)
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
            .padding(.top, 24)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func suggestion(_ text: String) -> some View {
        Button { send(text) } label: {
            HStack(spacing: 10) {
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                Text(text).font(.callout).foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
        HStack(alignment: .bottom, spacing: 10) {
            AssistantTextInput(title: visibleConversation == nil ? "输入问题" : "继续追问", text: $question, capsule: true)
                .focused($typing)
                .submitLabel(.send)
                .onSubmit { send() }
            if !temporary {
                Button { sendToMac() } label: {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || attachments.loading || visibleConversation?.running == true)
                .accessibilityLabel("交给 Mac 回答")
                .contextMenu {
                    Button("选择 Mac 接力文件夹…", systemImage: "folder") { choosingRelayFolder = true }
                }
            }
            Button { send() } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .disabled((question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty && quote == nil) || attachments.loading || visibleConversation?.running == true || (visibleConversation?.answer.isEmpty ?? false))
            .accessibilityLabel("发送")
        }
        .modifier(AIAttachmentPicker(draft: $attachments, disabled: visibleConversation?.running == true,
                                     buttonSymbol: "plus.circle"))
        .safeAreaInset(edge: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    contextChip
                    reasoningChip
                    if let session = visibleConversation, session.canRequestHint {
                        Menu {
                            ForEach(AIHintTier.allCases) { tier in
                                Button(tier.title) {
                                    let attempt = question.trimmingCharacters(in: .whitespacesAndNewlines)
                                    session.requestHint(tier, attempt: tier == .check ? attempt : nil)
                                    if tier == .check { question = "" }
                                }
                            }
                        } label: {
                            Label("分级提示", systemImage: "lightbulb")
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.thinMaterial, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("分级提示")
                    }
                    if !temporary, let status = relay.statusText {
                        Label(status, systemImage: "desktopcomputer")
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.thinMaterial, in: Capsule())
                    }
                    Spacer(minLength: 0)
                }
                AIQuotePreview(quote: $quote)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: 720)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .tint(AppTheme.accent)
        .background(.bar, ignoresSafeAreaEdges: .bottom)
    }

    @ViewBuilder private var contextChip: some View {
        if context != nil || contextStatus != "未带入本节" {
            let chapter = visibleConversation?.record.initial.chapter
            let location = visibleConversation == nil ? context?.source : (chapter?.source ?? visibleConversation?.record.source)
            Button {
                showsContext = true
            } label: {
                Label(visibleConversation == nil && includeContext
                        ? "已带入本节 · " + (context?.title ?? "")
                        : contextStatus, systemImage: "doc.text")
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.thinMaterial, in: Capsule())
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
            return (current == nil ? "已带入章节 · " : isCurrent ? "已带入本节 · " : "使用其他章节 · ") + chapter.title
        }
        guard initial.presentation == nil, let document = initial.requestDocument else { return "未带入本节" }
        if let context, document == context.document || document.hasPrefix(context.document + "\n\n") {
            return "已带入本节 · " + context.title
        }
        if session.record.source?.courseID.isEmpty == false, let title = initial.requestSourceTitle {
            return "已带入章节 · " + title
        }
        if let title = initial.requestSourceTitle, title != "问 AI", title != "用户提供的材料" {
            return "使用其他章节 · " + title
        }
        return "未带入本节"
    }

    private var reasoningChip: some View {
        Menu {
            Picker("思考强度", selection: Binding(get: { askReasoning }, set: { askReasoningRaw = $0.rawValue })) {
                ForEach(AIAskReasoning.options(for: reasoningProfile)) { option in
                    Text(option.title).tag(option)
                }
            }
        } label: {
            Label("思考 · " + askReasoning.title, systemImage: "brain")
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.thinMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(reasoningProfile == nil)
        .accessibilityLabel("思考强度")
        .accessibilityValue(askReasoning.title)
    }

    private var chatActions: some View {
        HStack(spacing: 8) {
            if !temporary, let onOpenHistory {
                Button {
                    relayConversation = nil
                    onOpenHistory()
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 38, height: 38)
                        .background(.regularMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("所有对话")
            }
            menu
                .padding(8)
                .background(.regularMaterial, in: Circle())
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
                Button("临时对话", systemImage: "bubble.left") { showTemporary = true }
            }
            Button("AI 设置", systemImage: "gearshape") { settings = true }
        } label: {
            Image(systemName: "ellipsis.circle").appMenuIcon()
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

    private func sendToMac() {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard attachments.isEmpty else {
            relayError = "Mac 接力暂不支持图片或附件，请只发送文字问题。"
            return
        }
        guard relay.isConfigured else {
            relayError = AssistantRelayError.notConfigured.localizedDescription
            choosingRelayFolder = true
            return
        }
        let quoteText = quote.map { "引用内容：\n" + $0 }
        let prompt = [text, quoteText].compactMap { $0 }.joined(separator: "\n\n")
        do {
            try relay.enqueue(prompt: prompt,
                              document: includeContext ? context?.document : nil,
                              title: context?.title)
            resetComposer()
            toast.show("已交给 Mac，等待回答", icon: "desktopcomputer")
        } catch {
            relayError = error.localizedDescription
        }
    }

    private func importRelayResults(_ results: [AssistantRelayResult]) {
        for result in results {
            // CET artifacts are reviewed and imported from the paper library,
            // not turned into an AI answer.
            guard result.artifacts == nil else { continue }
            guard relay.unreadResults.contains(where: { $0.taskID == result.taskID }) else { continue }
            relay.consume(result)
            switch result.status {
            case .failed:
                relayError = result.error ?? "Mac 未能回答这个问题。"
                toast.show("Mac 接力失败", icon: "exclamationmark.triangle")
            case .done:
                guard let markdown = result.markdown?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !markdown.isEmpty else { continue }
                let prompt = (result.prompt?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
                    $0.isEmpty ? nil : $0
                } ?? (result.title ?? "Mac 接力回答")
                let title = (result.title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
                    $0.isEmpty ? nil : $0
                } ?? String(prompt.prefix(60))
                var record = StudyRecord(
                    material: AIMaterial(title: title, text: prompt),
                    initial: AIMessage(role: .user, text: prompt),
                    system: "这是由 Mac 接力回答的内容。",
                    action: AISelectionAction(title: "Mac 接力", prompt: "")
                )
                record.id = result.taskID
                record.createdAt = result.completedAt
                record.updatedAt = result.completedAt
                var version = StudyVersion(input: [], model: "Mac", service: "Mac 接力")
                version.answer = markdown
                version.status = .complete
                record.versions = [version]
                workspace.study.save(record)
                if !temporary, let profile = workspace.settings.profile(forImage: false),
                   let key = try? workspace.key(for: profile) {
                    let session = AIConversation(title: record.title, profile: profile, key: key,
                                                 system: record.system, initial: record.initial,
                                                 actionTitle: "Mac 接力", restored: record)
                    relayConversation = session
                    choosingNew = false
                    viewingOriginal = true
                    toast.show("Mac 已回答", icon: "desktopcomputer")
                } else {
                    relayFallbackResult = result
                }
            }
        }
    }

    private func send(_ value: String? = nil) {
        let text = (value ?? question).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !attachments.loading, !text.isEmpty || !attachments.isEmpty || quote != nil else { return }
        if !temporary { relayConversation = nil }
        do {
            if let conversation = visibleConversation {
                guard !conversation.running, !conversation.answer.isEmpty else { return }
                conversation.reasoningOverride = askReasoning.reasoning(for: conversation.profile)
                try conversation.followUp(attachments.message(text, quote: quote))
            } else {
                let chapter = includeContext ? context : nil
                let material = try attachments.material(text, title: chapter?.title ?? "问 AI",
                                                        context: chapter?.document ?? "", quote: quote,
                                                        chapter: chapter.map { .init(source: $0.source, title: $0.title) })
                let reasoning = askReasoning.reasoning(for: askProfile)
                if temporary {
                    let session = try workspace.conversation(for: material, action: .home, includeDocument: !material.document.isEmpty,
                                                            autoSave: false, temporary: true, reasoning: reasoning)
                    local.start(session)
                } else {
                    try workspace.beginHomeConversation(for: material, includeDocument: !material.document.isEmpty,
                                                       reasoning: reasoning)
                    viewingOriginal = false
                }
                choosingNew = false
            }
            question = ""
            attachments = AIAttachmentDraft()
            quote = nil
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
        relayConversation = nil
        if temporary { local.close() }
        else { workspace.deselectHomeConversation() }
        choosingNew = true
        resetComposer()
    }

    private func resetComposer() {
        quote = nil
        question = ""
        attachments = AIAttachmentDraft()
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
                        .clipShape(RoundedRectangle(cornerRadius: 12))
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
