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
    let courseID: String?
    let onOpen: (ReaderDocumentTarget) -> Void
    @State private var savedStudies = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("本页").font(.headline)
                Spacer()
                Button("本地讲解", systemImage: "tray.full") { savedStudies = true }
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
                Button("完成") { presented = false }
                    .font(.subheadline.weight(.medium))
                    .accessibilityLabel("关闭本页工具")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            ReaderToolsView(snapshot: snapshot, reader: reader, presented: $presented, onOpen: onOpen, showsClose: false)
        }
        .inspectorColumnWidth(min: 320, ideal: 380, max: 520)
        .sheet(isPresented: $savedStudies) { StudyLibraryView(courseID: courseID) }
    }
}
