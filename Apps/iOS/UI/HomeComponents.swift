import SwiftUI
import LearningCore
import PracticeCore

enum HomeAssistantSummary {
    static func activity(in items: [AssistantBackgroundTasks.Activity]) -> AssistantBackgroundTasks.Activity? {
        let visible = items.filter { $0.destination.kind != .weeklyPaper && $0.state != .cancelled }
        return visible.first { $0.state == .approval }
            ?? visible.first { $0.state == .running }
            ?? visible.first { !$0.seen }
    }
}

struct HomeActionPanel: View {
    @ObservedObject private var tasks = AssistantBackgroundTasks.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage("homeShortcuts") private var storedShortcuts: String?
    @State private var editing = false
    private var shortcuts: [HomeDestination] { HomeDestination.shortcuts(storedShortcuts) }
    let onOpen: (HomeDestination) -> Void
    let onTask: (AssistantTaskDestination) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("快捷操作").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("编辑快捷操作", systemImage: "slider.horizontal.3") { editing = true }
                    .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading),
                                      count: dynamicTypeSize.isAccessibilitySize ? 1 : 2), spacing: 8) {
                ForEach(shortcuts) { destination in
                    Button { onOpen(destination) } label: {
                        HStack(spacing: 8) {
                            CatalogIcon(symbol: destination.symbol, tint: destination.tint, size: 36)
                            Text(destination.title)
                                .font(.subheadline.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(.primary)
                        .padding(10)
                        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                        .background {
                            let shape = RoundedRectangle(cornerRadius: 19)
                            shape.fill(.thinMaterial)
                            shape.fill(destination.tint.opacity(0.07))
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 19))
                    }
                    .buttonStyle(CatalogPressStyle())
                    .accessibilityLabel(destination.title)
                }
            }
            if let activity = HomeAssistantSummary.activity(in: tasks.activities) {
                Button { onTask(activity.destination) } label: {
                    Label(activity.label, systemImage: activity.state.homeSymbol)
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(activity.state == .approval ? Color.orange : AppTheme.accent)
            }
        }
        .sheet(isPresented: $editing) {
            NavigationStack {
                List {
                    Section("显示") {
                        ForEach(shortcuts) { destination in Label(destination.title, systemImage: destination.symbol) }
                            .onDelete { offsets in
                                var updated = shortcuts
                                updated.remove(atOffsets: offsets)
                                storedShortcuts = updated.map(\.rawValue).joined(separator: ",")
                            }
                            .onMove { offsets, index in
                                var updated = shortcuts
                                updated.move(fromOffsets: offsets, toOffset: index)
                                storedShortcuts = updated.map(\.rawValue).joined(separator: ",")
                            }
                    }
                    Section("添加") {
                        ForEach(HomeDestination.allCases.filter { !shortcuts.contains($0) }) { destination in
                            Button(destination.title, systemImage: "plus.circle") {
                                storedShortcuts = (shortcuts + [destination]).map(\.rawValue).joined(separator: ",")
                            }
                        }
                    }
                }
                .environment(\.editMode, .constant(.active))
                .navigationTitle("快捷操作")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("恢复默认") { storedShortcuts = nil } }
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { editing = false } }
                }
            }
        }
    }
}

private extension AssistantBackgroundTasks.Activity.State {
    var homeSymbol: String {
        switch self {
        case .running: "clock"
        case .approval: "hand.raised"
        case .complete: "checkmark.circle"
        case .waitingForNetwork: "wifi.slash"
        case .interrupted, .failed: "exclamationmark.circle"
        case .cancelled: "stop.circle"
        }
    }
}
