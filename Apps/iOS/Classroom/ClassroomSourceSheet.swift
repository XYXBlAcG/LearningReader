import SwiftUI
import LearningCore
import PDFKit

struct ClassroomSourceSheet: View {
    let target: ClassroomCitation.Target
    @ObservedObject var workspace: ClassroomWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var url: URL?
    @State private var slides: [ClassroomPresentation.Page] = []
    @State private var showOriginal = false
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            Group {
                if let issue {
                    ContentUnavailableView("来源无法打开", systemImage: "doc.questionmark", description: Text(issue))
                } else if let url {
                    if target.attachment.kind == .pdf, let page = target.page {
                        ClassroomPDFPage(url: url, number: page)
                    } else if target.attachment.kind == .presentation, let page = slides.first {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 16) {
                                Text("第 \(page.number) 页").font(.title2.bold())
                                Text(page.text.isEmpty ? "此页无可提取文字。" : page.text).textSelection(.enabled)
                            }.frame(maxWidth: 680, alignment: .leading).padding(24)
                        }
                    } else { ClassroomPreview(url: url) }
                } else { ProgressView() }
            }
            .navigationTitle(target.attachment.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let url, !slides.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button("打开原件", systemImage: "doc") { showOriginal = true }
                            .sheet(isPresented: $showOriginal) { ClassroomPreviewSheet(url: url) }
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
        .task(id: target.id) {
            do {
                let file = try workspace.file(target.attachment)
                if let page = target.page, target.attachment.kind == .presentation {
                    slides = try await BackgroundWork.run { try ClassroomPresentation(url: file).pages([page]) }
                } else if let page = target.page, target.attachment.kind == .pdf {
                    guard let pdf = PDFDocument(url: file), (1...max(1, pdf.pageCount)).contains(page), pdf.pageCount > 0 else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                }
                url = file
            } catch { issue = error.localizedDescription }
        }
    }
}

private struct ClassroomPDFPage: UIViewRepresentable {
    let url: URL
    let number: Int

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.document = PDFDocument(url: url)
        if let page = view.document?.page(at: number - 1) { view.go(to: page) }
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
}
