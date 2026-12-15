import SwiftUI
import AICore
import PracticeCore

enum MacAssistantTab: Hashable { case ai, notes }

struct MacAssistantPanel: View {
    @ObservedObject var service: MacAIService
    @ObservedObject var annotations: AnnotationWorkspace
    @EnvironmentObject private var relay: MacRelayService
    let courseID: String
    let documentKind: String
    let documentPath: String
    @Binding var tab: MacAssistantTab
    var onOpenNote: (CourseAnnotation) -> Void = { _ in }
    var onEditNote: (CourseAnnotation) -> Void = { _ in }
    var onDeleteNote: (CourseAnnotation) -> Void = { _ in }
    var onAsk: (String) -> Bool = { _ in false }

    @State private var draft = ""
    @State private var showsHistory = false
    @AppStorage("settingsTab") private var settingsTab = "general"
    @Environment(\.openSettings) private var openSettings
    @FocusState private var inputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            switch tab {
            case .ai:
                ZStack {
                    if let conversation = service.conversation {
                        MacConversationView(conversation: conversation)
                    } else {
                        empty
                    }
                    if showsHistory {
                        history
                            .background(.background)
                    }
                }
                Divider()
                composer
            case .notes:
                MacNotesPanel(annotations: annotations,
                              courseID: courseID,
                              documentKind: documentKind,
                              documentPath: documentPath,
                              onOpen: onOpenNote,
                              onEdit: onEditNote,
                              onDelete: onDeleteNote)
            }
        }
        .frame(minWidth: 320, idealWidth: 380)
        .onAppear { if tab == .ai { inputFocused = true } }
        .onChange(of: tab) { _, value in if value == .ai { inputFocused = true } }
        .alert("AI", isPresented: Binding(get: { service.issue != nil }, set: { if !$0 { service.issue = nil } })) {
            Button("知道了") { service.issue = nil }
        } message: {
            Text(service.issue ?? "")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Picker("", selection: $tab) {
                    Text("AI 讲解").tag(MacAssistantTab.ai)
                    Text("本页笔记").tag(MacAssistantTab.notes)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 180)
                Spacer()
                if tab == .ai {
                    if service.isRunning {
                        Button { service.stop() } label: {
                            Image(systemName: "stop.fill")
                        }
                        .labelStyle(.iconOnly)
                        .help("停止生成")
                        .accessibilityLabel("停止生成")
                    }
                    Button { showsHistory.toggle() } label: {
                        Image(systemName: showsHistory ? "clock.fill" : "clock.arrow.circlepath")
                    }
                    .labelStyle(.iconOnly)
                    .help(showsHistory ? "关闭历史" : "讲解历史")
                    .accessibilityLabel("讲解历史")
                }
                Button {
                    settingsTab = "ai"
                    openSettings()
                } label: {
                    Image(systemName: "gearshape")
                }
                .labelStyle(.iconOnly)
                .help("设置")
                .accessibilityLabel("设置")
            }
            if tab == .ai, let title = service.conversation?.actionTitle {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if tab == .ai, let status = relay.statusText {
                HStack(spacing: 5) {
                    if relay.isRunning { ProgressView().controlSize(.mini) }
                    Text(status)
                        .font(.caption2)
                        .foregroundStyle(relay.lastError == nil ? Color.secondary : Color.orange)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "text.bubble")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            Text("提出关于当前页面或课程的问题，也可以在正文中选中文字右键「讲一讲」。")
                .font(.callout)
                .multilineTextAlignment(.center)
            if !service.hasProfile {
                Text("先配置一个 AI 服务才能开始。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("配置 AI 服务") {
                    settingsTab = "ai"
                    openSettings()
                }
                .buttonStyle(.borderedProminent)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding()
    }

    private var history: some View {
        Group {
            if service.history.isEmpty {
                ContentUnavailableView("还没有讲解记录", systemImage: "clock")
            } else {
                List(service.history) { summary in
                    Button {
                        open(summary)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(summary.title).lineLimit(2)
                            HStack(spacing: 6) {
                                if let source = summary.source {
                                    Text(source.path).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Text(summary.updatedAt, format: .dateTime.month().day().hour().minute())
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("删除记录", role: .destructive) {
                            service.deleteHistory([summary.id])
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    @ViewBuilder private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(composerPrompt, text: $draft, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
                .focused($inputFocused)
                .onSubmit(send)
                .disabled(!service.hasProfile || service.followUpBlocked)
            Button("发送", systemImage: "arrow.up.circle.fill") { send() }
                .labelStyle(.iconOnly)
                .font(.title2)
                .buttonStyle(.plain)
                .disabled(!service.hasProfile || service.followUpBlocked || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || service.isRunning)
        }
        .padding(10)
    }

    private var composerPrompt: String {
        if service.conversation == nil { return "问点什么…" }
        return service.followUpBlocked ? "生成已中断，请先重试" : "继续追问…"
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !service.isRunning else { return }
        if service.conversation == nil {
            if onAsk(text) { draft = "" }
        } else if service.followUp(text) {
            draft = ""
        }
    }

    private func open(_ summary: StudySummary) {
        do {
            guard let record = try service.study?.record(summary.id) else { return }
            service.resume(record)
            showsHistory = false
        } catch {
            service.issue = error.localizedDescription
        }
    }
}

private struct MacConversationView: View {
    @ObservedObject var conversation: AIConversation

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                MacAnswerView(markdown: "", turns: conversation.chatTurns, streaming: conversation.running)
                if conversation.answer.isEmpty && conversation.running {
                    ProgressView("正在生成…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(12)
                }
            }
            if !conversation.running, conversation.answer.isEmpty,
               let status = conversation.currentVersion?.status, status != .complete {
                HStack(spacing: 8) {
                    Text(status == .stopped ? "已停止生成" : "生成未完成")
                    Button(status == .interrupted ? "重试" : "重新生成") { conversation.retry() }
                        .buttonStyle(.link)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
            if let issue = conversation.issue {
                HStack(spacing: 8) {
                    Text(issue)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(4)
                    Spacer(minLength: 0)
                    Button("重试") { conversation.retry() }
                        .buttonStyle(.link)
                        .font(.caption)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
            }
        }
    }
}
