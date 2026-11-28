import SwiftUI
import Translation

struct EnglishReadingTranslation: View {
    struct Material: Identifiable {
        let id = UUID()
        let title: String
        let source: String
    }

    let material: Material
    @Environment(\.dismiss) private var dismiss
    @State private var configuration: TranslationSession.Configuration?
    @State private var result: [String] = []
    @State private var issue: String?
    @State private var working = false

    private var paragraphs: [String] {
        material.source.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if working { ProgressView("正在翻译阅读材料") }
                    if let issue {
                        Text(issue).font(.footnote).foregroundStyle(.secondary)
                        Button("重新翻译", action: start).buttonStyle(.bordered)
                    }
                    ForEach(Array(paragraphs.enumerated()), id: \.offset) { index, paragraph in
                        VStack(alignment: .leading, spacing: 10) {
                            EnglishMarkdown(text: paragraph)
                            if result.indices.contains(index) {
                                Text(result[index]).textSelection(.enabled).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(24).frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("全文翻译")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } } }
            .task { start() }
            .translationTask(configuration) { session in
                do {
                    let source = paragraphs
                    let requests = source.enumerated().map {
                        TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset))
                    }
                    let replies = try await session.translations(from: requests)
                    var translated = Array(repeating: "", count: source.count)
                    for reply in replies {
                        if let key = reply.clientIdentifier, let index = Int(key), translated.indices.contains(index) {
                            translated[index] = reply.targetText
                        }
                    }
                    try Task.checkCancellation()
                    result = translated
                    working = false
                } catch is CancellationError {
                } catch {
                    working = false
                    issue = error.localizedDescription
                }
            }
        }
    }

    private func start() {
        guard !working else { return }
        issue = nil
        working = true
        if configuration == nil {
            configuration = .init(source: Locale.Language(identifier: "en"), target: Locale.Language(identifier: "zh-Hans"))
        } else { configuration?.invalidate() }
    }
}
