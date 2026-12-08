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
            header
            Divider()
            ReaderToolsView(snapshot: snapshot, reader: reader, onOpen: onOpen)
        }
        .inspectorColumnWidth(min: 320, ideal: 380, max: 520)
        .sheet(isPresented: $savedStudies) { StudyLibraryView(courseID: courseID) }
    }

    private var header: some View {
        ZStack {
            Text("本页").font(.headline)
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button { savedStudies = true } label: {
                    Image(systemName: "tray.full")
                        .font(.body.weight(.medium))
                        .frame(width: 34, height: 34)
                        .background(Color(.secondarySystemBackground), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("本地讲解")
                Button { presented = false } label: {
                    Text("完成")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background(Color(.secondarySystemBackground), in: Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭本页工具")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}
