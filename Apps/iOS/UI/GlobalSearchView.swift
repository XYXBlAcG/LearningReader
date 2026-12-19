import SwiftUI
import LearningCore
import AICore
import PracticeCore
import WebContent

struct GlobalSearchView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var visibility: CatalogVisibilityStore
    let htmlDocuments: [HTMLDocument]
    let pdfFiles: [LocalPDF]
    let onOpenDocument: (ReaderDocumentTarget) -> Void
    let onOpenStudy: (StudySummary) -> Void
    let onOpenAnnotation: (CourseAnnotation) -> Void
    let onOpenPractice: (UUID) -> Void
    let onOpenHTML: (HTMLDocument) -> Void
    let onOpenPDF: (LocalPDF) -> Void
    @EnvironmentObject private var study: StudyWorkspace
    @EnvironmentObject private var annotations: AnnotationWorkspace
    @EnvironmentObject private var practice: PracticeWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var focused: Bool

    private var value: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @State private var documents: [ReaderSearchResult] = []
    @State private var searchPending = false
    @State private var searchIssue: String?

    private var searchRequest: CourseSearchRequest {
        .init(snapshotID: model.snapshot?.id, query: value, visibility: visibility.visibility(for: model.selected?.id ?? ""))
    }

    private var studies: [StudySummary] {
        guard !value.isEmpty else { return [] }
        return study.records.filter {
            $0.title.localizedCaseInsensitiveContains(value)
                || $0.question.localizedCaseInsensitiveContains(value)
                || $0.searchText.localizedCaseInsensitiveContains(value)
        }
    }

    private var notes: [CourseAnnotation] {
        guard !value.isEmpty else { return [] }
        return annotations.items.filter {
            $0.quote.localizedCaseInsensitiveContains(value)
                || $0.note.localizedCaseInsensitiveContains(value)
                || $0.source.path.localizedCaseInsensitiveContains(value)
        }
    }

    private var reviews: [PracticeItem] {
        guard !value.isEmpty else { return [] }
        var seen = Set<String>()
        var result: [PracticeItem] = []
        for item in practice.items where !item.isRemoved {
            let matches = item.title.localizedCaseInsensitiveContains(value)
                || item.question.localizedCaseInsensitiveContains(value)
                || item.answer.localizedCaseInsensitiveContains(value)
                || item.notes.localizedCaseInsensitiveContains(value)
            guard matches else { continue }
            let keySource = item.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? item.title + "|" + item.answer
                : item.question
            let key = SearchResultText.dedupKey(keySource)
            if seen.insert(key).inserted { result.append(item) }
        }
        return result
    }

    private var html: [HTMLDocument] {
        guard !value.isEmpty else { return [] }
        return htmlDocuments.filter { $0.name.localizedCaseInsensitiveContains(value) }
    }

    private var pdf: [LocalPDF] {
        guard !value.isEmpty else { return [] }
        return pdfFiles.filter { $0.name.localizedCaseInsensitiveContains(value) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if value.isEmpty {
                    StudyEmptyState(title: "搜索课程内容",
                                    systemImage: "magnifyingglass",
                                    description: "试试搜索「极限」「错题」或课程名。")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding()
                        .background(AppTheme.settingsBackground.ignoresSafeArea())
                } else {
                    List {
                        if !documents.isEmpty {
                            Section("课程内容") {
                                ForEach(documents) { document in
                                    Button { dismiss(); onOpenDocument(document.target) } label: {
                                        SearchResultRow(title: SearchResultText.clean(document.title),
                                                        snippet: document.subtitle.map(SearchResultText.clean),
                                                        meta: document.path)
                                    }
                                    .buttonStyle(SearchResultButtonStyle())
                                }
                            }
                        }
                        if !html.isEmpty || !pdf.isEmpty {
                            Section("本地文件") {
                                ForEach(html.prefix(6)) { document in
                                    Button { onOpenHTML(document); dismiss() } label: {
                                        SearchResultRow(title: document.name, snippet: nil, meta: "网页")
                                    }
                                    .buttonStyle(SearchResultButtonStyle())
                                }
                                ForEach(pdf.prefix(6)) { file in
                                    Button { onOpenPDF(file); dismiss() } label: {
                                        SearchResultRow(title: file.name, snippet: nil, meta: "PDF")
                                    }
                                    .buttonStyle(SearchResultButtonStyle())
                                }
                            }
                        }
                        if !studies.isEmpty {
                            Section(studies.count > 8 ? "AI 讲解 · \(studies.count) 条" : "AI 讲解") {
                                ForEach(studies.prefix(8)) { record in
                                    let title = SearchResultText.studyHeadline(record)
                                    Button { onOpenStudy(record); dismiss() } label: {
                                        SearchResultRow(title: title,
                                                        snippet: SearchResultText.studySnippet(record, query: value),
                                                        meta: SearchResultText.metaLine(source: record.source, date: record.updatedAt))
                                    }
                                    .buttonStyle(SearchResultButtonStyle())
                                }
                            }
                        }
                        if !notes.isEmpty {
                            Section(notes.count > 8 ? "笔记与高亮 · \(notes.count) 条" : "笔记与高亮") {
                                ForEach(notes.prefix(8)) { item in
                                    let title = SearchResultText.noteTitle(item, query: value)
                                    Button { onOpenAnnotation(item); dismiss() } label: {
                                        SearchResultRow(title: title,
                                                        snippet: SearchResultText.noteSnippet(item, query: value, title: title),
                                                        meta: SearchResultText.metaLine(source: item.source, date: item.updatedAt))
                                    }
                                    .buttonStyle(SearchResultButtonStyle())
                                }
                            }
                        }
                        if !reviews.isEmpty {
                            Section(reviews.count > 8 ? "复习 · \(reviews.count) 条" : "复习") {
                                ForEach(reviews.prefix(8)) { item in
                                    let title = SearchResultText.reviewTitle(item)
                                    let flags = [item.mistake ? "错题" : nil, item.favorite ? "收藏" : nil].compactMap { $0 }
                                    Button { onOpenPractice(item.id); dismiss() } label: {
                                        SearchResultRow(title: title,
                                                        snippet: SearchResultText.reviewSnippet(item, query: value, title: title),
                                                        meta: SearchResultText.metaLine(source: item.source, date: item.createdAt, flags: flags))
                                    }
                                    .buttonStyle(SearchResultButtonStyle())
                                }
                            }
                        }
                        if searchPending { ProgressView("正在搜索课程") }
                        if let searchIssue { Text(searchIssue).foregroundStyle(.secondary) }
                        if !searchPending && searchIssue == nil && documents.isEmpty && studies.isEmpty && notes.isEmpty && reviews.isEmpty && html.isEmpty && pdf.isEmpty {
                            StudyEmptyState(title: "没有匹配的内容",
                                            systemImage: "magnifyingglass",
                                            description: "换个关键词或清除筛选试试。")
                                .padding(.vertical, 24)
                        }
                    }
                    .listStyle(.insetGrouped)
                    .appSettingsChrome()
                }
            }
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "搜索课程、笔记、AI 与复习")
            .task(id: searchRequest) {
                let request = searchRequest
                documents = []
                searchIssue = nil
                searchPending = false
                guard !request.query.isEmpty, let snapshot = model.snapshot else { return }
                searchPending = true
                do { documents = try await request.results(in: snapshot, limit: 12) }
                catch is CancellationError { return }
                catch { searchIssue = error.localizedDescription }
                searchPending = false
            }
            .searchFocused($focused)
            .scrollDismissesKeyboard(.interactively)
            .onAppear { focused = true }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } } }
            .interactiveDismissDisabled(!value.isEmpty)
            .presentationDragIndicator(.hidden)
        }
    }
}

