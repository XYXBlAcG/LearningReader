import SwiftUI
import LearningCore
import PDFKit

struct PDFPagePickerView: View {
    let attachment: ClassroomAttachment
    let lessonID: UUID
    @ObservedObject var workspace: ClassroomWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var document: PDFDocument?
    @State private var slides: [ClassroomPresentation.Page] = []
    @State private var issue: String?
    @State private var selected: Set<Int> = []

    private var pageCount: Int { document?.pageCount ?? slides.count }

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
                                                .overlay(RoundedRectangle(cornerRadius: StudyAppearance.radiusControl).strokeBorder(selected.contains(number) ? AppTheme.accentText : StudyAppearance.separator, lineWidth: selected.contains(number) ? 1.5 : 1))
                                        }
                                        Text("第 \(number) 页").font(.caption2)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }.padding()
                    }
                } else if !slides.isEmpty {
                    List(slides) { page in
                        Button { toggle(page.number) } label: {
                            HStack {
                                Image(systemName: selected.contains(page.number) ? "checkmark.circle.fill" : "circle")
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("第 \(page.number) 页")
                                    if !page.text.isEmpty { Text(page.text).lineLimit(2).font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                        }.buttonStyle(.plain)
                    }
                } else if let issue {
                    ContentUnavailableView("无法读取课件", systemImage: "doc", description: Text(issue))
                } else { ProgressView() }
            }
            .navigationTitle("选择页面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("保存") { save() }.disabled(selected.isEmpty || (attachment.kind == .pdf && selected.count > 20))
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("全选") { if pageCount > 0 { selected = Set(1...pageCount) } }
                        .disabled(pageCount == 0 || (attachment.kind == .pdf && pageCount > 20))
                    Button("清空") { selected = [] }
                    Text("已选 \(selected.count) 页").font(.caption).foregroundStyle(.secondary)
                }
            }
            .task {
                do {
                    let url = try workspace.file(attachment)
                    if attachment.kind == .presentation {
                        slides = try await BackgroundWork.run { try ClassroomPresentation(url: url).pages() }
                    } else {
                        guard let pdf = PDFDocument(url: url), pdf.pageCount > 0 else { throw CocoaError(.fileReadCorruptFile) }
                        document = pdf
                    }
                    let canSelectAll = pageCount > 0 && (attachment.kind == .presentation || pageCount <= 20)
                    selected = Set(attachment.selectedPages ?? (canSelectAll ? Array(1...pageCount) : []))
                } catch { issue = error.localizedDescription }
            }
        }
    }

    private func toggle(_ number: Int) {
        if selected.contains(number) { selected.remove(number) }
        else if attachment.kind == .presentation || selected.count < 20 { selected.insert(number) }
    }

    private func save() {
        guard var lesson = workspace.lessons.first(where: { $0.id == lessonID }), let index = lesson.attachments.firstIndex(where: { $0.id == attachment.id }) else { dismiss(); return }
        lesson.attachments[index].selectedPages = selected.sorted()
        if workspace.save(lesson) { dismiss() }
    }
}
