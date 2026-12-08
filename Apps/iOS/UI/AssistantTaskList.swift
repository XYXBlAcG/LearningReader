import SwiftUI
import AICore

struct AssistantTaskList: View {
    @Environment(\.hubBottomInset) private var hubBottomInset
    @ObservedObject private var tasks = AssistantBackgroundTasks.shared
    @State private var debugTask: AssistantBackgroundTasks.Activity?
    @AppStorage(AITaskDebugStore.enableKey) private var debugEnabled = false
    @State private var opened: AssistantTaskDestination?

    var body: some View {
        Group {
            if tasks.activities.isEmpty && tasks.storageIssue == nil {
                ContentUnavailableView("暂无 AI 任务", systemImage: "list.bullet.rectangle")
            } else {
                List {
                    if let issue = tasks.storageIssue { Text(issue).font(.footnote).foregroundStyle(.secondary) }
                    let active = tasks.activities.filter { $0.state.isActive }
                    let waiting = tasks.activities.filter { $0.state == .waitingForNetwork }
                    let history = tasks.activities.filter { !$0.state.isActive && $0.state != .waitingForNetwork }
                    if !active.isEmpty {
                        Section("进行中") { ForEach(active, content: row) }
                    }
                    if !waiting.isEmpty {
                        Section("等待网络") { ForEach(waiting, content: row) }
                    }
                    if !history.isEmpty {
                        Section("任务记录") { ForEach(history, content: row) }
                    }
                }
                .listStyle(.insetGrouped)
                .contentMargins(.bottom, hubBottomInset, for: .scrollContent)
            }
        }
        .modifier(AssistantTaskPresentation(selection: $opened))
        .sheet(item: $debugTask) { task in
            AITaskDebugView(title: task.destination.kind.title,
                            keys: [task.destination.id.uuidString, task.destination.resultID?.uuidString].compactMap { $0 })
        }
    }

    private func row(_ task: AssistantBackgroundTasks.Activity) -> some View {
        HStack {
            Button { opened = task.destination } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(task.destination.kind.title).font(.subheadline.weight(.semibold))
                    if let detail = task.detail { Text(detail).font(.footnote).lineLimit(2) }
                    if let issue = task.issue { Text(issue).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    Text(task.startedAt, format: .dateTime.month().day().hour().minute())
                        .font(.caption).foregroundStyle(.secondary)
                }
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if task.state == .running { ProgressView().controlSize(.small) }
            Text(task.state.rawValue).font(.caption).foregroundStyle(.secondary)
            if tasks.canResume(task.destination) {
                Button("继续", systemImage: "arrow.clockwise") { tasks.resume(task.destination) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
            if tasks.canCancel(task.id) {
                Button("停止", systemImage: "stop.circle", role: .destructive) { tasks.cancel(task.id) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
        }
        .contextMenu {
            if debugEnabled {
                Button("查看调试日志", systemImage: "ladybug") { debugTask = task }
            }
        }
        .swipeActions {
            if !task.state.isActive {
                Button("移除记录", systemImage: "trash", role: .destructive) { tasks.remove(task.id) }
            }
        }
    }
}

struct AssistantFloatingEntry: View {
    static let preference = "showFloatingAssistant"
    @AppStorage(preference) private var visible = true
    @AppStorage("assistantFloatingRight") private var right = true
    @AppStorage("assistantFloatingHeight") private var height = 0.73
    @GestureState private var drag = CGSize.zero
    @ObservedObject private var tasks = AssistantBackgroundTasks.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onOpen: (AssistantTab) -> Void

    var body: some View {
        if visible {
            GeometryReader { geometry in
                let size = geometry.size
                let inset: CGFloat = 32
                let span = max(1, size.height - inset * 2)
                let x = right ? size.width - inset : inset
                let y = inset + span * height
                let count = tasks.activities.count(where: { $0.state.isActive })
                Menu {
                    Button("问 AI", systemImage: "sparkles") { onOpen(.ask) }
                    Button("Agent", systemImage: "wand.and.stars") { onOpen(.agent) }
                    Button("AI 任务", systemImage: "list.bullet.rectangle") { onOpen(.tasks) }
                } label: {
                    Image(systemName: "sparkles")
                        .font(.title3.weight(.semibold))
                        .frame(width: 46, height: 46)
                        .foregroundStyle(.primary)
                        .background(.regularMaterial, in: Circle())
                        .overlay(alignment: .topTrailing) {
                            if count > 0 {
                                Text(count, format: .number).font(.caption2.weight(.bold))
                                    .padding(4).background(AppTheme.accent, in: Circle()).foregroundStyle(.white)
                            }
                        }
                }
                .accessibilityLabel("知序助手")
                .accessibilityValue(count > 0 ? "\(count) 项任务进行中" : "")
                .simultaneousGesture(DragGesture(minimumDistance: 9, coordinateSpace: .named("assistantFloating"))
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                            right = x + value.translation.width >= size.width / 2
                            height = min(1, max(0, (y + value.translation.height - inset) / span))
                        }
                    })
                .position(x: min(size.width - inset, max(inset, x + drag.width)),
                          y: min(size.height - inset, max(inset, y + drag.height)))
            }
            .coordinateSpace(name: "assistantFloating")
        }
    }
}

struct AssistantQuickLauncher: View {
    @AppStorage(AssistantFloatingEntry.preference) private var enabled = true
    @State private var sheet: AssistantTab?

    var body: some View {
        Group {
            if enabled {
                Menu {
                    Button("问 AI", systemImage: AssistantTab.ask.symbol) { sheet = .ask }
                    Button("Agent", systemImage: AssistantTab.agent.symbol) { sheet = .agent }
                    Button("AI 任务", systemImage: AssistantTab.tasks.symbol) { sheet = .tasks }
                } label: {
                    Image(systemName: "sparkles").accessibilityLabel("知序助手")
                }
            }
        }
        .sheet(item: $sheet) { page in
            AssistantUnifiedSheet(initial: page)
                .modifier(AssistantResultHost())
        }
    }
}

struct AssistantUnifiedSheet: View {
    @State private var tab: AssistantTab
    @Environment(\.dismiss) private var dismiss

    init(initial: AssistantTab) {
        _tab = State(initialValue: initial == .tools ? .ask : initial)
    }

    var body: some View {
        AssistantHubView(tab: $tab, agentNotes: .shared, aiContext: nil,
                         agentCommand: "", agentNoteID: nil, onClose: { dismiss() })
    }
}

struct AssistantAuxiliaryPage: View {
    let page: AssistantTab

    var body: some View {
        AssistantUnifiedSheet(initial: page)
    }
}

struct AssistantResultHost: ViewModifier {
    @ObservedObject private var tasks = AssistantBackgroundTasks.shared
    @State private var opened: AssistantTaskDestination?
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .modifier(AssistantTaskPresentation(selection: $opened))
            .onAppear {
                tasks.registerResultHost(id)
                openPendingResult()
            }
            .onDisappear { tasks.unregisterResultHost(id) }
            .onChange(of: tasks.notificationDestination) {
                openPendingResult()
            }
    }

    private func openPendingResult() {
        guard let destination = tasks.notificationDestination, tasks.isResultHost(id) else { return }
        opened = destination
        tasks.notificationDestination = nil
    }
}
