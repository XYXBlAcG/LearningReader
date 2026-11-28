import SwiftUI
import UniformTypeIdentifiers

struct LocalMaterialsView: View {
    @ObservedObject var library: LocalPDFLibrary
    @ObservedObject var web: WebWorkspaceModel
    @EnvironmentObject private var toast: ToastCenter
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var selected: LocalPDF?
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            List {
                Section("PDF") {
                    Button("导入 PDF", systemImage: "doc.badge.plus") { importing = true }
                    ForEach(library.files) { file in
                        Button {
                            library.markOpened(file)
                            selected = file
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
                LocalHTMLSection(model: web)
            }
            .navigationTitle("本地资料")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
                do {
                    let urls = try result.get()
                    var imported = 0
                    var failures: [String] = []
                    for url in urls {
                        do { try library.importFile(url); imported += 1 }
                        catch { failures.append(url.lastPathComponent + " · " + error.localizedDescription) }
                    }
                    if imported > 0 { toast.show("已导入 \(imported) 份 PDF") }
                    if !failures.isEmpty { issue = failures.joined(separator: "\n") }
                } catch {
                    if (error as NSError).code != NSUserCancelledError { issue = error.localizedDescription }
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
        .modifier(WebWorkspaceHost(model: web))
    }
}
