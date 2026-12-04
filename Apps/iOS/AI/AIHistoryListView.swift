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
                }
                if let onBack {
                    Button("回到对话", systemImage: "bubble.left") { onBack() }
                }
                Button("新对话", systemImage: "square.and.pencil") { onNew() }
            }
            if let presented, !workspace.homeHistory.contains(where: { $0.id == presented.id }),
               query.isEmpty || presented.title.localizedStandardContains(query) {
                Section("当前") {
                    Button { onSelectPresented() } label: {
                        Label(presented.title, systemImage: "bubble")
                    }
                }
            }
            Section("最近的对话") {
                ForEach(entries) { entry in
                    Button {
                        do {
                            try workspace.selectHomeConversation(entry.id)
                            onSelected()
                        } catch { issue = error.localizedDescription }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.title).lineLimit(2)
                                Text(entry.updatedAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if currentID == entry.id {
                                Image(systemName: "checkmark").foregroundStyle(AppTheme.accent)
                            }
                        }
                    }
                }
            }
            if let issue { Text(issue).font(.footnote).foregroundStyle(.red) }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.bottom, hubBottomInset, for: .scrollContent)
        .scrollDismissesKeyboard(.interactively)
        .task { workspace.restoreHomeConversation() }
    }
}
