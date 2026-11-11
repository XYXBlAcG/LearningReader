import SwiftUI
import PDFKit
import PracticeCore
import AICore

@MainActor
final class PDFReaderModel: ObservableObject {
    @Published var page = 1
    @Published var pages = 1
    @Published var selectionText = ""
    @Published var selectionPage: Int?
    @Published var selectionBounds: CGRect?
    weak var view: PDFView?

    func clearSelection() {
        view?.clearSelection()
        selectionText = ""
        selectionPage = nil
        selectionBounds = nil
    }

    func go(_ delta: Int) {
        guard let view, let document = view.document, let current = view.currentPage else { return }
        let index = min(max(document.index(for: current) + delta, 0), document.pageCount - 1)
        guard let target = document.page(at: index) else { return }
        view.go(to: target)
        page = index + 1
        pages = document.pageCount
    }
}

struct PDFReaderView: View {
    let title: String
    let url: URL
    let documentID: UUID
    @EnvironmentObject private var annotations: AnnotationWorkspace
    @EnvironmentObject private var toast: ToastCenter
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = PDFReaderModel()
    @State private var document: PDFDocument?
    @State private var issue: String?
    @State private var loading = true
    @State private var editorItem: CourseAnnotation?
    @State private var annotationLibrary = false

    var body: some View {
        NavigationStack {
            Group {
                if let document {
                    PDFKitView(document: document, model: model)
                        .ignoresSafeArea(edges: .top)
                        .overlay(alignment: .bottom) {
                            if !model.selectionText.isEmpty {
                                HStack(spacing: 12) {
                                    Button("高亮") { highlightSelection() }
                                    Button("笔记") { noteSelection() }
                                    Button("复制") { UIPasteboard.general.string = model.selectionText; toast.show("已复制文字", icon: "doc.on.doc") }
                                }
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 9)
                                .background(.regularMaterial, in: Capsule())
                                .overlay { Capsule().strokeBorder(Color.primary.opacity(0.06)) }
                                .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
                                .padding(.bottom, 64)
                            }
                        }
                        .overlay(alignment: .bottom) {
                            HStack(spacing: 16) {
                                Button { model.go(-1) } label: { Image(systemName: "chevron.left") }
                                    .disabled(model.page <= 1)
                                Text("\(model.page) / \(model.pages)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Button { model.go(1) } label: { Image(systemName: "chevron.right") }
                                    .disabled(model.page >= model.pages)
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(.regularMaterial, in: Capsule())
                            .overlay { Capsule().strokeBorder(Color.primary.opacity(0.06)) }
                            .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
                            .padding(.bottom, 12)
                        }
                } else if loading {
                    ProgressView("正在打开 PDF")
                } else {
                    ContentUnavailableView("无法打开 PDF", systemImage: "doc.richtext")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button("笔记与高亮",systemImage:"highlighter"){annotationLibrary=true} }
            }
            .task {
                guard document == nil else { return }
                guard let loaded = PDFDocument(url: url) else {
                    loading = false
                    issue = "PDF 文件无法读取或已损坏。"
                    return
                }
                document = loaded
                model.page = 1
                model.pages = loaded.pageCount
                loading = false
                DispatchQueue.main.async { applyAnnotations() }
            }
            .onChange(of: model.pages) { _, _ in applyAnnotations() }
            .onReceive(annotations.$items) { _ in applyAnnotations() }
            .sheet(item:$editorItem){AnnotationEditor(item:$0)}
            .sheet(isPresented:$annotationLibrary){AnnotationLibraryView(kind:"pdf",path:documentID.uuidString)}
            .alert("PDF", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
                Button("知道了") { issue = nil }
            } message: {
                Text(issue ?? "")
            }
        }
    }

    private func highlightSelection() {
        guard let page = model.selectionPage, let bounds = model.selectionBounds, !model.selectionText.isEmpty else { return }
        var item = CourseAnnotation(source: StudySource(courseID: "local-pdf", kind: "pdf", path: documentID.uuidString), quote: model.selectionText)
        item.highlighted = true
        item.page = page
        item.bounds = encode(bounds)
        if annotations.save(item) {
            toast.show("已高亮", icon: "highlighter")
            applyAnnotations()
            model.clearSelection()
        }
    }

    private func noteSelection() {
        guard let page = model.selectionPage, let bounds = model.selectionBounds, !model.selectionText.isEmpty else { return }
        var item = CourseAnnotation(source: StudySource(courseID: "local-pdf", kind: "pdf", path: documentID.uuidString), quote: model.selectionText)
        item.highlighted = false
        item.page = page
        item.bounds = encode(bounds)
        editorItem = item
    }

    private func applyAnnotations() {
        guard let document, let view = model.view else { return }
        for pageIndex in 0..<document.pageCount {
            guard let page = document.page(at: pageIndex) else { continue }
            for annotation in page.annotations where annotation.userName == "知序" {
                page.removeAnnotation(annotation)
            }
        }
        for item in annotations.items where item.source.kind == "pdf" && item.source.path == documentID.uuidString && (item.highlighted || !item.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
            guard let pageIndex = item.page, let page = document.page(at: pageIndex), let bounds = decode(item.bounds) else { continue }
            let annotation = PDFAnnotation(bounds: bounds, forType: .highlight, withProperties: nil)
            annotation.color = color(item.color).withAlphaComponent(0.35)
            annotation.contents = item.id.uuidString
            annotation.userName = "知序"
            page.addAnnotation(annotation)
        }
        view.setNeedsDisplay()
    }

    private func encode(_ rect: CGRect) -> String {
        [rect.origin.x, rect.origin.y, rect.size.width, rect.size.height].map { String(format: "%.4f", $0) }.joined(separator: ",")
    }

    private func decode(_ value: String?) -> CGRect? {
        guard let value else { return nil }
        let parts = value.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 4 else { return nil }
        return CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
    }

    private func color(_ value: String) -> UIColor {
        guard value.hasPrefix("#"), value.count == 7, let number = UInt32(value.dropFirst(), radix: 16) else { return .systemYellow }
        return UIColor(red: CGFloat((number >> 16) & 255) / 255, green: CGFloat((number >> 8) & 255) / 255, blue: CGFloat(number & 255) / 255, alpha: 1)
    }
}

private struct PDFKitView: UIViewRepresentable {
    let document: PDFDocument
    let model: PDFReaderModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> PDFView {
        let view = EdgePDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.minScaleFactor = 0.5
        view.maxScaleFactor = 5
        view.backgroundColor = .systemBackground
        view.document = document
        model.view = view
        model.page = 1
        model.pages = document.pageCount
        context.coordinator.observe(view)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== document {
            view.document = document
            model.view = view
            model.page = 1
            model.pages = document.pageCount
            context.coordinator.observe(view)
        }
    }

