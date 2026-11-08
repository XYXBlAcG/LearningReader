import SwiftUI
import LearningCore

struct ChapterPickerView: View {
    let documents: [CourseDocument]
    let selected: String?
    let onSelect: (CourseDocument) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filtered: [CourseDocument] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return documents.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending } }
        return documents.filter { document in
            document.path.localizedCaseInsensitiveContains(value)
        }.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            List(filtered, id: \.path) { document in
                Button {
                    onSelect(document)
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(document.path.split(separator: "/").last.map(String.init) ?? document.path).foregroundStyle(.primary)
                            Text(document.path).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if selected == document.path { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
                    }
                }
                .buttonStyle(.plain)
            }
            .searchable(text: $query, prompt: "搜索章节标题或路径")
            .navigationTitle("关联章节")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                if selected != nil {
                    ToolbarItem(placement: .primaryAction) { Button("清除关联") { dismiss() } }
                }
            }
        }
    }
}
