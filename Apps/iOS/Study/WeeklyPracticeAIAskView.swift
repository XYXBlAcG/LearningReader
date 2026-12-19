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
    @AppStorage(AIAskReasoning.explicitKey) private var reasoningExplicit = false
    @State private var includeAnswer: Bool
    @State private var comment = ""
    @State private var conversation: AIConversation?
    @State private var starting = false
    @State private var issue: String?
    @State private var settings = false
    @State private var sheetPosition: PresentationDetent = .medium
    @FocusState private var typing: Bool

    init(request: WeeklyPracticeAskRequest, focus: Binding<String?>) {
        self.request = request
        _focus = focus
        _includeAnswer = State(initialValue: request.includeAnswer && !request.item.answer.isEmpty)
    }

    private var profile: AIProfile? { workspace.settings.profile(forImage: false) }
    private var reasoning: AIAskReasoning { .resolved(rawValue: reasoningRaw, for: profile) }
    private var reasoningIsExplicit: Bool { reasoningExplicit && profile != nil }

    var body: some View {
        ZStack {
            if let conversation {
                AIConversationView(session: conversation) { command in
                    dismiss()
                    ZhixuIntentBridge.deliver(command)
                }
                .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.985)),
                                        removal: .opacity))
            } else {
                NavigationStack { composer }
                    .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.38), value: conversation?.id)
        .presentationDetents([.medium, .large], selection: sheetSelection)
        .presentationDragIndicator(conversation == nil ? .visible : .hidden)
        .presentationBackground(AppTheme.pageBackground)
        .sheet(isPresented: $settings) { AISettingsView() }
    }

    private var sheetSelection: Binding<PresentationDetent> {
        Binding(get: {
            conversation == nil ? (sheetPosition == .large ? .large : .medium) : .large
        }, set: { newValue in
            guard conversation == nil else { return }
            sheetPosition = newValue == .large ? .large : .medium
        })
    }

    private var composer: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 7) {
                    Label("第 \(request.index) 题「\(request.item.title)」", systemImage: "doc.text")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    FormulaSummary(source: request.item.questionWithOptions)
                        .font(.callout)
                        .lineLimit(5)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: StudyAppearance.radiusSmallCard))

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
                                Image(systemName: "xmark.circle.fill")
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                                    .foregroundStyle(.secondary)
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
                    .background(AppTheme.accent.opacity(0.1), in: .rect(cornerRadius: StudyAppearance.radiusSmallCard))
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
                                        .studyChip(active: false)
                                        .frame(minWidth: 44, minHeight: 44)
                                        .contentShape(Rectangle())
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
                            .foregroundStyle(AppTheme.dangerText)
                        Button("AI 设置") { settings = true }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                }
            }
            .frame(maxWidth: 580, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppTheme.pageBackground)
        .safeAreaInset(edge: .bottom, spacing: 6) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Menu {
                        Picker("思考强度", selection: Binding(get: { reasoning }, set: {
                            reasoningRaw = $0.rawValue
                            reasoningExplicit = true
                        })) {
                            ForEach(AIAskReasoning.options(for: profile)) { option in
                                Text(option.title).tag(option)
                            }
                        }
                    } label: {
                        Label("思考：\(reasoning.title)", systemImage: "brain")
                            .font(.caption)
                            .lineLimit(1)
                            .foregroundStyle(reasoningIsExplicit ? AppTheme.accentText : Color.secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .studyChip(active: reasoningIsExplicit)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(profile == nil)
                    .accessibilityLabel("思考强度")
                    .accessibilityValue(reasoning.title)
                    Spacer(minLength: 0)
                    if typing {
                        KeyboardDismissButton { typing = false }
                    }
                }

                AssistantComposer(title: "输入你的问题（选填）",
                                  text: $comment,
                                  sendLabel: starting ? "开始" : "开始问 AI",
                                  canSend: profile != nil,
                                  sendDisabled: starting || profile == nil,
                                  sending: starting,
                                  focus: $typing,
                                  onSubmit: { send() })
            }
            .frame(maxWidth: 720)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(AppTheme.pageBackground, ignoresSafeAreaEdges: .bottom)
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
        typing = false
        let material = WeeklyPracticeAsk.material(title: request.paperTitle, item: request.item, index: request.index,
                                                  includeAnswer: includeAnswer, focus: focus, source: request.source)
        do {
            let session = try workspace.conversation(for: material, action: .paper, includeDocument: false, autoSave: true,
                                                      comment: comment.trimmingCharacters(in: .whitespacesAndNewlines),
                                                      reasoning: reasoning.reasoning(for: profile))
            withAnimation(.snappy(duration: 0.38)) {
                sheetPosition = .large
                conversation = session
            }
            session.retry()
        } catch {
            issue = error.localizedDescription
            starting = false
        }
    }
}