private struct SearchResultButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.62 : 1)
    }
}

private struct SearchResultRow: View {
    let title: String
    let snippet: String?
    let meta: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            SearchResultTextBlock(text: title, font: .body.weight(.medium), color: .primary, lineLimit: 2)
            if let snippet, !snippet.isEmpty {
                SearchResultTextBlock(text: snippet, font: .subheadline, color: .secondary, lineLimit: 2)
            }
            if let meta, !meta.isEmpty {
                Text(meta)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
    }
}

private struct SearchResultTextBlock: View {
    let text: String
    let font: Font
    let color: Color
    let lineLimit: Int

    var body: some View {
        Group {
            if SearchResultText.hasBalancedDollars(text) {
                FormulaSummary(source: text)
            } else {
                Text(text.replacingOccurrences(of: "$", with: ""))
            }
        }
        .font(font)
        .foregroundStyle(color)
        .lineLimit(lineLimit)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum SearchResultText {
    private static let monthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()
    private static let fullDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日"
        return formatter
    }()

    static func hasBalancedDollars(_ text: String) -> Bool {
        guard text.contains("$") else { return false }
        return text.reduce(0) { $1 == "$" ? $0 + 1 : $0 }.isMultiple(of: 2)
    }

    static func clean(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        var text = raw
        text = text.replacingOccurrences(of: #"!\[[^\]]*\]\([^)]*\)"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        let markers = #"(?m)^\s{0,3}(?:#{1,6}\s*|>\s*|[-*+]\s+|\d+\.\s+)"#
        for _ in 0..<2 {
            text = text.replacingOccurrences(of: markers, with: "", options: .regularExpression)
        }
        text = text.replacingOccurrences(of: #"\*\*([^*\n]+)\*\*"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #"__([^_\n]+)__"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: "`", with: "")
        text = text.replacingOccurrences(of: "$$", with: "$")
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func dedupKey(_ raw: String) -> String {
        clean(raw).lowercased().replacingOccurrences(of: " ", with: "")
    }

    static func excerpt(_ raw: String, maxLength: Int = 96) -> String {
        let cleaned = clean(raw)
        guard cleaned.count > maxLength else { return cleaned }
        return String(cleaned.prefix(maxLength)) + "…"
    }

    static func snippet(_ raw: String, matching query: String, maxLength: Int = 96) -> String? {
        let text = clean(raw)
        guard !text.isEmpty, !query.isEmpty else { return nil }
        guard let queryRange = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else { return nil }
        let total = text.count
        guard total > maxLength else { return text }
        let matchStart = text.distance(from: text.startIndex, to: queryRange.lowerBound)
        let matchEnd = text.distance(from: text.startIndex, to: queryRange.upperBound)
        let matchLength = matchEnd - matchStart
        let leadingBudget = max(12, (maxLength - min(matchLength, maxLength)) / 3)
        var startOffset = max(0, matchStart - leadingBudget)
        var endOffset = min(total, startOffset + maxLength)
        if endOffset < matchEnd { endOffset = min(total, matchEnd + 12) }
        if endOffset - startOffset < maxLength { startOffset = max(0, endOffset - maxLength) }
        let regex = try? NSRegularExpression(pattern: #"\$[^$\n]+\$"#)
        let ns = text as NSString
        let formulaBounds: [(Int, Int)] = (regex?.matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? []).compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            return (text.distance(from: text.startIndex, to: range.lowerBound),
                    text.distance(from: text.startIndex, to: range.upperBound))
        }
        for (formulaStart, formulaEnd) in formulaBounds {
            if startOffset > formulaStart && startOffset < formulaEnd { startOffset = formulaStart }
            if endOffset > formulaStart && endOffset < formulaEnd { endOffset = formulaEnd }
        }
        startOffset = max(0, min(startOffset, total))
        endOffset = max(startOffset, min(endOffset, total))
        let start = text.index(text.startIndex, offsetBy: startOffset)
        let end = text.index(text.startIndex, offsetBy: endOffset)
        var result = String(text[start..<end])
        if startOffset > 0 { result = "…" + result }
        if endOffset < total { result += "…" }
        return result
    }

    static func studyHeadline(_ record: StudySummary) -> String {
        let title = collapsed(record.title)
        let question = collapsed(record.question)
        var chosen = title
        if !question.isEmpty {
            let sharesLongPrefix = title.count >= 45 && question.hasPrefix(String(title.prefix(45)))
            let truncatedFormula = title.contains("$") && !hasBalancedDollars(title)
            if title == question || sharesLongPrefix || truncatedFormula {
                chosen = question
            }
        }
        let cleaned = clean(chosen)
        return cleaned.isEmpty ? "未命名讲解" : cleaned
    }

    static func studySnippet(_ record: StudySummary, query: String) -> String? {
        let question = record.question
        var transcript = record.searchText
        if !question.isEmpty, transcript.hasPrefix(question) {
            transcript = String(transcript.dropFirst(question.count))
        }
        if let hit = snippet(transcript, matching: query) { return hit }
        if let hit = snippet(question, matching: query) { return hit }
        let preview = excerpt(transcript)
        return preview.isEmpty ? nil : preview
    }

    static func reviewTitle(_ item: PracticeItem) -> String {
        let cleanedTitle = clean(item.title)
        if !cleanedTitle.isEmpty { return cleanedTitle }
        let cleanedQuestion = clean(item.question)
        return cleanedQuestion.isEmpty ? "复习条目" : String(cleanedQuestion.prefix(60))
    }

    static func reviewSnippet(_ item: PracticeItem, query: String, title: String) -> String? {
        var candidates: [String] = []
        var seen = Set<String>()
        for raw in [item.question, item.answer, item.notes] {
            let cleaned = clean(raw)
            guard !cleaned.isEmpty, !title.localizedCaseInsensitiveContains(cleaned) else { continue }
            guard seen.insert(cleaned).inserted else { continue }
            candidates.append(cleaned)
        }
        let matched = candidates.filter { $0.localizedCaseInsensitiveContains(query) }
        let ordered = matched + candidates.filter { !$0.localizedCaseInsensitiveContains(query) }
        guard let first = ordered.first else { return nil }
        if first.localizedCaseInsensitiveContains(query) {
            return snippet(first, matching: query) ?? excerpt(first)
        }
        return excerpt(first)
    }

    static func noteTitle(_ item: CourseAnnotation, query: String) -> String {
        let quote = clean(item.quote)
        if !quote.isEmpty {
            if quote.count > 120, let hit = snippet(quote, matching: query) { return hit }
            return quote
        }
        let note = clean(item.note)
        return note.isEmpty ? "高亮" : excerpt(note, maxLength: 80)
    }

    static func noteSnippet(_ item: CourseAnnotation, query: String, title: String) -> String? {
        let quote = clean(item.quote)
        let note = clean(item.note)
        if !note.isEmpty {
            if note.localizedCaseInsensitiveContains(query) {
                return snippet(note, matching: query) ?? excerpt(note)
            }
            if !title.localizedCaseInsensitiveContains(note) {
                return excerpt(note)
            }
        }
        if quote.localizedCaseInsensitiveContains(query), let hit = snippet(quote, matching: query),
           !title.localizedCaseInsensitiveContains(hit) {
            return hit
        }
        return nil
    }

    static func sourceLabel(_ source: StudySource?) -> String? {
        guard let source, !source.path.isEmpty || !source.kind.isEmpty else { return nil }
        if source.kind == "web" || source.path.hasPrefix("http://") || source.path.hasPrefix("https://") {
            if let host = URL(string: source.path)?.host { return host }
            return "网页"
        }
        switch source.kind {
        case "glossary": return "词汇笔记"
        case "toolbox": return "工具"
        case "choiceReview", "aiChoice": return "选择题"
        case "review": return source.path.isEmpty ? "练习" : source.path
        default:
            let name = PracticeSourceLabels.fallback(source)
            return name == "本地内容" ? nil : name
        }
    }

    static func metaLine(source: StudySource?, date: Date?, flags: [String] = []) -> String? {
        var parts: [String] = []
        if let label = sourceLabel(source) { parts.append(label) }
        parts.append(contentsOf: flags)
        if let date { parts.append(dateText(date)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func dateText(_ date: Date) -> String {
        let calendar = Calendar.current
        let formatter = calendar.component(.year, from: date) == calendar.component(.year, from: Date())
            ? monthDayFormatter : fullDateFormatter
        return formatter.string(from: date)
    }

    private static func collapsed(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