    static func dismantleUIView(_ view: PDFView, coordinator: Coordinator) {
        coordinator.stop()
        view.document = nil
    }

    final class Coordinator {
        let model: PDFReaderModel
        private var token: NSObjectProtocol?
        private var selectionToken: NSObjectProtocol?

        init(model: PDFReaderModel) { self.model = model }

        func observe(_ view: PDFView) {
            stop()
            token = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak self, weak view] _ in
                guard let self, let view, let document = view.document, let current = view.currentPage else { return }
                self.model.page = document.index(for: current) + 1
                self.model.pages = document.pageCount
            }
            selectionToken = NotificationCenter.default.addObserver(forName: .PDFViewSelectionChanged, object: view, queue: .main) { [weak self, weak view] _ in
                guard let self, let view, let document = view.document else { return }
                guard let selection = view.currentSelection, let text = selection.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty, let page = selection.pages.first else {
                    self.model.selectionText = ""
                    self.model.selectionPage = nil
                    self.model.selectionBounds = nil
                    return
                }
                self.model.selectionText = text
                self.model.selectionPage = document.index(for: page)
                self.model.selectionBounds = selection.bounds(for: page)
            }
        }

        func stop() {
            if let token { NotificationCenter.default.removeObserver(token) }
            if let selectionToken { NotificationCenter.default.removeObserver(selectionToken) }
            token = nil
            selectionToken = nil
        }
    }
}


private final class EdgePDFView: PDFView {
    override func layoutSubviews() {
        super.layoutSubviews()
        guard let scroll = enclosingScrollView() else { return }
        scroll.contentInsetAdjustmentBehavior = .automatic
        if scroll.adjustedContentInset.top == 0, safeAreaInsets.top > 0 {
            scroll.contentInset.top = safeAreaInsets.top
            scroll.verticalScrollIndicatorInsets.top = safeAreaInsets.top
        }
    }

    private func enclosingScrollView() -> UIScrollView? {
        var current = documentView?.superview
        while let view = current {
            if let scroll = view as? UIScrollView { return scroll }
            current = view.superview
        }
        return nil
    }
}
