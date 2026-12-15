import SwiftUI
import PracticeCore

struct MacNotesPanel: View {
    @ObservedObject var annotations: AnnotationWorkspace
    let courseID: String
    let documentKind: String
    let documentPath: String
    var onOpen: (CourseAnnotation) -> Void = { _ in }
    var onEdit: (CourseAnnotation) -> Void = { _ in }
    var onDelete: (CourseAnnotation) -> Void = { _ in }
    @State private var pendingDelete: CourseAnnotation?

    private var notes: [CourseAnnotation] {
        annotations.items
            .filter {
                $0.source.courseID == courseID
                    && $0.source.kind == documentKind
                    && $0.source.path == documentPath
            }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    var body: some View {
        Group {
            if notes.isEmpty {
                ContentUnavailableView("本页还没有笔记", systemImage: "note.text",
                                       description: Text("在正文中选中文字后右键即可添加。"))
            } else {
                List(notes) { item in
                    Button {
                        onOpen(item)
                    } label: {
                        row(item)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("编辑…") { onEdit(item) }
                        Button("删除", role: .destructive) { pendingDelete = item }
                    }
                }
                .listStyle(.inset)
            }
        }
        .confirmationDialog("删除这条笔记及其高亮？", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let note = pendingDelete { onDelete(note) }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("删除后无法恢复。")
        }
    }

    private func row(_ item: CourseAnnotation) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(item.highlighted ? Color(hex: item.color) : Color.secondary.opacity(0.4))
                .frame(width: 9, height: 9)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 3) {
                Text(Self.plainPreview(item.quote))
                    .lineLimit(2)
                HStack(spacing: 8) {
                    Text(item.note.isEmpty ? "高亮" : item.note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(item.updatedAt, format: .dateTime.month().day().hour().minute())
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    static func plainPreview(_ markdown: String) -> String {
        markdown
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "$", with: "")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}

private extension Color {
    init(hex: String) {
        let cleaned = String(hex.drop(while: { $0 == "#" }).prefix(6))
        let value = UInt32(cleaned, radix: 16) ?? 0xFFD166
        self.init(red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }
}
