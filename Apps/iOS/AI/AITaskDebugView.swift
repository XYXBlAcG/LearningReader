import SwiftUI
import AICore

struct AITaskDebugView: View {
    let title: String
    let keys: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [AITaskDebugEntry] = []
    @State private var expanded: UUID?

    var body: some View {
        NavigationStack {
            Group {
                if entries.isEmpty {
                    ContentUnavailableView("还没有调试记录",
                                           systemImage: "ladybug",
                                           description: Text("开启「AI 任务调试」后，新发出的请求会记录输入、思考与输出。"))
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(entries) { entry in card(entry) }
                        }
                        .padding(16)
                    }
                }
            }
            .navigationTitle("调试 · " + title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("复制全部", systemImage: "doc.on.doc") { copyAll() }.disabled(entries.isEmpty)
                    Button("清除", systemImage: "trash", role: .destructive) { clear() }.disabled(entries.isEmpty)
                }
            }
            .task { reload() }
        }
    }

    private func reload() {
        entries = keys.flatMap { AITaskDebugStore.shared.entries($0) }
            .enumerated()
            .sorted { $0.element.date == $1.element.date ? $0.offset < $1.offset : $0.element.date < $1.element.date }
            .map(\.element)
    }

    private func clear() {
        keys.forEach { AITaskDebugStore.shared.clear($0) }
        entries = []
    }

    private func card(_ entry: AITaskDebugEntry) -> some View {
        let open = expanded == entry.id
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                expanded = open ? nil : entry.id
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: entry.error == nil ? "arrow.up.arrow.down" : "exclamationmark.triangle.fill")
                        .foregroundStyle(entry.error == nil ? Color.secondary : Color.orange)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.model)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(subtitle(entry))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: open ? "chevron.up" : "chevron.down")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                if let usage = entry.usage, !usage.isEmpty { field("用量", usage) }
                if let error = entry.error { field("错误", error) }
                if !entry.reasoning.isEmpty { field("思考", entry.reasoning) }
                if !entry.system.isEmpty { field("系统提示词", entry.system) }
                if !entry.input.isEmpty { field("输入", entry.input) }
                if !entry.output.isEmpty { field("输出", entry.output) }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func subtitle(_ entry: AITaskDebugEntry) -> String {
        var parts = [entry.date.formatted(date: .omitted, time: .standard),
                     entry.duration.formatted(.number.precision(.fractionLength(1))) + "s"]
        if !entry.output.isEmpty { parts.append("输出 " + amount(entry.output)) }
        if !entry.reasoning.isEmpty { parts.append("思考 " + amount(entry.reasoning)) }
        if let error = entry.error { parts.append("失败：" + String(error.prefix(40))) }
        return parts.joined(separator: " · ")
    }

    private func amount(_ text: String) -> String {
        text.count > 999 ? String(format: "%.1fk 字", Double(text.count) / 1_000) : "\(text.count) 字"
    }

    private func field(_ name: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if text.count > 1_500 {
                SelectableTextView(text: text)
                    .frame(height: 240)
            } else {
                Text(text)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func copyAll() {
        let text = entries.map { entry in
            var lines = ["## \(entry.date.formatted(date: .abbreviated, time: .standard)) · \(entry.model) · \(entry.duration.formatted(.number.precision(.fractionLength(2))))s"]
            if let usage = entry.usage { lines.append("用量：" + usage) }
            if let error = entry.error { lines.append("错误：" + error) }
            if !entry.reasoning.isEmpty { lines.append("## 思考\n" + entry.reasoning) }
            if !entry.system.isEmpty { lines.append("## 系统提示词\n" + entry.system) }
            if !entry.input.isEmpty { lines.append("## 输入\n" + entry.input) }
            if !entry.output.isEmpty { lines.append("## 输出\n" + entry.output) }
            return lines.joined(separator: "\n\n")
        }.joined(separator: "\n\n---\n\n")
        UIPasteboard.general.string = text
    }
}
