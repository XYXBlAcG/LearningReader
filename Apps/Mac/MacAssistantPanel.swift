import SwiftUI
import AppKit
import AICore
import LearningCore
import PracticeCore

enum MacAssistantTab: Hashable { case ai, notes, outline }

private enum MacAskReasoning: String, CaseIterable, Identifiable {
    case service, none, minimal, low, medium, high, xhigh, max

    static let defaultSelection: Self = .max
    static let storageKey = "aiAskReasoning"

    var id: Self { self }

    var effort: AIReasoningEffort? {
        switch self {
        case .service: nil
        default: AIReasoningEffort(rawValue: rawValue)
        }
    }

    var title: String {
        switch self {
        case .service: "跟随服务"
        case .none: "关闭"
        case .minimal: "最低"
        case .low: "低"
        case .medium: "中"
        case .high: "高"
        case .xhigh: "很高"
        case .max: "最高"
        }
    }

    func reasoning(for profile: AIProfile?) -> AIReasoning? {
        guard let effort else { return nil }
        let mode = profile?.reasoning?.mode ?? .effort
        return AIReasoning(mode: mode == .budget ? .effort : mode, effort: effort)
    }

    static func options(for profile: AIProfile?) -> [Self] {
        guard let profile else { return [.service] + AIReasoningEffort.allCases.compactMap { Self(rawValue: $0.rawValue) } }
        let mode = profile.reasoning?.mode ?? .effort
        return [.service] + AIReasoning(mode: mode == .budget ? .effort : mode).efforts(for: profile.api)
            .compactMap { Self(rawValue: $0.rawValue) }
    }

    static func resolved(rawValue: String, for profile: AIProfile?) -> Self {
        let requested = Self(rawValue: rawValue) ?? defaultSelection
        let available = options(for: profile)
        if available.contains(requested) { return requested }
        guard let requestedEffort = requested.effort else { return .service }
        let efforts = AIReasoningEffort.allCases
        let target = efforts.firstIndex(of: requestedEffort) ?? 0
        let ranked: [(option: Self, distance: Int)] = available.compactMap { option in
            guard let effort = option.effort, let index = efforts.firstIndex(of: effort) else { return nil }
            return (option, abs(index - target))
        }
        return ranked.min { $0.distance < $1.distance }?.option ?? .service
    }
}

struct MacAssistantPanel: View {
    @ObservedObject var service: MacAIService
    @ObservedObject var annotations: AnnotationWorkspace
    @EnvironmentObject private var relay: MacRelayService
    let courseID: String
    let documentKind: String
    let documentPath: String
    @Binding var tab: MacAssistantTab
    @Binding var draft: String
    @Binding var hintLevel: AIHintTier?
    var pageExcerpt: String = ""
    var onOpenNote: (CourseAnnotation) -> Void = { _ in }
    var onEditNote: (CourseAnnotation) -> Void = { _ in }
    var onDeleteNote: (CourseAnnotation) -> Void = { _ in }
    var onAsk: (String, AIHintTier?, AIReasoning?) -> Bool = { _, _, _ in false }
    var onOpenCitation: (AICitationSource) -> Void = { _ in }
    var outlineItems: [ReaderWebState.Heading] = []
    var outlineActiveID: String? = nil
    var outlineTitle: String = ""
    var outlineIssue: String? = nil
    var onSelectOutline: (String) -> Void = { _ in }
    var onDismissOutlineIssue: () -> Void = {}

    @State private var hintHover = false
    @State private var showsHistory = false
    @State private var pendingHistoryDelete: StudySummary?
    @State private var confirmClearHistory = false
    @State private var suggestions: [String] = []
    @State private var predictingSuggestions = false
    @AppStorage("settingsTab") private var settingsTab = "general"
    @AppStorage(MacAskReasoning.storageKey) private var reasoningRaw = MacAskReasoning.defaultSelection.rawValue
    @Environment(\.openSettings) private var openSettings
    @State private var inputFocused = false

    private static let fallbackSuggestions = ["这一页的核心概念是什么？", "帮我梳理这一页的推导", "举一个具体例子"]

