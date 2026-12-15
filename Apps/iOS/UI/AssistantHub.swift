import SwiftUI
import LearningCore
import AICore

struct AssistantHubView: View {
    @Binding var tab: AssistantTab
    @ObservedObject var agentNotes: AgentNoteStore
    let aiContext: HomeAIContext?
    let agentCommand: String
    let agentNoteID: UUID?
    let onClose: () -> Void
    var onOpenCitation: ((AICitationSource) -> Void)? = nil
    @EnvironmentObject private var workspace: AIWorkspace
    @Namespace private var pill
    @State private var page = 1
    @State private var dragOffset: CGFloat = 0
    @State private var axis: Axis? = nil
    @State private var bottomInset: CGFloat = 0

    private enum Axis { case horizontal, vertical }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                header
                GeometryReader { area in
                    pagerBody(width: max(1, area.size.width), height: max(1, area.size.height))
                }
            }
            .ignoresSafeArea(.container, edges: .bottom)
            .environment(\.hubBottomInset, bottomInset)
            .onAppear {
                if bottomInset == 0, proxy.safeAreaInsets.bottom > 0 {
                    bottomInset = proxy.safeAreaInsets.bottom
                }
            }
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .onAppear { syncTabToPage() }
        .onChange(of: tab) { _, _ in
            let target = pageFor(tab)
            if page != target { move(to: target) }
        }
        .onChange(of: page) { _, _ in
            let value = tabForPage
            if tab != value { tab = value }
        }
    }

    private func pagerBody(width: CGFloat, height: CGFloat) -> some View {
        HStack(spacing: 0) {
            ZStack {
                Color(.systemGroupedBackground).ignoresSafeArea()
                AIHistoryListView(presented: nil, currentID: workspace.homeConversation?.id,
                                  onNew: {
                                      workspace.deselectHomeConversation()
                                      move(to: 1)
                                  },
                                  onSelectPresented: {},
                                  onSelected: { move(to: 1) },
                                  onBack: { move(to: 1) })
            }
            .frame(width: width, height: height)
            HomeAIView(context: aiContext, onClose: onClose, hubTab: $tab,
                       onOpenHistory: { move(to: 0) }, onOpenCitation: onOpenCitation)
                .frame(width: width, height: height)
            AgentWorkspaceView(notes: agentNotes, initialCommand: agentCommand,
                               initialNoteID: agentNoteID, onClose: onClose, hubTab: $tab)
                .frame(width: width, height: height)
            AssistantTaskList()
                .frame(width: width, height: height)
        }
        .frame(width: width * 4, height: height, alignment: .leading)
        .offset(x: -CGFloat(page) * width + dragOffset)
        .frame(width: width, height: height, alignment: .leading)
        .clipped()
        .contentShape(Rectangle())
        .simultaneousGesture(pager(width: width))
    }

    private func pager(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                if axis == nil {
                    guard abs(value.translation.width) > 10 || abs(value.translation.height) > 10 else { return }
                    axis = abs(value.translation.width) > abs(value.translation.height) * 1.2 ? .horizontal : .vertical
                }
                guard axis == .horizontal else { return }
                var offset = value.translation.width
                if (page == 0 && offset > 0) || (page == 3 && offset < 0) { offset *= 0.3 }
                var transaction = Transaction()
                transaction.animation = nil
                withTransaction(transaction) { dragOffset = offset }
            }
            .onEnded { value in
                let horizontal = axis == .horizontal
                axis = nil
                guard horizontal else { return }
                let projected = value.predictedEndTranslation.width
                var target = page
                if projected < -width * 0.35 { target = min(page + 1, 3) }
                else if projected > width * 0.35 { target = max(page - 1, 0) }
                withAnimation(.snappy(duration: 0.32)) {
                    dragOffset = 0
                    page = target
                }
            }
    }

    private var header: some View {
        HStack(spacing: 6) {
            ForEach([AssistantTab.ask, .agent, .tasks], id: \.self) { item in
                Button {
                    withAnimation(.snappy(duration: 0.34)) {
                        tab = item
                        page = pageFor(item)
                    }
                } label: {
                    Text(item.title)
                        .font(.subheadline.weight(activeTab == item ? .semibold : .regular))
                        .foregroundStyle(activeTab == item ? AppTheme.accent : .secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background {
                            if activeTab == item {
                                Capsule(style: .continuous)
                                    .fill(AppTheme.accent.opacity(0.14))
                                    .matchedGeometryEffect(id: "hub-selection", in: pill)
                            }
                        }
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(activeTab == item ? [.isSelected] : [])
            }
            Spacer(minLength: 8)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 34, height: 34)
                    .background(Color(.secondarySystemBackground), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("完成")
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .background(Color(uiColor: .systemBackground))
        .overlay(alignment: .bottom) { Divider() }
    }

    private var activeTab: AssistantTab { tabForPage }

    private var tabForPage: AssistantTab {
        page <= 1 ? .ask : page == 2 ? .agent : .tasks
    }

    private func pageFor(_ tab: AssistantTab) -> Int {
        switch tab {
        case .agent: 2
        case .tasks: 3
        default: 1
        }
    }

    private func move(to target: Int) {
        let clamped = min(max(target, 0), 3)
        guard clamped != page else { return }
        withAnimation(.snappy(duration: 0.34)) { page = clamped }
    }

    private func syncTabToPage() {
        if tab == .tools { tab = .ask }
        page = pageFor(tab)
    }
}

private struct HubBottomInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var hubBottomInset: CGFloat {
        get { self[HubBottomInsetKey.self] }
        set { self[HubBottomInsetKey.self] = newValue }
    }
}
