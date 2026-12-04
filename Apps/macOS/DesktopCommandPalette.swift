import SwiftUI
import LearningCore

struct DesktopPaletteCommand: Identifiable {
    let title: String
    let symbol: String
    var enabled = true
    let perform: () -> Void
    var id: String { title }
}

struct DesktopCommandPalette: View {
    let files: [CourseNavigationItem]
    let search: CourseSearchIndex?
    let commands: [DesktopPaletteCommand]
    let onCommand: (DesktopPaletteCommand) -> Void
    let onOpen: (ReaderDocumentTarget) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var query = ""
    @State private var results = [ReaderSearchResult]()

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var available: [DesktopPaletteCommand] {
        commands.filter { $0.enabled && (term.isEmpty || $0.title.localizedStandardContains(term)) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索课程文件、正文与命令", text: $query)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit {
                        if let match = results.first { choose(match.target) }
                        else if let command = available.first { choose(command) }
                    }
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(13)
            Divider()
            List {
                if !available.isEmpty {
                    Section("命令") {
                        ForEach(available) { command in
                            Button { choose(command) } label: { Label(command.title, systemImage: command.symbol) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                if !results.isEmpty {
                    Section(term.isEmpty ? "课程文件" : "匹配文件") {
                        ForEach(results) { result in
                            Button { choose(result.target) } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(result.title)
                                    Text(result.subtitle ?? result.path).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(.plain)
                        }
                    }
                }
                if results.isEmpty && available.isEmpty { Text("没有匹配结果").foregroundStyle(.secondary) }
            }.listStyle(.inset)
        }
        .frame(width: 560, height: 390)
        .onAppear { focused = true }
        .task(id: query) {
            let value = term
            if !value.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
            guard !Task.isCancelled else { return }
            do {
                let matches = try await BackgroundWork.run {
                    value.isEmpty ? [] : search?.results(for: value, limit: 24) ?? []
                }
                guard !Task.isCancelled else { return }
                let ids = Set(matches.map { $0.kind.rawValue + ":" + $0.path })
                let matchingFiles = files.lazy.filter { item in
                    !ids.contains(item.id) && (value.isEmpty || item.label.localizedStandardContains(value) || item.target.path.localizedStandardContains(value))
                }
                results = matches + matchingFiles.prefix(max(0, 24 - matches.count)).map {
                    .init(kind: $0.target.kind, path: $0.target.path, documentLabel: $0.label)
                }
            } catch {}
        }
    }

    private func choose(_ target: ReaderDocumentTarget) {
        onOpen(target)
        dismiss()
    }

    private func choose(_ command: DesktopPaletteCommand) {
        onCommand(command)
        dismiss()
    }
}