    var body: some View {
        VStack(spacing: 0) {
            header
            switch tab {
            case .ai:
                if service.conversation == nil, !showsHistory {
                    empty
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Divider()
                    composer
                } else {
                    ZStack {
                        if showsHistory {
                            history
                                .background(StudyAppearance.macPanel)
                        } else if let conversation = service.conversation {
                            MacConversationCard(conversation: conversation,
                                                context: service.conversationContext,
                                                onOpenCitation: onOpenCitation)
                        } else {
                            Color.clear
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if !showsHistory, service.conversation != nil {
                        followUpSuggestions
                    }
                    Divider()
                    composer
                }
            case .notes:
                MacNotesPanel(annotations: annotations,
                              courseID: courseID,
                              documentKind: documentKind,
                              documentPath: documentPath,
                              onOpen: onOpenNote,
                              onEdit: onEditNote,
                              onDelete: onDeleteNote)
            case .outline:
                MacOutlineContent(items: outlineItems, activeID: outlineActiveID, issue: outlineIssue,
                                  onSelect: onSelectOutline, onDismissIssue: onDismissOutlineIssue)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                StudyAppearance.macPanel
            }
        }
        .overlay(alignment: .leading) {
            Rectangle().fill(StudyAppearance.macHair).frame(width: 1)
        }
        .task(id: suggestionKey) {
            await refreshSuggestions()
        }
        .alert("AI", isPresented: Binding(get: { service.issue != nil }, set: { if !$0 { service.issue = nil } })) {
            Button("知道了") { service.issue = nil }
        } message: {
            Text(service.issue ?? "")
        }
    }

    private var profile: AIProfile? { service.settings.profile(forImage: false) }
    private var resolvedReasoning: MacAskReasoning {
        MacAskReasoning.resolved(rawValue: reasoningRaw, for: profile)
    }
    private var reasoning: AIReasoning? {
        resolvedReasoning.reasoning(for: profile)
    }

    private var headerContext: String? {
        let title = outlineTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        switch tab {
        case .ai:
            if let context = service.conversationContext {
                let name = context.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let state = context.documentIncluded ? "已关联当前页" : "仅基于问题回答"
                return name.isEmpty ? state : "\(name) · \(state)"
            }
            let setting = service.settings.includeDocumentByDefault ? "提问时读取当前页" : "提问时不读取整页"
            return title.isEmpty ? setting : "\(title) · \(setting)"
        case .notes:
            return title.isEmpty ? "本页笔记" : "\(title) · 本页笔记"
        case .outline:
            return title.isEmpty ? "本页目录" : "\(title) · 本页目录"
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("伴随面板", selection: $tab) {
                Text("AI 讲解").tag(MacAssistantTab.ai)
                Text("本页笔记").tag(MacAssistantTab.notes)
                Text("目录").tag(MacAssistantTab.outline)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            HStack(spacing: 2) {
                if let context = headerContext {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(StudyAppearance.appAccent)
                            .frame(width: 5, height: 5)
                        Text(context)
                            .font(.system(size: 10.5))
                            .foregroundStyle(StudyAppearance.appMuted)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
                Spacer(minLength: 4)
                if tab == .ai, service.isRunning {
                    Button { service.stop() } label: {
                        Image(systemName: "stop.fill")
                            .frame(width: 28, height: 28)
                            .frame(width: 36, height: 32)
                            .contentShape(Rectangle())
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("停止生成")
                    .accessibilityLabel("停止生成")
                }
                if tab == .ai, service.conversation != nil {
                    Button {
                        service.clearConversation()
                        showsHistory = false
                        suggestions = []
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .frame(width: 28, height: 28)
                            .frame(width: 36, height: 32)
                            .contentShape(Rectangle())
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("开始新对话")
                    .accessibilityLabel("开始新对话")
                }
                if tab == .ai {
                    Button { showsHistory.toggle() } label: {
                        Image(systemName: showsHistory ? "clock.fill" : "clock.arrow.circlepath")
                            .frame(width: 28, height: 28)
                            .frame(width: 36, height: 32)
                            .contentShape(Rectangle())
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help(showsHistory ? "关闭历史" : "讲解历史")
                    .accessibilityLabel("讲解历史")
                }
                Button {
                    settingsTab = "ai"
                    openSettings()
                } label: {
                    Image(systemName: "gearshape")
                        .frame(width: 28, height: 28)
                        .frame(width: 36, height: 32)
                        .contentShape(Rectangle())
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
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
                        .foregroundStyle(relay.lastError == nil ? Color.secondary : StudyAppearance.warningText)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 11)
        .padding(.bottom, 9)
        .overlay(alignment: .bottom) {
            Rectangle().fill(StudyAppearance.macHair).frame(height: 1)
        }
    }

    private var empty: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !outlineTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: "book")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(contextSettingLabel)
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(StudyAppearance.appAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(StudyAppearance.appAccentSoft, in: Capsule())
                }
                HStack(alignment: .top, spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(StudyAppearance.accentSurface)
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(StudyAppearance.appAccent)
                    }
                    .frame(width: 23, height: 23)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(hasDocumentTitle ? "从这一页开始问" : "开始问 AI")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(StudyAppearance.appInkStrong)
                        Text(hasDocumentTitle
                             ? "询问当前页面、公式推导或课程内容；也可以在正文中选中文字后右键「讲一讲」。"
                             : "打开课程文档后，提问可关联当前页；也可以先在下方输入问题。")
                            .font(.system(size: 11.5))
                            .lineSpacing(3.6)
                            .foregroundStyle(StudyAppearance.appInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StudyAppearance.macPanelCard, in: RoundedRectangle(cornerRadius: StudyAppearance.macRadiusCard, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: StudyAppearance.macRadiusCard, style: .continuous)
                        .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.04), radius: 7, x: 0, y: 2)
                if !service.hasProfile {
                    Button("配置 AI 服务") {
                        settingsTab = "ai"
                        openSettings()
                    }
                    .buttonStyle(MacCompactPrimaryButtonStyle())
                } else {
                    suggestionRow(label: "可以这样问",
                                  items: displayedSuggestions,
                                  isPredicting: predictingSuggestions) { text in
                        askSuggested(text)
                    }
                }
            }
            .padding(.horizontal, 13)
            .padding(.top, 13)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var hasDocumentTitle: Bool {
        !outlineTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var contextSettingLabel: String {
        let included = service.settings.includeDocumentByDefault
        let title = outlineTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let short = title.count > 18 ? String(title.prefix(18)) + "…" : title
        return included ? "当前页 · \(short)" : "仅提问 · \(short)"
    }

    private var displayedSuggestions: [String] {
        suggestions.isEmpty ? Self.fallbackSuggestions : suggestions
    }

    private var suggestionKey: String {
        guard tab == .ai else { return "off" }
        let conv = service.conversation
        let phase: String
        if let conv {
            phase = conv.running ? "running" : "done:\(conv.id.uuidString):\(conv.answer.count)"
        } else {
            phase = "empty"
        }
        return [
            phase,
            outlineTitle,
            String(pageExcerpt.prefix(120)),
            service.settings.suggestionProfileID?.uuidString ?? "auto",
            service.settings.includeDocumentByDefault ? "doc" : "nodoc"
        ].joined(separator: "|")
    }

    private func refreshSuggestions() async {
        suggestions = []
        guard tab == .ai, service.hasProfile, service.settings.suggestionProfile() != nil else {
            predictingSuggestions = false
            return
        }
        if let conversation = service.conversation, conversation.running || conversation.answer.isEmpty {
            predictingSuggestions = false
            return
        }
        let title = outlineTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let excerpt = pageExcerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        let contextText = excerpt.isEmpty ? title : excerpt
        guard !contextText.isEmpty else {
            predictingSuggestions = false
            return
        }
        predictingSuggestions = true
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        let conversation = service.conversation
        let recent = conversation?.chatTurns.filter { $0.role == .user }.map(\.text) ?? []
        let latestQuestion = conversation?.chatTurns.last(where: { $0.role == .user })?.text
        let latestAnswer = conversation?.answer
        do {
            let items = try await service.nextPDFQuestions(
                title: title.isEmpty ? "课程文档" : title,
                pageNumber: nil,
                excerpt: String(contextText.prefix(4000)),
                recentQuestions: Array(recent.suffix(4)),
                latestQuestion: latestQuestion,
                latestAnswer: latestAnswer
            )
            guard !Task.isCancelled else { return }
            suggestions = Array(items.prefix(3))
        } catch {
            if !Task.isCancelled { suggestions = [] }
        }
        if !Task.isCancelled { predictingSuggestions = false }
    }

    private var followUpSuggestions: some View {
        Group {
            if service.hasProfile, !service.isRunning, !service.followUpBlocked,
               !showsHistory, service.conversation != nil {
                suggestionRow(label: "接着问",
                              items: displayedSuggestions,
                              isPredicting: predictingSuggestions,
                              isDisabled: service.isRunning || service.followUpBlocked) { text in
                    askSuggested(text)
                }
                .padding(.horizontal, 14)
                .padding(.top, 7)
                .padding(.bottom, 2)
            }
        }
    }

    private func suggestionRow(label: String, items: [String], isPredicting: Bool = false,
                               isDisabled: Bool = false, action: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text(label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(StudyAppearance.appMuted)
                if isPredicting {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.8)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 2)
            MacAssistantFlowLayout(spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, text in
                    MacAssistantSuggestionChip(text: text) { action(text) }
                        .disabled(isDisabled)
                }
            }
        }
    }

    private var history: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("讲解记录")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(StudyAppearance.appInkStrong)
                Spacer(minLength: 4)
                if service.canUndoHistoryDelete {
                    Button {
                        service.undoDeleteHistory()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("撤销删除")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(StudyAppearance.accentText)
                        .padding(.horizontal, 6)
                        .frame(height: 22)
                        .background(StudyAppearance.appAccentSoft, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("恢复最近一次删除的讲解记录")
                    .accessibilityLabel("撤销删除")
                }
                if !service.history.isEmpty {
                    Button {
                        confirmClearHistory = true
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "trash")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("清空")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(StudyAppearance.appMuted)
                        .padding(.horizontal, 6)
                        .frame(height: 22)
                        .background(StudyAppearance.appSurface2, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("清空全部讲解记录")
                    .accessibilityLabel("清空全部讲解记录")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider().overlay(StudyAppearance.macHair)
            if service.history.isEmpty {
                ContentUnavailableView("还没有讲解记录", systemImage: "clock")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(service.history) { summary in
                    HStack(alignment: .top, spacing: 4) {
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
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Button {
                            pendingHistoryDelete = summary
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(StudyAppearance.appMuted)
                                .frame(width: 24, height: 24)
                                .background(StudyAppearance.appSurface2, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("删除这条讲解记录")
                        .accessibilityLabel("删除讲解记录")
                        .padding(.top, 1)
                    }
                    .contextMenu {
                        Button("打开") { open(summary) }
                        Divider()
                        Button("删除记录", role: .destructive) { pendingHistoryDelete = summary }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .contentMargins(.horizontal, 8, for: .scrollContent)
            }
        }
        .confirmationDialog("删除这条讲解记录？", isPresented: Binding(
            get: { pendingHistoryDelete != nil },
            set: { if !$0 { pendingHistoryDelete = nil } }
        ), titleVisibility: .visible, presenting: pendingHistoryDelete) { summary in
            Button("删除", role: .destructive) {
                service.deleteHistory([summary.id])
                pendingHistoryDelete = nil
            }
            Button("取消", role: .cancel) { pendingHistoryDelete = nil }
        } message: { _ in
            Text("删除后可在历史顶部点「撤销删除」恢复最近一次删除。")
        }
        .confirmationDialog("清空全部讲解记录？", isPresented: $confirmClearHistory, titleVisibility: .visible) {
            Button("清空 \(service.history.count) 条记录", role: .destructive) {
                service.deleteHistory(Set(service.history.map(\.id)))
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后可在历史顶部点「撤销删除」恢复最近一次删除。")
        }
    }

    @ViewBuilder private var composer: some View {
        let controlsDisabled = !service.hasProfile || service.isRunning || service.followUpBlocked
        let hintActive = hintLevel != nil && !controlsDisabled
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                MacMultilineInput(placeholder: composerPrompt, text: $draft,
                                  minHeight: 44, maxHeight: 140, font: .body,
                                  horizontalPadding: 12, verticalPadding: 10,
                                  showsSurface: false,
                                  disabled: !service.hasProfile || service.followUpBlocked,
                                  focus: $inputFocused,
                                  accessibilityLabel: composerPrompt)
                    .frame(maxWidth: .infinity)
                HStack(spacing: 4) {
                    Menu {
                        Button {
                            hintLevel = nil
                        } label: {
                            if hintLevel == nil {
                                Label("不指定", systemImage: "checkmark")
                            } else {
                                Text("不指定")
                            }
                        }
                        Divider()
                        ForEach(AIHintTier.allCases) { tier in
                            Button {
                                hintLevel = tier
                            } label: {
                                if hintLevel == tier {
                                    Label(tier.title, systemImage: "checkmark")
                                } else {
                                    Text(tier.title)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "lightbulb")
                                .font(.system(size: 11))
                            Text(hintLevel?.title ?? "提示")
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                                .opacity(0.7)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(hintActive ? StudyAppearance.accentText : Color.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 6)
                        .background(hintHover && !controlsDisabled ? Color.primary.opacity(0.06) : Color.clear, in: Capsule())
                        .contentShape(Rectangle())
                    }
                    .fixedSize()
                    .buttonStyle(.plain)
                    .onHover { hintHover = $0 }
                    .opacity(controlsDisabled ? 0.45 : 1)
                    .disabled(controlsDisabled)
                    .help(hintLevel == nil ? "选择提示层级" : "当前提示层级：\(hintLevel?.title ?? "")")
                    .accessibilityLabel("提示层级")
                    .accessibilityValue(hintLevel?.title ?? "不指定")

                    Menu {
                        ForEach(MacAskReasoning.options(for: profile)) { option in
                            Button {
                                reasoningRaw = option.rawValue
                            } label: {
                                if resolvedReasoning == option {
                                    Label(option.title, systemImage: "checkmark")
                                } else {
                                    Text(option.title)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "brain")
                                .font(.system(size: 11))
                            Text("思考 \(resolvedReasoning.title)")
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                                .opacity(0.7)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(resolvedReasoning == .service ? Color.secondary : StudyAppearance.accentText)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .fixedSize()
                    .buttonStyle(.plain)
                    .opacity(controlsDisabled ? 0.45 : 1)
                    .disabled(controlsDisabled)
                    .help("思考强度：\(resolvedReasoning.title)")
                    .accessibilityLabel("思考强度")
                    .accessibilityValue(resolvedReasoning.title)

                    Spacer(minLength: 0)
                    Button {
                        send()
                    } label: {
                        Image(systemName: "arrow.up")
                    }
                    .buttonStyle(PrimaryFillIconButtonStyle())
                    .disabled(!canSend)
                    .help("发送（⌘↩）")
                    .keyboardShortcut(.return, modifiers: [.command])
                    .accessibilityLabel("发送")
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 2)
                .frame(minHeight: 44)
            }
            .background(StudyAppearance.macField, in: RoundedRectangle(cornerRadius: StudyAppearance.macRadiusInput, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: StudyAppearance.macRadiusInput, style: .continuous)
                    .strokeBorder(inputFocused ? StudyAppearance.accentText.opacity(0.55) : StudyAppearance.appSeparator,
                                  lineWidth: inputFocused ? 1.2 : 1)
            }
            .overlay {
                RoundedRectangle(cornerRadius: StudyAppearance.macRadiusInput + 2, style: .continuous)
                    .stroke(StudyAppearance.appAccentSoft, lineWidth: 2)
                    .padding(-2)
                    .opacity(inputFocused ? 1 : 0)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var canSend: Bool {
        guard service.hasProfile, !service.followUpBlocked, !service.isRunning else { return false }
        return !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || (service.conversation != nil && hintLevel != nil)
    }

    private var composerPrompt: String {
        let included = service.settings.includeDocumentByDefault
        if service.conversation == nil {
            return included && hasDocumentTitle ? "向 AI 提问当前页…" : "向 AI 提问…"
        }
        if service.followUpBlocked { return "生成已中断，请先重试" }
        return "继续追问…"
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let hintOnlyFollowUp = service.conversation != nil && hintLevel != nil
        guard !service.isRunning, !text.isEmpty || hintOnlyFollowUp else { return }
        let content = text.isEmpty ? "请按所选提示层级继续回答。" : text
        let accepted: Bool
        if service.conversation == nil {
            accepted = onAsk(content, hintLevel, reasoning)
        } else {
            accepted = service.followUp(content, hintLevel: hintLevel, reasoning: reasoning)
        }
        if accepted {
            showsHistory = false
            draft = ""
            hintLevel = nil
        }
    }

    private func askSuggested(_ text: String) {
        guard !service.isRunning, service.hasProfile else { return }
        if service.conversation == nil {
            if onAsk(text, nil, reasoning) { showsHistory = false }
        } else if !service.followUpBlocked {
            _ = service.followUp(text, hintLevel: nil, reasoning: reasoning)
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

struct MacConversationCard: View {
    @ObservedObject var conversation: AIConversation
    let context: MacAIConversationContext?
    let onOpenCitation: (AICitationSource) -> Void
    @State private var copied = false

    private var hasAnswer: Bool {
        !conversation.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var contextText: String {
        if let context {
            let state = context.documentIncluded ? "已关联当前页" : "仅基于问题回答"
            return context.documentIncluded ? "已读取当前页" : state
        }
        return "对话讲解"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            cardHeader
            if conversation.running || conversation.thinking {
                statusRow
            }
            ZStack(alignment: .bottomTrailing) {
                MacAnswerView(markdown: "", turns: conversation.chatTurns, streaming: conversation.running)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if !hasAnswer, !conversation.running, conversation.issue == nil {
                    Color.clear.frame(height: 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !conversation.running, conversation.answer.isEmpty,
               let status = conversation.currentVersion?.status, status != .complete {
                HStack(spacing: 8) {
                    Text(status == .stopped ? "已停止生成" : "生成未完成")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button(status == .interrupted ? "重试" : "重新生成") { conversation.retry() }
                        .buttonStyle(.link)
                        .font(.caption)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
            }
            if let issue = conversation.issue {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(StudyAppearance.warningText)
                    Text(issue)
                        .font(.caption)
                        .foregroundStyle(StudyAppearance.warningText)
                        .lineLimit(4)
                    Spacer(minLength: 0)
                    if !conversation.running {
                        Button("重试") { conversation.retry() }
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            if conversation.canContinueHint {
                HStack(spacing: 8) {
                    Image(systemName: "lightbulb")
                        .font(.system(size: 10))
                        .foregroundStyle(StudyAppearance.appAccent)
                    Text("先提示了思路，需要完整推导吗？")
                        .font(.system(size: 10.8))
                        .foregroundStyle(StudyAppearance.appMuted)
                    Spacer(minLength: 0)
                    Button("继续完整讲解") { conversation.continueExplanation() }
                        .buttonStyle(.link)
                        .font(.system(size: 11, weight: .medium))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(StudyAppearance.appAccentSoft)
            }
            if !conversation.citations.isEmpty {
                citationArea
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 11)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(StudyAppearance.macPanelCard, in: RoundedRectangle(cornerRadius: StudyAppearance.macRadiusCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: StudyAppearance.macRadiusCard, style: .continuous)
                .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
        )
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
    }

    private var cardHeader: some View {
        HStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(StudyAppearance.accentSurface)
                Image(systemName: "sparkles")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(StudyAppearance.appAccent)
            }
            .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text("知序 AI")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(StudyAppearance.appInk)
                Text(contextText)
                    .font(.system(size: 9.8))
                    .foregroundStyle(StudyAppearance.appMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if hasAnswer {
                Button {
                    copyAnswer()
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(copied ? StudyAppearance.appAccent : StudyAppearance.appMuted)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(copied ? "已拷贝" : "拷贝回答")
                .accessibilityLabel("拷贝回答")
            }
        }
        .padding(.bottom, 5)
    }

    private var statusRow: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.mini)
            Text(conversation.thinking ? "正在思考…" : (hasAnswer ? "正在继续生成…" : "正在生成…"))
                .font(.system(size: 10.8))
                .foregroundStyle(StudyAppearance.appMuted)
            Spacer(minLength: 0)
        }
        .padding(.bottom, 4)
    }

    private var citationArea: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(conversation.citations.enumerated()), id: \.element.id) { index, citation in
                        Button {
                            onOpenCitation(citation)
                        } label: {
                            HStack(spacing: 5) {
                                Text("\(index + 1)")
                                    .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                    .foregroundStyle(StudyAppearance.appAccent)
                                    .frame(width: 16, height: 16)
                                    .background(StudyAppearance.appAccentSoft, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                Text(citation.title)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(StudyAppearance.appInk)
                                    .lineLimit(1)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(StudyAppearance.appMuted)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 5)
                            .background(StudyAppearance.macPanelCard, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("打开原文：\(citation.title)")
                    }
                }
            }
            if let first = conversation.citations.first,
               let snippet = first.snippet?.trimmingCharacters(in: .whitespacesAndNewlines), !snippet.isEmpty {
                sourceSnippet(snippet, citation: first)
            } else {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(StudyAppearance.appAccent)
                    Text("已引用 \(conversation.citations.count) 处原文")
                        .font(.system(size: 10.2))
                        .foregroundStyle(StudyAppearance.appMuted)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.top, 6)
    }

    private func sourceSnippet(_ snippet: String, citation: AICitationSource) -> some View {
        let display = snippet.count > 220 ? String(snippet.prefix(220)) + "…" : snippet
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("原文摘录")
                    .font(.system(size: 9.8, weight: .semibold))
                Spacer(minLength: 4)
                Text(citation.title)
                    .font(.system(size: 9.8))
                    .lineLimit(1)
            }
            .foregroundStyle(StudyAppearance.appMuted)
            HStack(alignment: .top, spacing: 7) {
                RoundedRectangle(cornerRadius: 1)
                    .fill(StudyAppearance.appAccentLine)
                    .frame(width: 2)
                Text(display)
                    .font(.system(size: 10.8))
                    .lineSpacing(3.5)
                    .foregroundStyle(StudyAppearance.appInk)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StudyAppearance.appSurface2, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
        )
        .help(snippet)
    }

    private func copyAnswer() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(conversation.answer, forType: .string)
        copied = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { copied = false }
        }
    }
}

private struct MacAssistantSuggestionChip: View {
    let text: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(hovering ? StudyAppearance.accentText : StudyAppearance.appInk)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 250, alignment: .leading)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(hovering && isEnabled ? StudyAppearance.appAccentSoftStrong : StudyAppearance.macPanelCard, in: Capsule())
                .overlay(Capsule().strokeBorder(hovering && isEnabled ? StudyAppearance.appAccentLine : StudyAppearance.macHair, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .onHover { hovering = $0 }
    }
}

private struct MacAssistantFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? max(0, x - spacing), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct MacOutlineNode: Identifiable, Equatable {
    let id: String
    let title: String
    let headingID: String?
    let level: Int
    let isQuestionGroup: Bool
    let children: [MacOutlineNode]
}

enum MacOutlineBuilder {
    static func build(_ headings: [ReaderWebState.Heading]) -> [MacOutlineNode] {
        mergeQuestionSections(buildTree(headings))
    }

    private static func buildTree(_ headings: [ReaderWebState.Heading]) -> [MacOutlineNode] {
        var result: [MacOutlineNode] = []
        var index = 0
        while index < headings.count {
            let heading = headings[index]
            var end = index + 1
            while end < headings.count, headings[end].level > heading.level { end += 1 }
            let children = buildTree(Array(headings[(index + 1)..<end]))
            result.append(MacOutlineNode(id: "heading:" + heading.id, title: heading.title,
                                         headingID: heading.id, level: heading.level,
                                         isQuestionGroup: false, children: children))
            index = end
        }
        return result
    }

    private static func mergeQuestionSections(_ nodes: [MacOutlineNode]) -> [MacOutlineNode] {
        let processed = nodes.map { node in
            MacOutlineNode(id: node.id, title: node.title, headingID: node.headingID,
                           level: node.level, isQuestionGroup: node.isQuestionGroup,
                           children: mergeQuestionSections(node.children))
        }
        guard let questionIndex = processed.firstIndex(where: {
                isQuestionSection($0.title) && $0.children.contains { questionNumber($0.title) != nil }
              }),
              let answerIndex = processed.firstIndex(where: {
                isAnswerSection($0.title) && $0.children.contains { questionNumber($0.title) != nil }
              }),
              questionIndex != answerIndex else { return processed }
        let questionSection = processed[questionIndex]
        let answerSection = processed[answerIndex]
        var answers: [Int: MacOutlineNode] = [:]
        for child in answerSection.children {
            if let number = questionNumber(child.title), answers[number] == nil { answers[number] = child }
        }
        var used = Set<String>()
        var groups: [MacOutlineNode] = []
        for stem in questionSection.children {
            guard let number = questionNumber(stem.title),
                  let answer = answers[number], !used.contains(answer.id) else { continue }
            used.insert(stem.id)
            used.insert(answer.id)
            var children: [MacOutlineNode] = []
            if stem.headingID != nil || !stem.children.isEmpty {
                children.append(MacOutlineNode(id: stem.id + ":stem", title: "题面",
                                               headingID: stem.headingID, level: stem.level + 1,
                                               isQuestionGroup: false, children: stem.children))
            }
            if answer.children.isEmpty {
                if let id = answer.headingID {
                    children.append(MacOutlineNode(id: answer.id + ":answer", title: "解析",
                                                   headingID: id, level: answer.level + 1,
                                                   isQuestionGroup: false, children: []))
                }
            } else {
                children.append(contentsOf: answer.children)
            }
            groups.append(MacOutlineNode(id: "question-group-\(number)", title: "第 \(number) 题",
                                         headingID: nil, level: questionSection.level + 1,
                                         isQuestionGroup: true, children: children))
        }
        guard !groups.isEmpty else { return processed }
        let merged = MacOutlineNode(id: "question-pairs", title: "题目与解析",
                                    headingID: nil, level: questionSection.level,
                                    isQuestionGroup: false, children: groups)
        var result: [MacOutlineNode] = []
        var inserted = false
        for (index, node) in processed.enumerated() {
            if index == questionIndex || index == answerIndex {
                if !inserted { result.append(merged); inserted = true }
                let leftovers = node.children.filter { !used.contains($0.id) }
                if !leftovers.isEmpty {
                    result.append(MacOutlineNode(id: node.id, title: node.title, headingID: node.headingID,
                                                 level: node.level, isQuestionGroup: node.isQuestionGroup,
                                                 children: leftovers))
                }
                continue
            }
            result.append(node)
        }
        return result
    }

    static func questionNumber(_ raw: String) -> Int? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("第") {
            let rest = text.dropFirst().drop(while: \.isWhitespace)
            let digits = rest.prefix(while: \.isNumber)
            guard !digits.isEmpty, let number = Int(digits) else { return nil }
            let after = rest.dropFirst(digits.count).drop(while: \.isWhitespace)
            return after.first == "题" ? number : nil
        }
        let digits = text.prefix(while: \.isNumber)
        guard !digits.isEmpty, let number = Int(digits) else { return nil }
        let after = text.dropFirst(digits.count).drop(while: \.isWhitespace)
        guard let first = after.first, ".．、:：)）".contains(first) else { return nil }
        return number
    }

    private static func isQuestionSection(_ title: String) -> Bool {
        let text = title.replacingOccurrences(of: " ", with: "")
        return (text.contains("题目") || text.contains("问题") || text.contains("试题"))
            && !text.contains("答案") && !text.contains("解析") && !text.contains("解答")
    }

    private static func isAnswerSection(_ title: String) -> Bool {
        let text = title.replacingOccurrences(of: " ", with: "")
        return text.contains("答案") || text.contains("解析") || text.contains("解答")
    }
}

struct MacOutlineContent: View {
    let items: [ReaderWebState.Heading]
    let activeID: String?
    let issue: String?
    let onSelect: (String) -> Void
    let onDismissIssue: () -> Void
    @State private var collapsed = Set<String>()

    var body: some View {
        VStack(spacing: 0) {
            if let issue {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(StudyAppearance.warningText)
                        .padding(.top, 1)
                    Text(issue)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { onDismissIssue() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .frame(width: 36, height: 32)
                            .contentShape(Rectangle())
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭提示")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                Divider()
            }
            if items.isEmpty {
                ContentUnavailableView("本篇没有目录", systemImage: "list.bullet.indent",
                                       description: Text("使用标题（#）标记的段落会显示在这里。"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List {
                        HStack {
                            Text("本页内容")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(StudyAppearance.appMuted)
                            Spacer(minLength: 0)
                            if let activeTitle {
                                Text(activeTitle)
                                    .font(.system(size: 10))
                                    .foregroundStyle(StudyAppearance.appMuted)
                                    .lineLimit(1)
                            }
                        }
                        .listRowSeparator(.hidden)
                        .padding(.horizontal, 2)
                        ForEach(outlineNodes) { node in
                            MacOutlineRow(node: node, collapsed: $collapsed, activeID: activeID, onSelect: onSelect)
                                .listRowSeparator(.hidden)
                        }
                    }
                    .listStyle(.inset)
                    .scrollContentBackground(.hidden)
                    .contentMargins(.horizontal, 8, for: .scrollContent)
                    .onAppear {
                        expandPath(to: activeID, in: outlineNodes)
                        DispatchQueue.main.async { scrollToActive(proxy, animated: false) }
                    }
                    .onChange(of: activeID) { _, next in
                        expandPath(to: next, in: outlineNodes)
                        DispatchQueue.main.async {
                            withAnimation(.easeOut(duration: 0.18)) { scrollToActive(proxy, animated: true) }
                        }
                    }
                }
            }
        }
    }

    private var outlineNodes: [MacOutlineNode] {
        MacOutlineBuilder.build(items)
    }

    private func expandPath(to activeID: String?, in nodes: [MacOutlineNode]) {
        guard let activeID else { return }
        func contains(_ node: MacOutlineNode) -> Bool {
            node.headingID == activeID || node.children.contains(where: contains)
        }
        func visit(_ list: [MacOutlineNode]) -> Bool {
            for node in list where contains(node) {
                if !node.children.isEmpty { collapsed.remove(node.id) }
                if visit(node.children) { return true }
            }
            return false
        }
        _ = visit(nodes)
    }

    private var activeTitle: String? {
        guard let activeID, let item = items.first(where: { $0.id == activeID }) else { return nil }
        return item.title
    }

    private func scrollToActive(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let activeID else { return }
        if animated {
            proxy.scrollTo("heading:" + activeID, anchor: .center)
        } else {
            DispatchQueue.main.async { proxy.scrollTo("heading:" + activeID, anchor: .center) }
        }
    }
}

private struct MacOutlineRow: View {
    let node: MacOutlineNode
    @Binding var collapsed: Set<String>
    let activeID: String?
    let onSelect: (String) -> Void
    var depth = 0

    var body: some View {
        Group {
            if node.children.isEmpty {
                if let headingID = node.headingID {
                    Button { onSelect(headingID) } label: { label }
                        .buttonStyle(.plain)
                        .accessibilityLabel(node.title)
                        .accessibilityValue(node.headingID == activeID ? "当前阅读位置" : "")
                } else {
                    label
                }
            } else {
                DisclosureGroup(isExpanded: Binding(
                    get: { !collapsed.contains(node.id) },
                    set: { expanded in
                        if expanded { collapsed.remove(node.id) } else { collapsed.insert(node.id) }
                    }
                )) {
                    ForEach(node.children) { child in
                        MacOutlineRow(node: child, collapsed: $collapsed, activeID: activeID, onSelect: onSelect, depth: depth + 1)
                            .listRowSeparator(.hidden)
                    }
                } label: {
                    if let headingID = node.headingID {
                        Button { onSelect(headingID) } label: { label }
                            .buttonStyle(.plain)
                            .accessibilityLabel(node.title)
                            .accessibilityValue(node.headingID == activeID ? "当前阅读位置" : "")
                    } else {
                        label
                    }
                }
            }
        }
        .id(node.id)
    }

    private var label: some View {
        let active = node.headingID != nil && node.headingID == activeID
        let isGroup = !node.children.isEmpty || node.isQuestionGroup
        return HStack(spacing: 6) {
            Text(node.title)
                .font(depth == 0 ? .callout.weight(.semibold) : (isGroup ? .subheadline.weight(.semibold) : .subheadline))
                .foregroundStyle(active ? StudyAppearance.accentText : (depth > 0 && !isGroup ? Color.secondary : Color.primary))
                .lineLimit(3)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if active {
                Text("当前")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(StudyAppearance.accentText)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(StudyAppearance.appAccentSoft, in: Capsule())
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 4)
        .background(active ? StudyAppearance.accentSurface : Color.clear,
                    in: RoundedRectangle(cornerRadius: StudyAppearance.macRadiusButton, style: .continuous))
        .contentShape(Rectangle())
    }
}

struct MacOutlineSheet: View {
    let title: String
    let items: [ReaderWebState.Heading]
    let activeID: String?
    let issue: String?
    let onSelect: (String) -> Void
    let onDismissIssue: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("本页目录").font(.headline)
                Spacer(minLength: 8)
                Button("完成") { onClose() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            Divider()
            MacOutlineContent(items: items, activeID: activeID, issue: issue,
                              onSelect: onSelect, onDismissIssue: onDismissIssue)
        }
        .frame(minWidth: 320, idealWidth: 360, minHeight: 400, idealHeight: 520)
    }
}
