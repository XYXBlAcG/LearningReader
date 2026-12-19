import SwiftUI
import LearningCore

enum AssistantTab: String, CaseIterable, Identifiable {
    case tools, ask, agent, tasks
    var id: String { rawValue }
    var title: String {
        switch self {
        case .tools: return "本页"
        case .ask: return "问 AI"
        case .agent: return "Agent"
        case .tasks: return "任务"
        }
    }
    var symbol: String {
        switch self {
        case .tools: return "sidebar.right"
        case .ask: return "sparkles"
        case .agent: return "wand.and.stars"
        case .tasks: return "list.bullet.rectangle"
        }
    }
}

struct ReaderToolsPanel: View {
    @Binding var presented: Bool
    let snapshot: CourseSnapshot?
    @ObservedObject var reader: ReaderController
    let onOpen: (ReaderDocumentTarget) -> Void
    let onOpenHeading: (ReaderDocumentTarget, @escaping (Bool) -> Void) -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ReaderToolsView(snapshot: snapshot, reader: reader, onOpen: onOpen, onOpenHeading: onOpenHeading)
        }
        .inspectorColumnWidth(min: 320, ideal: 380, max: 520)
    }

    private var header: some View {
        ZStack {
            Text("本页").font(.headline)
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                PanelCloseButton(label: "关闭本页工具") { presented = false }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}
