import SwiftUI
import UIKit
import AICore

struct HomeAIContext {
    let title: String
    let document: String
}

struct HomeAIView: View {
    let context: HomeAIContext?
    var onClose: (() -> Void)? = nil
    @EnvironmentObject private var workspace: AIWorkspace
    @EnvironmentObject private var library: StudyWorkspace
    @EnvironmentObject private var toast: ToastCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var question = ""
    @State private var includeContext = true
    @State private var conversation: AIConversation?
    @State private var issue: String?
    @State private var settings = false
    @State private var media: AIImageSource?
    @State private var renderingIssue: String?
    @State private var transcriptHeight: Double = 1
    @State private var runStartedAt: Date?

    private var saved: Bool {
        guard let conversation else { return false }
        return library.records.contains { $0.id == conversation.id }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let conversation {
                    chat(conversation)
                } else {
                    emptyState
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { composer }
            .background(Color(uiColor: .systemBackground).ignoresSafeArea())
            .navigationTitle("问 AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(uiColor: .systemBackground), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { close() } }
                ToolbarItem(placement: .primaryAction) { menu }
            }
            .modifier(AIPhotoHost(source: $media) { material in begin(material) })
            .sheet(isPresented: $settings) { AISettingsView() }
            .onChange(of: scenePhase) { _, phase in if phase != .active { stopAndFlush() } }
            .onDisappear { stopAndFlush() }
        }
    }

    private func chat(_ session: AIConversation) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("你").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(session.record.question)
                            .font(.body)
                            .textSelection(.enabled)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles").font(.caption).foregroundStyle(AppTheme.accent)
                            Text("知序").font(.caption.weight(.semibold)).foregroundStyle(AppTheme.accent)
                        }
                        if !session.transcript.isEmpty {
                            MarkdownContentView(markdown: session.transcript, followsOutput: true, onHeight: { transcriptHeight = $0 }, onIssue: { renderingIssue = $0 })
                                .frame(height: max(1, transcriptHeight))
                                .background(Color(uiColor: .systemBackground))
                        }
                        if session.running {
                            AIProgressRow(startedAt: runStartedAt, thinking: session.thinking, answerEmpty: session.answer.isEmpty, thoughtCompleted: session.thoughtCompleted, onStop: { session.stop() })
                        }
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
            .onChange(of: session.transcript) { _, _ in
                withAnimation(.snappy(duration: 0.22)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: session.thinking) { _, _ in
                withAnimation(.snappy(duration: 0.22)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: session.running) { _, running in
                runStartedAt = running ? Date() : nil
                withAnimation(.snappy(duration: 0.22)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onAppear {
                if session.running, runStartedAt == nil { runStartedAt = Date() }
            }
        }
    }

    @ViewBuilder private func status(_ session: AIConversation) -> some View {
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
                if let context {
                    Button {
                        includeContext.toggle()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: includeContext ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(includeContext ? AppTheme.accent : Color.secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("带入当前章节").font(.caption.weight(.semibold))
                                Text(context.title).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                VStack(spacing: 0) {
                    suggestion("解释这一节的核心概念")
                    suggestion("给我一个具体例子")
                    suggestion("这道题应该从哪里开始？")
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
            TextField(conversation == nil ? "输入问题" : "继续追问", text: $question, axis: .vertical)
                .lineLimit(1...5)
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
            .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || conversation?.running == true)
            .accessibilityLabel("发送")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(uiColor: .systemBackground))
    }

    private var menu: some View {
        Menu {
            if conversation != nil {
                Button("保存到本地", systemImage: "square.and.arrow.down") { save() }
                Button("复制回答", systemImage: QuestionActionIcon.copy.symbol) { copy() }
                Button("新对话", systemImage: "square.and.pencil") { newConversation() }
            }
            Button("拍照提问", systemImage: "camera") { media = .camera }
            Button("选择图片", systemImage: "photo") { media = .library }
            Button("AI 设置", systemImage: "gearshape") { settings = true }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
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
        guard !text.isEmpty else { return }
        if let conversation {
            conversation.followUp(text)
        } else {
            begin(text)
        }
        question = ""
    }

    private func begin(_ text: String) {
        guard workspace.settings.profile(forImage: false) != nil else {
            issue = "尚未配置 AI 服务。"
            return
        }
        let useContext = includeContext && context != nil
        let material = AIMaterial(
            title: useContext ? (context?.title ?? "问 AI") : "问 AI",
            text: text,
            document: useContext ? (context?.document ?? "") : ""
        )
        begin(material)
    }

    private func begin(_ material: AIMaterial) {
        do {
            let session = try workspace.conversation(for: material, action: .home, includeDocument: includeContext && context != nil, autoSave: false)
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

    private func newConversation() {
        stopAndFlush()
        conversation = nil
        question = ""
        issue = nil
        renderingIssue = nil
        transcriptHeight = 1
    }

    private func close() {
        stopAndFlush()
        if let onClose { onClose() } else { dismiss() }
    }

    private func stopAndFlush() {
        conversation?.stop()
        guard let conversation else { return }
        library.flush(conversation.id)
    }

    private func save() {
        guard let conversation else { return }
        library.save(conversation.record)
        if library.issue == nil { toast.show("已保存到本地") }
    }

    private func copy() {
        guard let conversation, !conversation.answer.isEmpty else { return }
        UIPasteboard.general.string = conversation.answer
        toast.show("已复制回答", icon: QuestionActionIcon.copy.symbol)
    }
}
