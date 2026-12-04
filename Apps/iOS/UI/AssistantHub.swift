import SwiftUI
import LearningCore

struct AssistantHubView: View {
    @Binding var tab: AssistantTab
    @ObservedObject var agentNotes: AgentNoteStore
    let aiContext: HomeAIContext?
    let agentCommand: String
    let agentNoteID: UUID?
    let onClose: () -> Void
    @EnvironmentObject private var workspace: AIWorkspace
    @State private var page = 1

    var body: some View {
        GeometryReader { proxy in
            content(bottomInset: proxy.safeAreaInsets.bottom)
                .ignoresSafeArea(.container, edges: .bottom)
                .environment(\.hubBottomInset, proxy.safeAreaInsets.bottom)
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
    }

    private func content(bottomInset: CGFloat) -> some View {
        VStack(spacing: 0) {
            header
            TabView(selection: $page) {
                ZStack {
                    Color(.systemGroupedBackground).ignoresSafeArea()
                    AIHistoryListView(presented: nil, currentID: workspace.homeConversation?.id,
                                      onNew: {
                                          workspace.deselectHomeConversation()
                                          page = 1
                                      },
                                      onSelectPresented: {},
                                      onSelected: { page = 1 },
                                      onBack: { page = 1 })
                }
                .tag(0)
                HomeAIView(context: aiContext, onClose: onClose, hubTab: $tab,
                           onOpenHistory: { page = 0 })
                    .tag(1)
                AgentWorkspaceView(notes: agentNotes, initialCommand: agentCommand,
                                   initialNoteID: agentNoteID, onClose: onClose, hubTab: $tab)
                    .tag(2)
                AssistantTaskList()
                    .tag(3)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .tint(AppTheme.accent)
        }
        .onAppear { syncTabToPage() }
        .onChange(of: tab) { _, _ in
            let target = pageFor(tab)
            if page != target { page = target }
        }
        .onChange(of: page) { _, _ in
            let value = tabForPage
            if tab != value { tab = value }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            ForEach([AssistantTab.ask, .agent, .tasks], id: \.self) { item in
                Button {
                    tab = item
                    page = pageFor(item)
                } label: {
                    Text(item.title)
                        .font(.subheadline.weight(activeTab == item ? .semibold : .regular))
                        .foregroundStyle(activeTab == item ? AppTheme.accent : .secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(activeTab == item ? AppTheme.accent.opacity(0.14) : Color.clear,
                                    in: Capsule(style: .continuous))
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
