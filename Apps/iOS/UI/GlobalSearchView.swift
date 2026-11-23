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
        study.records.filter {
            $0.title.localizedCaseInsensitiveContains(value) || $0.searchText.localizedCaseInsensitiveContains(value)
        }
    }

    private var notes: [CourseAnnotation] {
        annotations.items.filter {
            $0.quote.localizedCaseInsensitiveContains(value) || $0.note.localizedCaseInsensitiveContains(value) || $0.source.path.localizedCaseInsensitiveContains(value)
        }
    }

    private var reviews: [PracticeItem] {
        practice.items.filter {
            $0.title.localizedCaseInsensitiveContains(value) || $0.question.localizedCaseInsensitiveContains(value) || $0.answer.localizedCaseInsensitiveContains(value)
        }
    }

    private var html: [HTMLDocument] {
        htmlDocuments.filter { $0.name.localizedCaseInsensitiveContains(value) }
    }

    private var pdf: [LocalPDF] {
        pdfFiles.filter { $0.name.localizedCaseInsensitiveContains(value) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if value.isEmpty {
                    ContentUnavailableView("搜索课程、笔记、AI 与复习", systemImage: "magnifyingglass")
                } else {
                    List {
                        if !documents.isEmpty {
                            Section("课程内容") {
                                ForEach(documents) { document in
                                    Button { dismiss(); onOpenDocument(document.target) } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(document.title).lineLimit(2)
                                            Text(document.subtitle ?? document.path).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                        }
                                    }
                                }
                            }
                        }
                        if !html.isEmpty || !pdf.isEmpty {
                            Section("本地文件") {
                                ForEach(html.prefix(6)) { document in
                                    Button { onOpenHTML(document); dismiss() } label: {
                                        Label(document.name, systemImage: "safari").lineLimit(2)
                                    }
                                }
                                ForEach(pdf.prefix(6)) { file in
                                    Button { onOpenPDF(file); dismiss() } label: {
                                        Label(file.name, systemImage: "doc.richtext").lineLimit(2)
                                    }
                                }
                            }
                        }
                        if !studies.isEmpty {
                            Section("AI 讲解") {
                                ForEach(studies.prefix(8)) { record in
                                    Button { onOpenStudy(record); dismiss() } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(record.title).lineLimit(2)
                                            Text(record.questionDigest).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                        }
                                    }
                                }
                            }
                        }
                        if !notes.isEmpty {
                            Section("笔记与高亮") {
                                ForEach(notes.prefix(8)) { item in
                                    Button { onOpenAnnotation(item); dismiss() } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(item.quote).lineLimit(2)
                                            if !item.note.isEmpty { Text(item.note).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                                        }
                                    }
                                }
                            }
                        }
                        if !reviews.isEmpty {
                            Section("复习") {
                                ForEach(reviews.prefix(8)) { item in
                                    Button { onOpenPractice(item.id); dismiss() } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(item.title).lineLimit(2)
                                            Text(item.question).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                        }
                                    }
                                }
                            }
                        }
                        if searchPending { ProgressView("正在搜索课程") }
                        if let searchIssue { Text(searchIssue).foregroundStyle(.secondary) }
                        if !searchPending && searchIssue == nil && documents.isEmpty && studies.isEmpty && notes.isEmpty && reviews.isEmpty && html.isEmpty && pdf.isEmpty {
                            ContentUnavailableView("没有匹配的内容", systemImage: "magnifyingglass")
                        }
                    }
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
