import SwiftUI
import AICore

struct AIHistoryListView: View {
    let presented: AIConversation?
    let currentID: UUID?
    let onNew: () -> Void
    let onSelectPresented: () -> Void
    let onSelected: () -> Void
    var onBack: (() -> Void)? = nil
    @EnvironmentObject private var workspace: AIWorkspace
    @Environment(\.hubBottomInset) private var hubBottomInset
    @State private var search = ""
    @State private var issue: String?

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let entries = workspace.homeHistory.filter { query.isEmpty || $0.title.localizedStandardContains(query) }
        List {
            Section {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索所有对话", text: $search)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !search.isEmpty {
                        Button { search = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清除搜索")
                    }
                }
            }

            Section {
                if let onBack {
                    Button("回到对话", systemImage: "bubble.left", action: onBack)
                }
                Button("新对话", systemImage: "square.and.pencil", action: onNew)
            }

            if let presented, !workspace.homeHistory.contains(where: { $0.id == presented.id }),
               query.isEmpty || presented.title.localizedStandardContains(query) {
                Section("当前") {
                    Button(action: onSelectPresented) {
                        row(presented.title, date: presented.record.updatedAt, selected: true, subtitle: "当前打开的讲解")
                    }
                }
            }

            Section {
                if entries.isEmpty {
                    Text(query.isEmpty ? "还没有对话记录" : "没有匹配的对话")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 60)
                }
                ForEach(entries) { entry in
                    Button {
                        do {
                            try workspace.selectHomeConversation(entry.id)
                            onSelected()
                        } catch { issue = error.localizedDescription }
                    } label: {
                        row(entry.title, date: entry.updatedAt, selected: currentID == entry.id)
                    }
                    .swipeActions(edge: .trailing) {
                        Button("删除", role: .destructive) { workspace.deleteHomeConversation(entry.id) }
                    }
                }
            } header: {
                Text("最近的对话")
            } footer: {
                if let issue { Text(issue).foregroundStyle(AppTheme.dangerText) }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AppTheme.pageBackground)
        .listSectionSpacing(12)
        .contentMargins(.bottom, hubBottomInset, for: .scrollContent)
        .scrollDismissesKeyboard(.interactively)
        .task { workspace.restoreHomeConversation() }
    }

    private func row(_ title: String, date: Date, selected: Bool, subtitle: String? = nil) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(subtitle ?? date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if selected {
                Image(systemName: "checkmark").foregroundStyle(AppTheme.accentText)
            }
        }
        .contentShape(Rectangle())
    }
}
