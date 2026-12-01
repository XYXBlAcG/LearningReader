import SwiftUI
import AICore

@MainActor
private final class AgentQuickSink {
    weak var owner: AgentQuickAsk?
    func deliver(_ text: String) { owner?.updateStreamingAnswer(text) }
}

@MainActor
final class AgentQuickAsk: ObservableObject {
    @Published private(set) var answer = ""
    @Published private(set) var running = false
    @Published private(set) var issue: String?
    private var task: Task<Void, Never>?

    func ask(_ question: String, history: [AIMessage], workspace: AIWorkspace) {
        let value = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !running else { return }
        guard let profile = workspace.settings.profile(forImage: false) else {
            issue = "还没有可用的文字模型，请先在 AI 设置中配置。"
            return
        }
        do {
            let sessionID = UUID()
            let system = "你是知序学习助手。只回答用户当前的问题，不执行工具操作，不输出 JSON，不重复整篇正文。\n\n"
                + workspace.settings.teachingRules + "\n\n" + workspace.settings.formulaRules
            var messages = history
            messages.append(.init(role: .user, text: value))
            let request = AIRequest(profile: profile, key: try workspace.key(for: profile), system: system,
                                    messages: messages, sessionID: sessionID.uuidString)
            answer = ""
            issue = nil
            running = true
            let versionID = UUID()
            let sink = AgentQuickSink()
            sink.owner = self
            task = Task { @MainActor [weak self] in
                defer {
                    self?.running = false
                    self?.task = nil
                }
                do {
                    let usage = try await AIClient().generate(request, onText: { text in
                        await sink.deliver(text)
                    })
                    if let usage {
                        workspace.recordUsage(usage, profile: profile, sessionID: sessionID, versionID: versionID)
                    }
                } catch where Task.isCancelled {
                } catch {
                    self?.issue = error.localizedDescription
                }
            }
        } catch {
            issue = error.localizedDescription
        }
    }

    fileprivate func updateStreamingAnswer(_ text: String) {
        answer = text
    }

    func stop() {
        task?.cancel()
        task = nil
        running = false
    }

    func reset() {
        stop()
        answer = ""
        issue = nil
    }
}
