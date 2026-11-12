import SwiftUI
import PDFKit
import PencilKit
import UIKit
import LearningCore

@MainActor
final class PDFInkStore: ObservableObject {
    let pdfID: UUID
    @Published private(set) var issue:String?
    private var unreadablePages=Set<Int>()
    private let directory: URL

    init(pdfID: UUID, directory: URL? = nil) {
        self.pdfID = pdfID
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.directory = directory ?? support.appendingPathComponent("LearningReader/PDFInk/\(pdfID.uuidString)", isDirectory: true)
    }

    func drawing(page: Int) -> PKDrawing {
        let url=fileURL(page:page)
        guard FileManager.default.fileExists(atPath:url.path) else{return PKDrawing()}
        do{return try PKDrawing(data:Data(contentsOf:url))}
        catch{unreadablePages.insert(page);issue="PDF 批注读取失败，原文件已保留";return PKDrawing()}
    }

    func save(_ drawing: PKDrawing, page: Int) {
        guard !unreadablePages.contains(page) else{return}
        do{
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            try drawing.dataRepresentation().write(to:fileURL(page:page),options:.atomic)
            issue=nil
        }catch{issue="PDF 批注保存失败："+error.localizedDescription}
    }

    private func fileURL(page: Int) -> URL { directory.appendingPathComponent("\(page).drawing") }
}

struct PDFInkPageView: View {
    let page: PDFPage
    let pageIndex: Int
    let displaySize: CGSize
    let store: PDFInkStore
    let handle: PencilCanvasHandle
    let toolPicker: PKToolPicker
    @State private var image: UIImage?
    @State private var drawing = PKDrawing()
    @State private var lastDrawing = PKDrawing()
    @State private var loaded = false
    @State private var saveTask: Task<Void, Never>?

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: displaySize.width, height: displaySize.height)
            } else {
                ProgressView()
                    .frame(width: displaySize.width, height: displaySize.height)
            }
            if loaded {
                PencilCanvas(initialDrawing: drawing, handle: handle, toolPicker: toolPicker, onChange: scheduleSave)
            }
            Text("\(pageIndex + 1)")
                .font(.caption.monospacedDigit())
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: Capsule())
                .padding(12)
        }
        .frame(width: displaySize.width, height: displaySize.height)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
        .task {
            guard !loaded else { return }
            image = page.thumbnail(of: displaySize, for: .mediaBox)
            drawing = store.drawing(page: pageIndex)
            lastDrawing = drawing
            loaded = true
        }
        .onDisappear {
            saveTask?.cancel()
            if loaded { store.save(lastDrawing, page: pageIndex) }
        }
    }

    private func scheduleSave(_ value: PKDrawing) {
        lastDrawing = value
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            store.save(value, page: pageIndex)
        }
    }
}

struct PDFInkReaderView: View {
    let title: String
    let url: URL
    let documentID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var document: PDFDocument?
    @State private var issue: String?
    @State private var loading = true
    @StateObject private var store: PDFInkStore
    @StateObject private var handle = PencilCanvasHandle()
    @State private var toolPicker = PKToolPicker()
    @State private var shareURL: URL?
    @State private var sharing = false

    init(title: String, url: URL, documentID: UUID) {
        self.title = title
        self.url = url
        self.documentID = documentID
        _store = StateObject(wrappedValue: PDFInkStore(pdfID: documentID))
    }

    var body: some View {
        NavigationStack {
            Group {
                if let document {
                    ScrollView([.vertical, .horizontal]) {
                        LazyVStack(spacing: 24) {
                            ForEach(0..<document.pageCount, id: \.self) { index in
                                if let page = document.page(at: index) {
                                    PDFInkPageView(
                                        page: page,
                                        pageIndex: index,
                                        displaySize: PDFInkExporter.displaySize(for: page),
                                        store: store,
                                        handle: handle,
                                        toolPicker: toolPicker
                                    )
                                }
                            }
                        }
                        .padding(24)
                    }
                    .background(AppTheme.pageBackground)
                } else if loading {
                    ProgressView("正在打开 PDF")
                } else {
                    ContentUnavailableView("无法打开 PDF", systemImage: "doc.richtext")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { showTools() } label: { Image(systemName: "paintbrush") }
                        .accessibilityLabel("工具")
                    Button { exportPDF() } label: { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("导出 PDF")
                        .disabled(document == nil)
                }
            }
            .task {
                guard document == nil else { return }
                guard let loaded = PDFDocument(url: url) else {
                    loading = false
                    issue = "PDF 文件无法读取或已损坏。"
                    return
                }
                document = loaded
                loading = false
            }
            .onChange(of:store.issue){value in if let value{issue=value}}
            .alert("PDF 批注", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
                Button("知道了") { issue = nil }
            } message: {
                Text(issue ?? "")
            }
            .sheet(isPresented: $sharing) {
                if let shareURL { ExportShareSheet(items: [shareURL]) }
            }
        }
    }

    private func showTools() {
        guard let view = handle.view else { return }
        toolPicker.setVisible(true, forFirstResponder: view)
        view.becomeFirstResponder()
    }

    private func exportPDF() {
        guard let document else { return }
        do {
            shareURL = try PDFInkExporter.export(document: document, store: store)
            sharing = shareURL != nil
        } catch {
            issue = error.localizedDescription
        }
    }
}

@MainActor
enum PDFInkExporter {
    static func displaySize(for page: PDFPage) -> CGSize {
        let bounds = page.bounds(for: .mediaBox)
        let width: CGFloat = 1024
        let height = bounds.width > 0 ? width * bounds.height / bounds.width : 1448
        return CGSize(width: width, height: height)
    }

    static func export(document: PDFDocument, store: PDFInkStore) throws -> URL {
        guard document.pageCount > 0 else { throw ReaderError.missingContent }
        let first = document.page(at: 0)?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: first)
        let data = renderer.pdfData { context in
            for index in 0..<document.pageCount {
                guard let page = document.page(at: index) else { continue }
                let bounds = page.bounds(for: .mediaBox)
                context.beginPage(withBounds: bounds, pageInfo: [:])
                page.draw(with: .mediaBox, to: context.cgContext)
                let drawing = store.drawing(page: index)
                guard !drawing.strokes.isEmpty else { continue }
                let display = displaySize(for: page)
                let image = drawing.image(from: CGRect(origin: .zero, size: display), scale: 2)
                image.draw(in: bounds)
            }
        }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("PDF批注-\(UUID().uuidString).pdf")
        try data.write(to: output, options: .atomic)
        return output
    }
}

struct ExportShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.popoverPresentationController?.sourceRect = CGRect(x: controller.view.bounds.midX, y: controller.view.bounds.midY, width: 1, height: 1)
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
