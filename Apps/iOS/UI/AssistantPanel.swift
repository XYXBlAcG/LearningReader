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

    var body: some View {
        VStack(spacing: 0) {
            Picker("助手", selection: $tab) {
                ForEach(AssistantTab.allCases) { item in
                    Label(item.title, systemImage: item.symbol).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Group {
                switch tab {
                case .tools:
                    ReaderToolsView(snapshot: snapshot, reader: reader, presented: $presented, onOpen: onOpen)
                case .ask:
                    HomeAIView(context: aiContext, onClose: { presented = false })
                        .id(aiContext?.title ?? "ask")
                case .agent:
                    AgentWorkspaceView(
                        notes: agentNotes,
                        initialCommand: agentCommand,
                        initialNoteID: agentNoteID,
                        onClose: { presented = false }
                    )
                    .id((agentCommand) + (agentNoteID?.uuidString ?? ""))
                }
            }
        }
        .inspectorColumnWidth(min: 320, ideal: 380, max: 520)
    }
}
