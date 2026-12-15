import SwiftUI
import AICore
import PracticeCore

struct WeeklyPracticeAskRequest: Identifiable {
    let id = UUID()
    let paperTitle: String
    let item: WeeklyPracticeQuestion
    let index: Int
    let source: StudySource?
    let includeAnswer: Bool
}

struct WeeklyPracticeAIAskView: View {
    let request: WeeklyPracticeAskRequest
    @Binding var focus: String?
    @EnvironmentObject private var workspace: AIWorkspace
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AIAskReasoning.storageKey) private var reasoningRaw = AIAskReasoning.defaultSelection.rawValue
    @State private var includeAnswer: Bool
    @State private var comment = ""
    @State private var conversation: AIConversation?
    @State private var starting = false
    @State private var issue: String?
    @State private var settings = false

    init(request: WeeklyPracticeAskRequest, focus: Binding<String?>) {
        self.request = request
        _focus = focus
        _includeAnswer = State(initialValue: request.includeAnswer && !request.item.answer.isEmpty)
    }

    private var profile: AIProfile? { workspace.settings.profile(forImage: false) }
    private var reasoning: AIAskReasoning { .resolved(rawValue: reasoningRaw, for: profile) }

    var body: some View {
        Group {
            if let conversation {
                AIConversationView(session: conversation) { command in
                    dismiss()
                    ZhixuIntentBridge.deliver(command)
                }
            } else {
                NavigationStack { composer }
            }
        }
        .presentationDetents(conversation == nil ? [.medium, .large] : [.large])
        .presentationDragIndicator(conversation == nil ? .visible : .hidden)
        .presentationBackground(Color(uiColor: .systemBackground))
        .sheet(isPresented: $settings) { AISettingsView() }
    }

    private var composer: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 7) {
                    Label("第 \(request.index) 题 · \(request.item.title)", systemImage: "doc.text")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    FormulaSummary(source: request.item.question)
                        .font(.callout)
                        .lineLimit(5)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 14))

                if focus == nil {
                    Label("在题目或答案中选中一段，点「标为重点」，AI 会优先讲解它。", systemImage: "text.marker")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let focus {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Label("重点段落", systemImage: "text.marker")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Button {
                                self.focus = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("移除重点段落")
                        }
                        Text(focus)
                            .font(.callout)
                            .lineLimit(5)
                        Text("AI 会优先讲解这一段。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(AppTheme.accent.opacity(0.1), in: .rect(cornerRadius: 14))
                }

                Toggle(isOn: $includeAnswer) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("附带参考答案")
                        Text(request.item.answer.isEmpty ? "这道题没有可用的参考答案。" : "让 AI 对照答案解释，而不只是复述结论。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(request.item.answer.isEmpty)

                VStack(alignment: .leading, spacing: 8) {
                    Text("你的问题（选填）")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                    AssistantTextInput(title: "例如：我看不懂答案里这一步是怎么想到的", text: $comment, lines: 2...5)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("快速填入")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(WeeklyPracticeAsk.suggestions(hasFocus: focus != nil), id: \.self) { suggestion in
                                Button {
                                    append(suggestion)
                                } label: {
                                    Text(suggestion)
                                        .font(.caption)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 7)
                                        .background(.thinMaterial, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if let issue {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(issue, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                        Button("AI 设置") { settings = true }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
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
            HStack(spacing: 10) {
                Menu {
                    Picker("思考强度", selection: Binding(get: { reasoning }, set: { reasoningRaw = $0.rawValue })) {
                        ForEach(AIAskReasoning.options(for: profile)) { option in
                            Text(option.title).tag(option)
                        }
                    }
                } label: {
                    Label("思考 · " + reasoning.title, systemImage: "brain")
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(.thinMaterial, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(profile == nil)
                .accessibilityLabel("思考强度")
                .accessibilityValue(reasoning.title)

                Button {
                    send()
                } label: {
                    HStack(spacing: 7) {
                        if starting { ProgressView().controlSize(.small) }
                        Text("开始问 AI")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .tint(AppTheme.accent)
                .disabled(starting || profile == nil)
            }
            .padding(14)
            .background(.bar)
        }
        .navigationTitle("问 AI")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .primaryAction) {
                Button("设置", systemImage: "gearshape") { settings = true }
            }
        }
        .task {
            if profile == nil { issue = "尚未配置可用的 AI 模型，请先在设置中选择供应商和模型。" }
        }
    }

    private func append(_ suggestion: String) {
        if suggestion.contains("答案"), !request.item.answer.isEmpty { includeAnswer = true }
        let value = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        comment = value.isEmpty ? suggestion : value + "\n" + suggestion
    }

    private func send() {
        guard !starting, let profile else { return }
        issue = nil
        starting = true
        let material = WeeklyPracticeAsk.material(title: request.paperTitle, item: request.item, index: request.index,
                                                  includeAnswer: includeAnswer, focus: focus, source: request.source)
        do {
            let session = try workspace.conversation(for: material, action: .paper, includeDocument: false, autoSave: true,
                                                      comment: comment.trimmingCharacters(in: .whitespacesAndNewlines),
                                                      reasoning: reasoning.reasoning(for: profile))
            conversation = session
            session.retry()
        } catch {
            issue = error.localizedDescription
            starting = false
        }
    }
}
