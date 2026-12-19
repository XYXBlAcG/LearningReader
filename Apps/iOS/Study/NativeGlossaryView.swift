import SwiftUI
import WebKit
import UIKit
import LearningCore

struct GlossaryPresentation: Identifiable {
    let id = UUID()
    let catalog: CourseGlossaryCatalog
    let courseID: String
    let selected: [String]
}

struct TermVocabularyPresentation: Identifiable {
    let id = UUID()
    let catalog: CourseVocabularyCatalog
    let courseID: String
    let selected: [String]
}

struct NativeGlossaryView: View {
    let presentation: GlossaryPresentation
    let onOpen: (ReaderDocumentTarget) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var subject = ""
    @State private var activeID: String?
    @State private var showBack: Bool
    @State private var relatedStack: [String] = []

    init(presentation: GlossaryPresentation, onOpen: @escaping (ReaderDocumentTarget) -> Void) {
        self.presentation = presentation
        self.onOpen = onOpen
        let initial = presentation.selected.count == 1
            ? presentation.catalog.terms.first(where: { $0.id == presentation.selected[0] })
            : nil
        _activeID = State(initialValue: initial?.id)
        _showBack = State(initialValue: initial == nil)
    }

    private var openedDirectly: Bool {
        presentation.selected.count == 1
            && presentation.catalog.terms.contains(where: { $0.id == presentation.selected[0] })
    }

    private var terms: [CourseGlossaryCatalog.Term] {
        let selected = Set(presentation.selected)
        return presentation.catalog.terms.filter { term in
            (selected.isEmpty || selected.contains(term.id))
                && (subject.isEmpty || term.subject == subject)
                && (query.isEmpty || ([term.term, term.subject, term.body] + term.aliases).contains { $0.localizedCaseInsensitiveContains(query) })
        }
    }

    var body: some View {
        if let activeID, let term = presentation.catalog.terms.first(where: { $0.id == activeID }) {
            NativeTermDetail(term: term,
                             catalog: presentation.catalog,
                             courseID: presentation.courseID,
                             onRelated: { related in
                                 guard self.presentation.catalog.terms.contains(where: { $0.id == related.id }) else { return }
                                 if let current = self.activeID { self.relatedStack.append(current) }
                                 self.activeID = related.id
                                 self.showBack = true
                             },
                             onClose: { dismiss() },
                             onOpen: { target in
                                 dismiss()
                                 onOpen(target)
                             },
                             onBack: showBack ? {
                                 if let previous = relatedStack.popLast() {
                                     self.activeID = previous
                                     self.showBack = !openedDirectly || !relatedStack.isEmpty
                                 } else {
                                     self.activeID = nil
                                     self.showBack = true
                                 }
                             } : nil)
        } else {
            glossaryList
        }
    }

