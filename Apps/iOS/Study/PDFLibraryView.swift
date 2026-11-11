import SwiftUI
import UniformTypeIdentifiers

struct PDFLibraryView: View {
    @ObservedObject var library: LocalPDFLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var selected: LocalPDF?
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            Group {
                if library.files.isEmpty {
                    ContentUnavailableView {
                        Label("PDF 阅读", systemImage: "doc.richtext")
                    } description: {
                        Text("导入的 PDF 会出现在课程目录中。")
                    } actions: {
                        Button("导入 PDF") { importing = true }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    List {
                        ForEach(library.files) { file in
                            Button {
                                library.markOpened(file)
                                selected = library.files.first(where: { $0.id == file.id }) ?? file
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(file.name).lineLimit(2)
                                    Text(file.openedAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .onDelete { offsets in
                            for file in offsets.map({ library.files[$0] }) {
                                do { try library.remove(file) } catch { issue = error.localizedDescription }
                            }
                        }
                    }
                }
            }
            .navigationTitle("PDF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button("导入", systemImage: "doc.badge.plus") { importing = true } }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                for url in urls {
                    do { try library.importFile(url) } catch { issue = error.localizedDescription }
                }
            }
            .alert("PDF", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
                Button("知道了") { issue = nil }
            } message: {
                Text(issue ?? "")
            }
            .sheet(item: $selected) { file in
                PDFReaderView(title: file.name, url: library.fileURL(for: file), documentID: file.id)
            }
        }
    }
}
