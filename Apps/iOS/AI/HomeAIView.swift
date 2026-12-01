import SwiftUI
import UIKit
import AICore
import Combine
import LearningCore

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
    var onHandoffToAgent: ((String) -> Void)? = nil
    @EnvironmentObject private var workspace: AIWorkspace
    @EnvironmentObject private var library: StudyWorkspace
    @EnvironmentObject private var toast: ToastCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var question = ""
    @State private var includeContext = true
    @StateObject private var local = TemporaryAIChat()
    private var conversation: AIConversation? { temporary ? local.session : (viewingOriginal ? presentedSession : nil) ?? workspace.homeConversation }
    private var visibleConversation: AIConversation? { choosingNew ? nil : conversation }
    @State private var choosingNew = false
    @State private var showingHistory = false
    @State private var inlineHistory = false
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
    @State private var scrolledAway = false

    var body: some View {
        let _ = update
        NavigationStack {
            HStack(spacing: 0) {
                if showingHistory && inlineHistory && !temporary {
                    history.frame(width: 290)
                    Divider()
                }
                Group {
                    if let session = visibleConversation {
                        chat(session).id(session.id)
                    } else {
                        emptyState
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { composer }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .onGeometryChange(for: Bool.self) { $0.size.width >= 660 } action: { inlineHistory = $0 }
            .background(Color(uiColor: .systemBackground).ignoresSafeArea())
            .navigationTitle(temporary ? "临时对话" : "问 AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(uiColor: .systemBackground), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                if showsClose { ToolbarItem(placement: .cancellationAction) { Button("完成") { close() } } }
                if !temporary {
                    ToolbarItem(placement: .primaryAction) {
                        Button("对话列表", systemImage: "sidebar.left") { showingHistory.toggle() }
                    }
                }
                ToolbarItem(placement: .primaryAction) { menu }
            }
            .sheet(isPresented: Binding(get: { showingHistory && !inlineHistory }, set: { showingHistory = $0 })) {
                NavigationStack {
                    history
                        .navigationTitle("对话列表")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("完成") { showingHistory = false } }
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
            .onReceive(visibleConversation?.objectWillChange.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()) {
                update &+= 1
            }
            .onChange(of: scenePhase) { _, phase in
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

    private var history: some View {
        List {
            Button("新对话", systemImage: "square.and.pencil") {
                newConversation()
                showingHistory = false
            }
            if let presentedSession, !workspace.homeHistory.contains(where: { $0.id == presentedSession.id }) {
                Button {
                    viewingConversation()
                } label: {
                    Label(presentedSession.title, systemImage: "bubble")
                }
            }
            ForEach(workspace.homeHistory) { entry in
                Button {
                    do {
                        try workspace.selectHomeConversation(entry.id)
                        choosingNew = false
                        viewingOriginal = false
                        resetComposer()
                        showingHistory = false
                    } catch { issue = error.localizedDescription }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.title).lineLimit(2)
                            Text(entry.updatedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if visibleConversation?.id == entry.id {
                            Image(systemName: "checkmark").foregroundStyle(AppTheme.accent)
                        }
                    }
                }
            }
            if let issue { Text(issue).font(.footnote).foregroundStyle(.red) }
        }
        .listStyle(.plain)
        .task { if !temporary { workspace.restoreHomeConversation() } }
    }

    @State private var viewingOriginal = true

    private func viewingConversation() {
        choosingNew = false
        viewingOriginal = true
        showingHistory = false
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
                                        onQuote: selectQuote)
                        .frame(height: max(1, transcriptHeight))
                    if session.running {
                        AIProgressRow(startedAt: runStartedAt, thinking: session.thinking, answerEmpty: session.answer.isEmpty,
                                      thoughtCompleted: session.thoughtCompleted, onStop: { session.stop() })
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
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height - geometry.contentOffset.y - geometry.containerSize.height > 150
            } action: { _, awayFromBottom in
                scrolledAway = awayFromBottom
            }
            .overlay(alignment: .bottomTrailing) {
                if scrolledAway {
                    Button {
                        withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo("bottom", anchor: .bottom) }
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.callout.weight(.semibold))
                            .frame(width: 38, height: 38)
                            .foregroundStyle(AppTheme.accent)
                            .background(.regularMaterial, in: Circle())
                            .overlay { Circle().strokeBorder(AppTheme.accent.opacity(0.15)) }
                            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 20)
                    .padding(.bottom, 12)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                    .accessibilityLabel("回到最新消息")
                }
            }
            .onChange(of: session.running) { _, running in
                runStartedAt = running ? .now : nil
            }
            .onAppear {
                if session.running, runStartedAt == nil { runStartedAt = Date() }
            }
            .onChange(of: session.id) { _, _ in scrolledAway = false }
        }
    }

    @ViewBuilder private func status(_ session: AIConversation) -> some View {
        if session.canContinueHint {
            Button("继续完整讲解", systemImage: "lightbulb") { session.continueExplanation() }
                .buttonStyle(.bordered)
        }
        if !session.citations.isEmpty {
            DisclosureGroup("来源") {
                ForEach(session.citations) { source in
                    Button {
                        UIPasteboard.general.string = [source.path, source.title].filter { !$0.isEmpty }.joined(separator: "\n")
                        toast.show("已复制来源", icon: QuestionActionIcon.copy.symbol)
                    } label: {
                        LabeledContent(source.title, value: "[\(source.id)]")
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
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                    Text("可以直接提问，也可以从下面的问题开始。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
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

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField(visibleConversation == nil ? "输入问题" : "继续追问", text: $question, axis: .vertical)
                .lineLimit(1...5)
                .focused($typing)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .frame(minHeight: 44)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .submitLabel(.send)
                .onSubmit { send() }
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
        .modifier(AIAttachmentPicker(draft: $attachments, disabled: visibleConversation?.running == true))
        .safeAreaInset(edge: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 5) {
                if let context, visibleConversation == nil {
                    Button {
                        includeContext.toggle()
                    } label: {
                        Label(includeContext ? "已带入本节 · " + context.title : "未带入本节",
                              systemImage: includeContext ? "checkmark.circle.fill" : "circle")
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(includeContext ? "点按移除章节" : "点按带入 " + context.title)
                } else {
                    Label(contextStatus, systemImage: "doc.text")
                }
                AIQuotePreview(quote: $quote)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(uiColor: .systemBackground))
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
            Image(systemName: "ellipsis.circle")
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

    private func send(_ value: String? = nil) {
        let text = (value ?? question).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !attachments.loading, !text.isEmpty || !attachments.isEmpty || quote != nil else { return }
        do {
            if let conversation = visibleConversation {
                guard !conversation.running, !conversation.answer.isEmpty else { return }
                try conversation.followUp(attachments.message(text, quote: quote))
            } else {
                let chapter = includeContext ? context : nil
                let material = try attachments.material(text, title: chapter?.title ?? "问 AI",
                                                        context: chapter?.document ?? "", quote: quote,
                                                        chapter: chapter.map { .init(source: $0.source, title: $0.title) })
                if temporary {
                    let session = try workspace.conversation(for: material, action: .home, includeDocument: !material.document.isEmpty,
                                                            autoSave: false, temporary: true)
                    local.start(session)
                } else {
                    try workspace.beginHomeConversation(for: material, includeDocument: !material.document.isEmpty)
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
        UIPasteboard.general.string = conversation.answer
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
