import SwiftUI
import PDFKit

struct PDFPagePickerView: View {
    let attachment: ClassroomAttachment
    let lessonID: UUID
    @ObservedObject var workspace: ClassroomWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var document: PDFDocument?
    @State private var selected: Set<Int> = []

    private var pageCount: Int { document?.pageCount ?? 0 }

    var body: some View {
        NavigationStack {
            Group {
                if let document, document.pageCount > 0 {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 12)], spacing: 12) {
                            ForEach(1...document.pageCount, id: \.self) { number in
                                Button {
                                    toggle(number)
                                } label: {
                                    VStack(spacing: 6) {
                                        if let page = document.page(at: number - 1) {
                                            Image(uiImage: page.thumbnail(of: CGSize(width: 140, height: 190), for: .mediaBox))
                                                .resizable()
                                                .scaledToFit()
                                                .frame(height: 130)
                                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected.contains(number) ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: selected.contains(number) ? 2 : 1))
                                        }
                                        Text("第 \(number) 页").font(.caption2)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }.padding()
                    }
                } else {
                    ContentUnavailableView("无法读取 PDF", systemImage: "doc")
                }
            }
            .navigationTitle("选择页面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("保存") { save() }.disabled(selected.isEmpty || selected.count > 20)
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("全选") { selected = Set(1...pageCount) }.disabled(pageCount == 0 || pageCount > 20)
                    Button("清空") { selected = [] }
                    Text("已选 \(selected.count) / 20").font(.caption).foregroundStyle(.secondary)
                }
            }
            .task {
                document = try? PDFDocument(url: workspace.file(attachment))
                if let document {
                    selected = Set(attachment.selectedPages ?? (document.pageCount <= 20 ? Array(1...document.pageCount) : []))
                }
            }
        }
    }

    private func toggle(_ number: Int) {
        if selected.contains(number) { selected.remove(number) }
        else if selected.count < 20 { selected.insert(number) }
    }

    private func save() {
        guard var lesson = workspace.lessons.first(where: { $0.id == lessonID }), let index = lesson.attachments.firstIndex(where: { $0.id == attachment.id }) else { dismiss(); return }
        lesson.attachments[index].selectedPages = selected.sorted()
        _ = workspace.save(lesson)
        dismiss()
    }
}
