import SwiftUI
import AICore

@MainActor
final class ClassroomChatSession: ObservableObject, Identifiable {
    let id = UUID()
    let lesson: ClassroomLesson
    let context: [AIMessage]
    let profile: AIProfile
    let key: String
    let system: String
    @Published private(set) var messages: [AIMessage] = []
    @Published private(set) var answer = ""
    @Published private(set) var running = false
    @Published private(set) var thinking = false
    @Published private(set) var issue: String?
    @Published private(set) var usage: AIUsage?
    private var task: Task<Void, Never>?
    private var generation = UUID()

    init(lesson: ClassroomLesson, context: [AIMessage], profile: AIProfile, key: String, system: String) {
        self.lesson = lesson
        self.context = context
        self.profile = profile
        self.key = key
        self.system = system
    }

    var transcript: String {
        messages.map { message in
            (message.role == .user ? "**我：**\n\n" : "**知序：**\n\n") + message.text
        }.joined(separator: "\n\n---\n\n") + (answer.isEmpty ? "" : "\n\n---\n\n**知序：**\n\n" + answer)
    }

    func send(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !running else { return }
        messages.append(.init(role: .user, text: value))
        generate()
    }

    func retry() {
        guard !running else { return }
        if messages.last?.role == .assistant { messages.removeLast() }
        guard messages.last?.role == .user else { return }
        generate()
    }

    func stop() {
        generation = UUID()
        task?.cancel()
        task = nil
        if !answer.isEmpty {
            messages.append(.init(role: .assistant, text: answer))
            answer = ""
        }
        running = false
        thinking = false
    }

    private func generate() {
        guard messages.last?.role == .user else { return }
        let token = UUID()
        generation = token
        answer = ""
        issue = nil
        running = true
        thinking = false
        let request = AIRequest(profile: profile, key: key, system: system, messages: context + messages, sessionID: id.uuidString)
        task = Task { [weak self] in
            do {
                let value = try await AIClient().generate(request, onThinking: { [weak self] in
                    guard let self else { return }
                    await MainActor.run { if self.generation == token { self.thinking = true } }
                }) { [weak self] text in
                    guard let self else { return }
                    await MainActor.run {
                        guard self.generation == token else { return }
                        if !text.isEmpty { self.thinking = false }
                        self.answer = text
                    }
                }
                guard let self, self.generation == token else { return }
                self.usage = value
                if !self.answer.isEmpty { self.messages.append(.init(role: .assistant, text: self.answer)) }
                self.answer = ""
                self.running = false
                self.thinking = false
                self.task = nil
            } catch {
                guard let self, self.generation == token else { return }
                if !Task.isCancelled { self.issue = error.localizedDescription }
                self.running = false
                self.thinking = false
                self.task = nil
            }
        }
    }
}

struct ClassroomChatView: View {
    @ObservedObject var session: ClassroomChatSession
    @EnvironmentObject private var toast:ToastCenter
    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @State private var height: Double = 1

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    MarkdownContentView(markdown: session.transcript, onHeight: { height = $0 })
                        .frame(height: max(1, height))
                        .padding(.horizontal)
                }
                if session.running {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(session.thinking ? "正在思考" : "正在回答").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("停止") { session.stop() }
                    }.padding(.horizontal).padding(.vertical, 8)
                }
                if let issue = session.issue {
                    HStack(alignment:.top,spacing:10) {
                        Text(issue)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth:.infinity,alignment:.leading)
                        Button("重试"){session.retry()}
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(session.running)
                    }
                    .padding(.horizontal)
                }
                HStack(alignment: .bottom) {
                    TextField("问这一堂课的 AI", text: $question, axis: .vertical).lineLimit(1...4)
                    Button { session.send(question); if session.running { question = "" } } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.title2)
                    }.disabled(session.running || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("发送")
                }.padding()
            }
            .navigationTitle("课堂 AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { session.stop(); dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("重新回答", systemImage: "arrow.clockwise") { session.retry() }.disabled(session.running)
                        Button("复制对话", systemImage: QuestionActionIcon.copy.symbol) { UIPasteboard.general.string = session.transcript;toast.show("已复制对话",icon:QuestionActionIcon.copy.symbol) }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .onDisappear { session.stop() }
            .dismissKeyboardToolbar()
        }
    }
}
