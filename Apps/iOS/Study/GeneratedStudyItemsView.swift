import SwiftUI
import AICore
import PracticeCore

struct GeneratedStudyItemsView: View {
    let items: [AIStudyItemDraft]
    let source: StudySource?
    @EnvironmentObject private var practice: PracticeWorkspace
    @EnvironmentObject private var toast: ToastCenter
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<UUID>

    init(items: [AIStudyItemDraft], source: StudySource?) {
        self.items = items
        self.source = source
        _selected = State(initialValue: Set(items.map(\.id)))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("AI 生成内容需核对后再加入复习。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(items) { item in
                    Toggle(isOn: Binding(
                        get: { selected.contains(item.id) },
                        set: { value in
                            if value { selected.insert(item.id) } else { selected.remove(item.id) }
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text(item.title).font(.headline).lineLimit(2)
                                Spacer(minLength: 0)
                                Text(item.kind == "question" ? "题目" : "闪卡")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text(item.question).font(.callout).lineLimit(3)
                            Text(item.answer).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                            if let quote = item.sourceQuote, !quote.isEmpty {
                                Text("来源：\(quote)").font(.caption2).foregroundStyle(.tertiary).lineLimit(2)
                            }
                        }
                    }
                }
            }
            .navigationTitle("加入复习")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("加入") {
                        let chosen = items.filter { selected.contains($0.id) }
                        guard !chosen.isEmpty else { return }
                        practice.addGenerated(chosen, source: source)
                        if practice.issue == nil {
                            toast.show("已加入 \(chosen.count) 项复习")
                            dismiss()
                        }
                    }
                    .disabled(selected.isEmpty)
                }
            }
            .toastOverlay()
        }
    }
}
