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
    private var taskID: UUID?
    private var lastSnapshot = Date.distantPast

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
        answer = ""
        messages.append(.init(role: .user, text: value))
        generate()
    }

    func retry() {
        guard !running else { return }
        if let taskID, let activity = AssistantBackgroundTasks.shared.activities.first(where: { $0.id == taskID }),
           AssistantBackgroundTasks.shared.canResume(activity.destination) {
            AssistantBackgroundTasks.shared.resume(activity.destination)
            return
        }
        if messages.last?.role == .assistant { messages.removeLast() }
        guard messages.last?.role == .user else { return }
        generate()
    }

    func stop() {
        if let taskID { AssistantBackgroundTasks.shared.cancel(taskID) }
    }

    func resumeTask(_ token: UUID, request: AIRequest, result: AssistantModelResult) -> Bool? {
        guard taskID == token else { return nil }
        guard !running else { return false }
        return generate(token: token, request: request, result: result)
    }

    private func generate() {
        guard messages.last?.role == .user else { return }
        answer = ""
        let request = AIRequest(profile: profile, key: key, system: system, messages: context + messages, sessionID: id.uuidString)
        _ = generate(token: UUID(), request: request, result: .classroomChat(prefix: transcript + "\n\n---\n\n**知序：**\n\n"))
    }

    private func generate(token: UUID, request: AIRequest, result: AssistantModelResult) -> Bool {
        let tasks = AssistantBackgroundTasks.shared
        let started = tasks.start(.init(kind: .classroomChat, id: id, resultID: token), detail: lesson.title,
            input: .model(.init(request), result), onEnd: { error in
                self.running = false
                self.thinking = false
                self.issue = error?.localizedDescription
                if error == nil && !Task.isCancelled { self.taskID = nil }
            }) {
            let output: String
            if let saved = try AssistantResumeStore.shared.response(String.self, id: token) {
                output = saved
            } else {
                try AssistantResultStore.shared.save(self.transcript, id: token)
                let buffer = AssistantTextBuffer()
                self.usage = try await AIClient().generate(request, onThinking: { [weak self] _ in
                    guard let self else { return }
                    await MainActor.run { if self.taskID == token { self.thinking = true } }
                }) { [weak self] text in
                    await buffer.set(text)
                    await self?.receive(text, token: token)
                }
                output = await buffer.text
                try Task.checkCancellation()
                try AssistantResumeStore.shared.saveResponse(output, id: token)
            }
            try Task.checkCancellation()
            if case .classroomChat(let prefix) = result {
                try AssistantResultStore.shared.save(prefix + output, id: token)
            }
            self.messages.append(.init(role: .assistant, text: output))
            self.answer = ""
        }
        if started {
            taskID = token
            running = true
            thinking = false
            issue = nil
            lastSnapshot = .distantPast
        }
        return started
    }

    private func receive(_ text: String, token: UUID) {
        guard taskID == token else { return }
        if !text.isEmpty { thinking = false }
        answer = text
        if Date().timeIntervalSince(lastSnapshot) >= 0.65 {
            lastSnapshot = .now
            try? AssistantResultStore.shared.save(transcript, id: token)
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
                ToolbarItem(placement: .cancellationAction) { Button(session.running ? "继续学习" : "完成") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("重新回答", systemImage: "arrow.clockwise") { session.retry() }.disabled(session.running)
                        Button("复制对话", systemImage: QuestionActionIcon.copy.symbol) { UIPasteboard.general.string = session.transcript;toast.show("已复制对话",icon:QuestionActionIcon.copy.symbol) }
                    } label: { Image(systemName: "ellipsis.circle").appMenuIcon() }
                }
            }
            .dismissKeyboardToolbar()
        }
    }
}
