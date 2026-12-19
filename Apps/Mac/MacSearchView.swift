import SwiftUI
import AppKit
import LearningCore

struct MacSearchView: View {
    let index: CourseSearchIndex?
    var loading = false
    var recent: [ReaderWebState.Visit] = []
    var courseTitle: String = ""
    let onOpen: (ReaderDocumentTarget) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [ReaderSearchResult] = []
    @State private var resultQuery = ""

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                MacSearchField(text: $query, placeholder: "搜索讲义、练习与正文") {
                    openFirst()
                }
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            Divider()
            content(results)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 620, height: 480)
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
            recentSection
        } else if found.isEmpty {
            ContentUnavailableView("没有结果", systemImage: "magnifyingglass", description: Text("换一个关键词试试。"))
        } else {
            let directories = MacPathDisambiguator.directories(for: found.map(\.path))
            List(found) { result in
                Button {
                    open(result)
                } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: result.kind == .exercise ? "pencil.and.list.clipboard" : "doc.text")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(width: 18)
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(result.title)
                                .lineLimit(1)
                            if let snippet = result.snippet, !snippet.isEmpty {
                                Text(snippet)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            if let directory = directories[result.path], !directory.isEmpty {
                                Text(directory)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(result.path)
            }
            .listStyle(.inset)
        }
    }

    @ViewBuilder private var recentSection: some View {
        let entries = recent.filter { !$0.missing }.prefix(10)
        if entries.isEmpty {
            ContentUnavailableView("搜索课程内容", systemImage: "magnifyingglass",
                                   description: Text("输入关键词搜索讲义、练习与正文。"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("最近打开")
                        .font(.headline)
                    if !courseTitle.isEmpty {
                        Text(courseTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 8)
                let recentDirectories = MacPathDisambiguator.directories(for: entries.map(\.path))
                List(Array(entries)) { visit in
                    Button {
                        guard let kind = DocumentKind(rawValue: visit.kind) else { return }
                        onOpen(ReaderDocumentTarget(kind: kind, path: visit.path))
                        dismiss()
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: visit.kind == "exercise" ? "pencil.and.list.clipboard" : "doc.text")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .frame(width: 18)
                                .padding(.top, 1)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(visit.label)
                                    .lineLimit(2)
                                if let directory = recentDirectories[visit.path], !directory.isEmpty {
                                    Text(directory)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 8)
                            Text(Date(timeIntervalSince1970: visit.time / 1000), format: .dateTime.month().day().hour().minute())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(visit.path)
                }
                .listStyle(.inset)
            }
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


enum MacPathDisambiguator {
    static func directories(for paths: [String]) -> [String: String] {
        let unique = Set(paths)
        var result: [String: String] = [:]
        for path in unique {
            let dir = (path as NSString).deletingLastPathComponent
            let components = dir.split(separator: "/").map(String.init)
            if components.isEmpty {
                result[path] = ""
                continue
            }
            let others = unique.subtracting([path])
            var chosen = components.suffix(min(2, components.count)).joined(separator: "/")
            for length in 1...components.count {
                let suffix = components.suffix(length).joined(separator: "/")
                let collides = others.contains { other in
                    let otherComponents = ((other as NSString).deletingLastPathComponent).split(separator: "/").map(String.init)
                    return otherComponents.count >= length && otherComponents.suffix(length).joined(separator: "/") == suffix
                }
                if !collides {
                    chosen = suffix
                    break
                }
            }
            result[path] = chosen
        }
        return result
    }
}

private struct MacSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = placeholder
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.submit(_:))
        DispatchQueue.main.async {
            if let window = field.window, window.firstResponder !== field {
                window.makeFirstResponder(field)
            }
        }
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: MacSearchField

        init(_ parent: MacSearchField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            parent.text = field.stringValue
        }

        @objc func submit(_ sender: NSSearchField) {
            if sender.stringValue != parent.text { parent.text = sender.stringValue }
            parent.onSubmit()
        }
    }
}
