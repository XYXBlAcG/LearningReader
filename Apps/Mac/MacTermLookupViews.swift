import SwiftUI
import WebKit
import AppKit
import Foundation
import LearningCore

struct MacTermPresentation: Identifiable {
    enum Kind {
        case glossary(CourseGlossaryCatalog)
        case vocabulary(CourseVocabularyCatalog)
    }

    let id = UUID()
    let kind: Kind
    let selected: [String]
}

struct MacTermLookupSheet: View {
    let presentation: MacTermPresentation
    let onOpenNote: (ReaderDocumentTarget) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            switch presentation.kind {
            case .glossary(let catalog):
                MacGlossaryLookupView(catalog: catalog,
                                      selected: presentation.selected,
                                      onOpenNote: onOpenNote,
                                      onClose: { dismiss() })
            case .vocabulary(let catalog):
                MacVocabularyLookupView(catalog: catalog,
                                        selected: presentation.selected,
                                        onClose: { dismiss() })
            }
        }
        .onExitCommand { dismiss() }
    }
}

private struct MacGlossaryLookupView: View {
    let catalog: CourseGlossaryCatalog
    let selected: [String]
    let onOpenNote: (ReaderDocumentTarget) -> Void
    let onClose: () -> Void
    @State private var activeID: String?
    @State private var showBack: Bool
    @State private var relatedStack: [String] = []
    @State private var query = ""
    @State private var subject = ""

    init(catalog: CourseGlossaryCatalog,
         selected: [String],
         onOpenNote: @escaping (ReaderDocumentTarget) -> Void,
         onClose: @escaping () -> Void) {
        self.catalog = catalog
        self.selected = selected
        self.onOpenNote = onOpenNote
        self.onClose = onClose
        let direct = selected.count == 1 ? catalog.terms.first(where: { $0.id == selected[0] }) : nil
        _activeID = State(initialValue: direct?.id)
        _showBack = State(initialValue: direct == nil)
    }

    private var openedDirectly: Bool {
        selected.count == 1 && catalog.terms.contains(where: { $0.id == selected[0] })
    }

    private var terms: [CourseGlossaryCatalog.Term] {
        let ids = Set(selected)
        return catalog.terms.filter { term in
            (ids.isEmpty || ids.contains(term.id))
                && (subject.isEmpty || term.subject == subject)
                && (query.isEmpty || ([term.term, term.subject, term.body] + term.aliases).contains { $0.localizedCaseInsensitiveContains(query) })
        }
    }

    var body: some View {
        if let activeID, let term = catalog.terms.first(where: { $0.id == activeID }) {
            let item = TermLookupItem(glossaryTerm: term)
            let relatedItems = term.related.compactMap { id in
                catalog.terms.first(where: { $0.id == id }).map(TermLookupItem.init(glossaryTerm:))
            }
            TermLookupDrawer(
                item: item,
                relatedItems: relatedItems,
                onSelectRelated: { related in
                    guard catalog.terms.contains(where: { $0.id == related.sourceID }) else { return }
                    if let current = self.activeID { self.relatedStack.append(current) }
                    self.activeID = related.sourceID
                    self.showBack = true
                },
                onOpenNote: onOpenNote,
                onBack: showBack ? {
                    if let previous = self.relatedStack.popLast() {
                        self.activeID = previous
                        self.showBack = !self.openedDirectly || !self.relatedStack.isEmpty
                    } else {
                        self.activeID = nil
                        self.showBack = true
                    }
                } : nil,
                onClose: onClose,
                markdown: { MacTermMarkdownView(markdown: $0) },
                footer: { EmptyView() }
            )
        } else {
            lookupList
        }
    }

    private var lookupList: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(selected.count > 1 ? "选择术语含义" : "课程术语库")
                        .font(.title2.weight(.semibold))
                    Text("共 \(catalog.terms.count) 个术语")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.06), in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
            .padding(.leading, 20)
            .padding(.trailing, 8)
            .padding(.vertical, 10)
            Rectangle()
                .fill(StudyAppearance.separator)
                .frame(height: 1)
            if selected.isEmpty {
                HStack(spacing: 8) {
                    TextField("搜索术语、别名或释义", text: $query)
                        .textFieldStyle(.roundedBorder)
                    Picker("学科", selection: $subject) {
                        Text("全部学科").tag("")
                        ForEach(Array(Set(catalog.terms.map(\.subject))).sorted(), id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            if terms.isEmpty {
                VStack(spacing: 6) {
                    Text(selected.isEmpty ? "当前课程未提供术语" : "没有匹配的术语")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(terms) { term in
                            Button {
                                activeID = term.id
                                showBack = true
                                relatedStack.removeAll()
                            } label: {
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(term.term)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(.primary)
                                        Text(term.subject)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 16)
                                .frame(minHeight: 48)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Rectangle()
                                .fill(StudyAppearance.separator)
                                .frame(height: 1)
                                .padding(.leading, 16)
                        }
                    }
                }
            }
        }
        .background(StudyAppearance.surface)
    }
}

private struct MacVocabularyLookupView: View {
    let catalog: CourseVocabularyCatalog
    let selected: [String]
    let onClose: () -> Void

    private var entry: CourseVocabularyCatalog.Entry? {
        catalog.entries.first(where: { selected.contains($0.id) })
    }

    var body: some View {
        if let entry {
            TermLookupDrawer(
                item: TermLookupItem(vocabulary: entry),
                onClose: onClose,
                markdown: { MacTermMarkdownView(markdown: $0) },
                footer: { EmptyView() }
            )
        } else {
            VStack(spacing: 12) {
                Text("未找到词条")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("关闭", action: onClose)
                    .buttonStyle(MacCompactPrimaryButtonStyle())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(StudyAppearance.surface)
        }
    }
}

private struct MacTermMarkdownView: View {
    let markdown: String
    @State private var height: Double = 80

    var body: some View {
        MacTermMarkdownWebView(markdown: markdown) { value in
            if value > 1, abs(value - height) > 0.5 { height = value }
        }
        .frame(height: max(40, height))
    }
}

private struct MacTermMarkdownWebView: NSViewRepresentable {
    let markdown: String
    let onHeight: (Double) -> Void
    @Environment(\.colorScheme) private var colorScheme

    func makeCoordinator() -> Coordinator { Coordinator(onHeight: onHeight, markdown: markdown) }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.setValue(false, forKey: "drawsBackground")
        web.underPageBackgroundColor = .clear
        web.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        web.navigationDelegate = context.coordinator
        context.coordinator.webView = web
        web.loadFileURL(ReaderAssets.reader.appendingPathComponent("ai-answer.html"),
                        allowingReadAccessTo: ReaderAssets.reader)
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        web.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        context.coordinator.onHeight = onHeight
        context.coordinator.request(web, markdown: markdown)
    }

    static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) {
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
                NSWorkspace.shared.open(url)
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
                        if let height = value as? Double, height > 0 {
                            let next = height
                            if abs(next - self.lastHeight) > 0.5 {
                                self.lastHeight = next
                                self.onHeight(next)
                            }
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
