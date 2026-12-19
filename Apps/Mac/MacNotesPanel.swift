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
                                       description: Text("在正文中选中文字后右键即可添加，笔记会随课程自动保存。"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        Text("本页笔记")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(StudyAppearance.appInk)
                        Text("· \(notes.count) 条 · 已自动保存")
                            .font(.system(size: 10.5))
                            .foregroundStyle(StudyAppearance.appMuted)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                    .padding(.bottom, 4)
                    ScrollView {
                        LazyVStack(spacing: 9) {
                            ForEach(notes) { item in
                                MacNoteCard(item: item,
                                            onOpen: { onOpen(item) },
                                            onEdit: { onEdit(item) },
                                            onDelete: { pendingDelete = item })
                            }
                        }
                        .padding(.horizontal, 11)
                        .padding(.top, 6)
                        .padding(.bottom, 14)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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
}

private struct MacNoteCard: View {
    let item: CourseAnnotation
    let onOpen: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    @State private var hovering = false

    private var noteText: String {
        item.note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button(action: onOpen) {
                HStack(alignment: .top, spacing: 7) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(item.highlighted ? Color(hex: item.color) : StudyAppearance.appMuted.opacity(0.45))
                        .frame(width: 2.5)
                    Text(Self.quoteText(item.quote))
                        .font(.system(size: 11.5))
                        .lineSpacing(3.5)
                        .foregroundStyle(StudyAppearance.appInk)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("点击定位到原文")

            if !noteText.isEmpty {
                Text(noteText)
                    .font(.system(size: 12))
                    .lineSpacing(4)
                    .foregroundStyle(StudyAppearance.appInkStrong)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("仅高亮，未添加文字笔记")
                    .font(.system(size: 11))
                    .foregroundStyle(StudyAppearance.appMuted)
            }

            HStack(spacing: 5) {
                Text(Self.relativeDate(item.updatedAt))
                    .font(.system(size: 10))
                    .foregroundStyle(StudyAppearance.appMuted)
                Text("· 已定位到原文")
                    .font(.system(size: 10))
                    .foregroundStyle(StudyAppearance.appMuted)
                Spacer(minLength: 0)
                Button(action: onEdit) {
                    Image(systemName: "pencil")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(StudyAppearance.appMuted)
                        .frame(width: 26, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("编辑笔记")
                .accessibilityLabel("编辑笔记")
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(StudyAppearance.appMuted)
                        .frame(width: 26, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("删除笔记")
                .accessibilityLabel("删除笔记")
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 9)
        .padding(.bottom, 6)
        .background(StudyAppearance.macPanelCard, in: RoundedRectangle(cornerRadius: StudyAppearance.macRadiusRecord, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: StudyAppearance.macRadiusRecord, style: .continuous)
                .strokeBorder(hovering ? StudyAppearance.appAccentLine : StudyAppearance.macHair, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.035), radius: 5, x: 0, y: 1)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("定位到原文") { onOpen() }
            Button("编辑…") { onEdit() }
            Divider()
            Button("删除", role: .destructive) { onDelete() }
        }
    }

    private static func quoteText(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = trimmed
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
        return cleaned.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func relativeDate(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return "今天 " + date.formatted(.dateTime.hour().minute())
        }
        if calendar.isDateInYesterday(date) {
            return "昨天 " + date.formatted(.dateTime.hour().minute())
        }
        return date.formatted(.dateTime.month().day().hour().minute())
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
