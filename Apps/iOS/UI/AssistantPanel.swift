import SwiftUI
import LearningCore

enum AssistantTab: String, CaseIterable, Identifiable {
    case tools, ask, agent
    var id: String { rawValue }
    var title: String {
        switch self {
        case .tools: return "本页"
        case .ask: return "问 AI"
        case .agent: return "Agent"
        }
    }
    var symbol: String {
        switch self {
        case .tools: return "sidebar.right"
        case .ask: return "sparkles"
        case .agent: return "wand.and.stars"
        }
    }
}

struct AssistantPanelView: View {
    @Binding var tab: AssistantTab
    @Binding var presented: Bool
    let snapshot: CourseSnapshot?
    @ObservedObject var reader: ReaderController
    @ObservedObject var agentNotes: AgentNoteStore
    let aiContext: HomeAIContext?
    let agentCommand: String
    let agentNoteID: UUID?
    let onOpen: (ReaderDocumentTarget) -> Void

    private var hasTools: Bool { snapshot != nil && reader.state?.hasDocument == true }
    private var availableTabs: [AssistantTab] { hasTools ? [.tools, .ask, .agent] : [.ask, .agent] }

    var body: some View {
        VStack(spacing: 0) {
            Picker("助手", selection: $tab) {
                ForEach(availableTabs) { item in
                    Label(item.title, systemImage: item.symbol).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            ZStack {
                if hasTools {
                    ReaderToolsView(snapshot: snapshot, reader: reader, presented: $presented, onOpen: onOpen)
                        .opacity(tab == .tools ? 1 : 0)
                        .allowsHitTesting(tab == .tools)
                        .accessibilityHidden(tab != .tools)
                }
                HomeAIView(context: aiContext, onClose: { presented = false })
                    .id(aiContext?.title ?? "ask")
                    .opacity(tab == .ask ? 1 : 0)
                    .allowsHitTesting(tab == .ask)
                    .accessibilityHidden(tab != .ask)
                AgentWorkspaceView(notes: agentNotes, initialCommand: agentCommand, initialNoteID: agentNoteID, onClose: { presented = false })
                    .id(agentCommand + (agentNoteID?.uuidString ?? ""))
                    .opacity(tab == .agent ? 1 : 0)
                    .allowsHitTesting(tab == .agent)
                    .accessibilityHidden(tab != .agent)
            }
        }
        .inspectorColumnWidth(min: 320, ideal: 380, max: 520)
        .onAppear { normalizeTab() }
        .onChange(of: hasTools) { _, _ in normalizeTab() }
    }

    private func normalizeTab() {
        if tab == .tools && !hasTools { tab = .ask }
    }
}
