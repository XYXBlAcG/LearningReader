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
    @EnvironmentObject private var focus: FocusStore
    @Namespace private var pill
    @State private var page = 0
    @State private var bottomInset: CGFloat = 0
    @State private var showsHistory = false
    @State private var showsFocus = false

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                header
                GeometryReader { area in
                    pagerBody(width: max(1, area.size.width), height: max(1, area.size.height))
                }
                if showsFocusDock {
                    FocusDock { showsFocus = true }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .zhixuGlassBar()
                        .frame(maxWidth: 380)
                        .padding(.horizontal, 16)
                        .padding(.top, 6)
                        .padding(.bottom, max(8, proxy.safeAreaInsets.bottom + 2))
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
        .background(AppTheme.pageBackground.ignoresSafeArea())
        .fullScreenCover(isPresented: $showsFocus) { FocusSessionView() }
        .onAppear { syncTabToPage() }
        .onChange(of: tab) { _, _ in
            let target = pageFor(tab)
            if page != target { move(to: target) }
        }
        .onChange(of: page) { _, _ in
            let value = tabForPage
            if tab != value { tab = value }
        }
        .sheet(isPresented: $showsHistory) {
            historySheet
        }
    }

    private func pagerBody(width: CGFloat, height: CGFloat) -> some View {
        HStack(spacing: 0) {
            HomeAIView(context: aiContext, onClose: onClose, hubTab: $tab,
                       onOpenHistory: { showsHistory = true }, onOpenCitation: onOpenCitation)
                .frame(width: width, height: height)
            AgentWorkspaceView(notes: agentNotes, initialCommand: agentCommand,
                               initialNoteID: agentNoteID, onClose: onClose, hubTab: $tab)
                .frame(width: width, height: height)
            AssistantTaskList()
                .frame(width: width, height: height)
        }
        .frame(width: width * 3, height: height, alignment: .leading)
        .offset(x: -CGFloat(page) * width)
        .frame(width: width, height: height, alignment: .leading)
        .clipped()
    }

    private var historySheet: some View {
        NavigationStack {
            AIHistoryListView(presented: nil, currentID: workspace.homeConversation?.id,
                              onNew: {
                                  workspace.deselectHomeConversation()
                                  closeHistory()
                              },
                              onSelectPresented: {},
                              onSelected: { closeHistory() },
                              onBack: { closeHistory() })
                .navigationTitle("所有对话")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("完成") { showsHistory = false }
                    }
                }
        }
    }

    private func closeHistory() {
        showsHistory = false
        tab = .ask
        move(to: 0)
    }

    private var header: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach([AssistantTab.ask, .agent, .tasks], id: \.self) { item in
                    Button {
                        withAnimation(.snappy(duration: 0.34)) {
                            tab = item
                            page = pageFor(item)
                        }
                    } label: {
                        Text(item.title)
                            .font(.subheadline.weight(activeTab == item ? .semibold : .regular))
                            .foregroundStyle(activeTab == item ? AppTheme.accentText : .secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background {
                                if activeTab == item {
                                    Capsule(style: .continuous)
                                        .fill(AppTheme.accentSurface)
                                        .matchedGeometryEffect(id: "hub-selection", in: pill)
                                }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(activeTab == item ? [.isSelected] : [])
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .zhixuGlassBar()
            Spacer(minLength: 8)
            PanelCloseButton(label: "完成", showsCircle: true, action: onClose)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .background(AppTheme.pageBackground)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var activeTab: AssistantTab { tabForPage }

    private var showsFocusDock: Bool {
        focus.active?.mode == .inApp || focus.latestResult?.mode == .inApp
    }

    private var tabForPage: AssistantTab {
        page <= 0 ? .ask : page == 1 ? .agent : .tasks
    }

    private func pageFor(_ tab: AssistantTab) -> Int {
        switch tab {
        case .agent: 1
        case .tasks: 2
        default: 0
        }
    }

    private func move(to target: Int) {
        let clamped = min(max(target, 0), 2)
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
