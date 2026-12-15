import SwiftUI
import LearningCore

struct MacSearchView: View {
    let index: CourseSearchIndex?
    var loading = false
    let onOpen: (ReaderDocumentTarget) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [ReaderSearchResult] = []
    @State private var resultQuery = ""
    @FocusState private var focused: Bool

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索讲义、练习与正文", text: $query)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { openFirst() }
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除")
                }
                Button("取消") { dismiss() }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            Divider()
            content(results)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 620, height: 480)
        .onAppear { focused = true }
        .task(id: query) { await updateResults(for: query) }
    }

    @ViewBuilder private func content(_ found: [ReaderSearchResult]) -> some View {
        if index == nil {
            if loading {
                ProgressView("正在准备搜索…")
            } else {
                ContentUnavailableView("此课程没有搜索索引", systemImage: "magnifyingglass")
            }
        } else if trimmedQuery.isEmpty {
            ContentUnavailableView("搜索课程", systemImage: "magnifyingglass", description: Text("输入关键词查找讲义、练习与正文。"))
        } else if found.isEmpty {
            ContentUnavailableView("没有结果", systemImage: "magnifyingglass", description: Text("换一个关键词试试。"))
        } else {
            List(found) { result in
                Button {
                    open(result)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(result.title)
                            .lineLimit(1)
                        if let snippet = result.snippet, !snippet.isEmpty {
                            Text(snippet)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Text(result.path)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.inset)
        }
    }

    private func updateResults(for rawQuery: String) async {
        let term = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index, !term.isEmpty else {
            results = []
            resultQuery = ""
            return
        }
        do {
            try await Task.sleep(for: .milliseconds(150))
        } catch {
            return
        }
        guard !Task.isCancelled else { return }
        let found = (try? await BackgroundWork.run { index.results(for: term, limit: 40) }) ?? []
        guard !Task.isCancelled else { return }
        results = found
        resultQuery = term
    }

    private func openFirst() {
        let term = trimmedQuery
        guard !term.isEmpty, let index else { return }
        // 防抖尚未完成时按回车，退回到同步查询，确保打开的是当前关键词的首个结果。
        let found = resultQuery == term ? results : index.results(for: term, limit: 40)
        guard let first = found.first else { return }
        open(first)
    }

    private func open(_ result: ReaderSearchResult) {
        onOpen(ReaderDocumentTarget(kind: result.kind, path: result.path, anchor: result.anchor ?? ""))
        dismiss()
    }
}
