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

    private func displayToggle(_ title: String, id: String) -> some View {
        Toggle(title, isOn: Binding(
            get: { hidden[id] == nil },
            set: { show in
                if show { restore(id) } else { hide(id, title) }
            }))
    }
    let onOpen: (HomeDestination) -> Void
    let onTask: (AssistantTaskDestination) -> Void
    @Binding var preference: HomeResumePreference
    let hidden: [String: String]
    let hide: (String, String) -> Void
    let restore: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("快捷操作").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("编辑首页", systemImage: "slider.horizontal.3") { editing = true }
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
                        .background(destination.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(destination.tint.opacity(0.12), lineWidth: 1)
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 18))
                    }
                    .buttonStyle(CatalogPressStyle())
                    .accessibilityLabel(destination.title)
                    .homeHideAction {
                        storedShortcuts = shortcuts.filter { $0 != destination }.map(\.rawValue).joined(separator: ",")
                    }
                }
            }
            if hidden["assistant-activity"] == nil, let activity = HomeAssistantSummary.activity(in: tasks.activities) {
                Button { onTask(activity.destination) } label: {
                    Label(activity.label, systemImage: activity.state.homeSymbol)
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(activity.state == .approval ? Color.orange : AppTheme.accent)
                .homeHideAction { hide("assistant-activity", "助手任务") }
            }
        }
        .sheet(isPresented: $editing) {
            NavigationStack {
                List {
                    Section("首页") {
                        Picker("优先继续", selection: $preference) {
                            ForEach(HomeResumePreference.allCases) { Text($0.title).tag($0) }
                        }
                    }
                    Section("显示区域") {
                        displayToggle("继续学习", id: "continue")
                        displayToggle("专注入口", id: "focus")
                        displayToggle("今日清单与安排", id: "goal")
                        displayToggle("现在可以做什么", id: "recommendations")
                    }
                    if !hidden.isEmpty {
                        Section("已从首页隐藏") {
                            ForEach(hidden.keys.sorted(), id: \.self) { key in
                                Button(hidden[key] ?? key, systemImage: "arrow.uturn.backward") { restore(key) }
                            }
                        }
                    }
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
                .navigationTitle("编辑首页")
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
