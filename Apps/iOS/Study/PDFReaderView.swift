import SwiftUI
import PDFKit

@MainActor
final class PDFReaderModel: ObservableObject {
    @Published var page = 1
    @Published var pages = 1
    weak var view: PDFView?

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
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = PDFReaderModel()
    @State private var document: PDFDocument?
    @State private var issue: String?
    @State private var loading = true
    @State private var inkMode = false

    var body: some View {
        NavigationStack {
            Group {
                if let document {
                    PDFKitView(document: document, model: model)
                        .ignoresSafeArea(edges: .top)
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
                ToolbarItem(placement: .primaryAction) { AssistantQuickLauncher() }
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("手写批注", systemImage: "square.and.pencil") { inkMode = true }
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
                model.page = 1
                model.pages = loaded.pageCount
                loading = false
            }
            .alert("PDF", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
                Button("知道了") { issue = nil }
            } message: {
                Text(issue ?? "")
            }
            .fullScreenCover(isPresented: $inkMode) {
                PDFInkReaderView(title: title, url: url, documentID: documentID)
            }
        }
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

        init(model: PDFReaderModel) { self.model = model }

        func observe(_ view: PDFView) {
            stop()
            token = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak self, weak view] _ in
                guard let self, let view, let document = view.document, let current = view.currentPage else { return }
                self.model.page = document.index(for: current) + 1
                self.model.pages = document.pageCount
            }
        }

        func stop() {
            if let token { NotificationCenter.default.removeObserver(token) }
            token = nil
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