    private var glossaryList: some View {
        NavigationStack {
            List {
                Section {
                    Picker("学科", selection: $subject) {
                        Text("全部学科").tag("")
                        ForEach(Array(Set(presentation.catalog.terms.map(\.subject))).sorted(), id: \.self) { Text($0).tag($0) }
                    }
                }
                Section {
                    ForEach(terms) { term in
                        Button {
                            activeID = term.id
                            showBack = true
                            relatedStack.removeAll()
                        } label: {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(term.term).foregroundStyle(.primary)
                                    Text(term.subject).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    Text("当前课程提供 \(presentation.catalog.terms.count) 个术语。点击查看定义、例子和相关笔记。标注可在设置的阅读辅助中调整。")
                }
            }
            .overlay {
                if terms.isEmpty { ContentUnavailableView.search(text: query) }
            }
            .searchable(text: $query, prompt: "搜索术语、别名或释义")
            .navigationTitle(presentation.selected.count > 1 ? "选择术语含义" : "课程术语库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

struct NativeTermDetail: View {
    let term: CourseGlossaryCatalog.Term
    let catalog: CourseGlossaryCatalog
    let courseID: String
    let onRelated: (CourseGlossaryCatalog.Term) -> Void
    let onClose: () -> Void
    let onOpen: (ReaderDocumentTarget) -> Void
    var onBack: (() -> Void)? = nil
    @EnvironmentObject private var practice: PracticeWorkspace

    private var saved: Bool {
        practice.items.contains {
            $0.source?.courseID == courseID && $0.source?.path == term.id && $0.kind == "knowledge" && $0.scheduled
        }
    }

    private var relatedItems: [TermLookupItem] {
        term.related.compactMap { id in
            catalog.terms.first(where: { $0.id == id }).map(TermLookupItem.init(glossaryTerm:))
        }
    }

    var body: some View {
        let item = TermLookupItem(glossaryTerm: term)
        TermLookupDrawer(
            item: item,
            relatedItems: relatedItems,
            onSelectRelated: { related in
                if let source = catalog.terms.first(where: { $0.id == related.sourceID }) {
                    onRelated(source)
                }
            },
            onOpenNote: { target in onOpen(target) },
            onBack: onBack,
            onClose: onClose,
            markdown: { source in NativeTermMarkdown(markdown: source) },
            footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if let issue = practice.issue {
                        Text(issue)
                            .font(.caption)
                            .foregroundStyle(AppTheme.dangerText)
                    }
                    Button(saved ? "已加入复习" : "加入知识点复习", systemImage: saved ? "checkmark.circle" : "calendar.badge.plus") {
                        practice.captureKnowledge(id: term.id, title: term.term, body: term.body, courseID: courseID)
                    }
                    .buttonStyle(CompactPrimaryButtonStyle())
                    .disabled(saved)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 16)
                .background(StudyAppearance.surface)
            }
        )
    }
}

struct NativeVocabularyView: View {
    let presentation: TermVocabularyPresentation
    @Environment(\.dismiss) private var dismiss

    private var entry: CourseVocabularyCatalog.Entry? {
        presentation.catalog.entries.first(where: { presentation.selected.contains($0.id) })
    }

    var body: some View {
        if let entry {
            TermLookupDrawer(
                item: TermLookupItem(vocabulary: entry),
                onClose: { dismiss() },
                markdown: { source in NativeTermMarkdown(markdown: source) },
                footer: { EmptyView() }
            )
        } else {
            Text("未找到词条")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(StudyAppearance.surface)
        }
    }
}

private struct NativeTermMarkdown: View {
    let markdown: String
    @State private var height: Double = 60

    var body: some View {
        NativeTermMarkdownWebView(markdown: markdown) { value in
            if value > 1, abs(value - height) > 0.5 { height = value }
        }
        .frame(height: max(32, height))
    }
}

private struct NativeTermMarkdownWebView: UIViewRepresentable {
    let markdown: String
    let onHeight: (Double) -> Void
    @Environment(\.colorScheme) private var colorScheme

    func makeCoordinator() -> Coordinator { Coordinator(onHeight: onHeight, markdown: markdown) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        web.navigationDelegate = context.coordinator
        context.coordinator.webView = web
        web.loadFileURL(ReaderAssets.reader.appendingPathComponent("ai-answer.html"),
                        allowingReadAccessTo: ReaderAssets.reader)
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        web.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        context.coordinator.onHeight = onHeight
        context.coordinator.request(web, markdown: markdown)
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.cancel()
        web.stopLoading()
        web.navigationDelegate = nil
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var onHeight: (Double) -> Void
        weak var webView: WKWebView?
        private var ready = false
        private var rendering = false
        private var disposed = false
        private var requested: String?
        private var rendered: String?
        private var attempted: String?
        private var lastHeight: Double = 0

        init(onHeight: @escaping (Double) -> Void, markdown: String) {
            self.onHeight = onHeight
            self.requested = markdown
        }

        func cancel() {
            disposed = true
            ready = false
            requested = nil
            attempted = nil
            webView = nil
        }

        func request(_ web: WKWebView, markdown: String) {
            webView = web
            if requested != markdown { attempted = nil }
            requested = markdown
            render(web)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            render(webView)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = navigationAction.request.url,
               ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        private func render(_ web: WKWebView) {
            guard ready, !disposed, !rendering, let source = requested,
                  source != rendered, source != attempted else { return }
            rendering = true
            attempted = source
            web.callAsyncJavaScript(
                """
                let style = document.getElementById('term-drawer-style');
                if (!style) { style = document.createElement('style'); style.id = 'term-drawer-style'; document.head.appendChild(style); }
                style.textContent = '#article{padding:0!important;} #article>:first-child{margin-top:0;} #article>:last-child{margin-bottom:0;}';
                if (!window.AIAnswer) { await new Promise(resolve => setTimeout(resolve, 60)); }
                await window.AIAnswer.update(source, false, 0, '', 'off', false, null, true);
                return Math.ceil(document.getElementById('article').getBoundingClientRect().height) + 4;
                """,
                arguments: ["source": source], in: nil, in: .page
            ) { [weak self] result in
                Task { @MainActor in
                    guard let self else { return }
                    self.rendering = false
                    guard !self.disposed else { return }
                    switch result {
                    case .success(let value):
                        self.rendered = source
                        self.attempted = nil
                        if let height = value as? Double, height > 0, abs(height - self.lastHeight) > 0.5 {
                            self.lastHeight = height
                            self.onHeight(height)
                        }
                    case .failure(let error):
                        print("词汇/术语排版失败：", error.localizedDescription)
                    }
                    if self.requested != self.rendered, self.requested != self.attempted, let web = self.webView {
                        self.render(web)
                    }
                }
            }
        }
    }
}

struct GlossaryMarkdownContent: View {
    let markdown: String
    @Environment(\.courseGlossary) private var glossary
    @State private var presentation: GlossaryPresentation?

    var body: some View {
        MarkdownContentView(markdown: markdown, onPresentTerm: { ids in
            if let glossary {
                presentation = GlossaryPresentation(catalog: glossary.catalog, courseID: glossary.courseID, selected: ids)
            }
        })
        .sheet(item: $presentation) { value in
            NativeGlossaryView(presentation: value, onOpen: { glossary?.open($0) })
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
    }
}
