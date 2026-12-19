import SwiftUI
import UIKit
import PDFKit
import UniformTypeIdentifiers
import AICore
import LearningCore

struct AIAttachmentFile: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let text: String
    static let maximumTextBytes = 300_000
    static let types: [UTType] = [.pdf, .plainText, EnglishQuizImport.documentType,
                                 UTType(filenameExtension: "pptx") ?? .presentation]

    static func load(_ url: URL) throws -> Self {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, (values.fileSize ?? .max) <= ClassroomInbox.maximumFileBytes else {
            throw AIError.generation("请选择不超过 50 MB 的文件。")
        }
        let name = url.lastPathComponent
        let file = try ClassroomCaptureFile(url: url)
        let content: String
        switch file.kind {
        case .pdf:
            guard let pdf = PDFDocument(url: url), !pdf.isLocked, (1...100).contains(pdf.pageCount) else {
                throw AIError.generation("无法读取此 PDF。请检查密码，或分成每份最多 100 页的文件。")
            }
            var pages: [String] = []
            var bytes = 0
            for index in 0..<pdf.pageCount {
                try Task.checkCancellation()
                guard let page = pdf.page(at: index)?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !page.isEmpty else { continue }
                bytes += page.utf8.count
                guard bytes <= maximumTextBytes else { throw AIError.contextLimit }
                pages.append("[第 \(index + 1) 页]\n" + page)
            }
            guard !pages.isEmpty else { throw AIError.generation("这份 PDF 没有可提取的文字。请截取需要的页面，用「添加图片」发送。") }
            let missing = pdf.pageCount - pages.count
            let note = missing > 0 ? "以下只含能提取文字的 \(pages.count) 页，另有 \(missing) 页未提取到文字。\n\n" : ""
            content = note + pages.joined(separator: "\n\n")
        case .presentation:
            guard url.pathExtension.lowercased() == "pptx" else { throw AIError.generation("请将课件导出为 PPTX 或 PDF。") }
            let pages = try ClassroomPresentation(url: url).pages().filter { !$0.text.isEmpty }
            guard !pages.isEmpty else { throw AIError.generation("此课件没有可提取的文字。请用「添加图片」发送需要的幻灯片。") }
            content = pages.map { "[第 \($0.number) 张]\n" + $0.text }.joined(separator: "\n\n")
        case .text:
            guard (values.fileSize ?? .max) <= maximumTextBytes else { throw AIError.contextLimit }
            content = try String(contentsOf: url, encoding: .utf8)
        case .image:
            throw AIError.generation("请选择相册或拍照添加图片。")
        }
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AIError.generation("文件没有可发送的文字。")
        }
        guard content.utf8.count <= maximumTextBytes else { throw AIError.contextLimit }
        return Self(name: name, text: content)
    }
}

struct AIAttachmentDraft {
    static let fileLimit = 3
    var image: AIImage? {
        didSet { imageRevision &+= 1 }
    }
    private(set) var imageRevision = 0
    var files: [AIAttachmentFile] = []
    var loading = false
    var isEmpty: Bool { image == nil && files.isEmpty }

    func material(_ question: String, title: String, context: String = "", quote: String? = nil, chapter: AIMessage.Chapter? = nil) throws -> AIMaterial {
        guard files.reduce(0, { $0 + $1.text.utf8.count }) <= AIAttachmentFile.maximumTextBytes else {
            throw AIError.contextLimit
        }
        let names = (image == nil ? [] : ["图片"]) + files.map(\.name)
        let text = question.isEmpty ? (quote == nil ? "请帮我理解所附的资料。" : "请讲解这段内容。") : question
        let documents = files.map { ["文件名": $0.name, "提取文字": $0.text] }
        let encoded = documents.isEmpty ? "" : String(decoding: try JSONSerialization.data(withJSONObject: documents, options: [.sortedKeys]), as: UTF8.self)
        let excerpt = quote.map { "选中的引用原文\n" + $0 } ?? ""
        return AIMaterial(title: title, text: text,
                          document: [context, excerpt, encoded].filter { !$0.isEmpty }.joined(separator: "\n\n"), image: image,
                          source: chapter?.source, presentation: .init(quote: quote, attachments: names), chapter: chapter)
    }

    func message(_ question: String, quote: String? = nil) throws -> AIMessage {
        if isEmpty, quote == nil { return .init(role: .user, text: question) }
        let material = try material(question, title: "用户提供的材料", quote: quote)
        return try material.message()
    }
}

struct AIQuotePreview: View {
    @Binding var quote: String?
    @State private var preview = false

    var body: some View {
        if let quote {
            HStack(spacing: 8) {
                Button("查看引用选段", systemImage: "quote.bubble") { preview = true }
                    .buttonStyle(.plain).foregroundStyle(AppTheme.accentText)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                Spacer()
                Button("移除引用", systemImage: "xmark.circle") { self.quote = nil }
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .font(.caption)
            .padding(8)
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusControl, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: StudyAppearance.radiusControl, style: .continuous)
                    .strokeBorder(StudyAppearance.separator, lineWidth: 1)
            }
            .sheet(isPresented: $preview) {
                NavigationStack {
                    MarkdownContentView(markdown: quote)
                        .navigationTitle("引用选段")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("完成") { preview = false } }
                }
            }
        }
    }
}

struct AIAttachmentAddMenu: View {
    @Binding var draft: AIAttachmentDraft
    let disabled: Bool
    var buttonSymbol = "plus"
    @Binding var issue: String?
    @State private var picking = false
    @State private var media: AIImageSource?
    @State private var showingOptions = false

    var body: some View {
        Button {
            showingOptions = true
        } label: {
            Image(systemName: buttonSymbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.secondary)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("添加图片或文件")
        .disabled(disabled || draft.loading)
        .confirmationDialog("添加图片或文件", isPresented: $showingOptions, titleVisibility: .visible) {
            Button("选择图片", systemImage: "photo") { media = .library }
            Button("拍照", systemImage: "camera") { media = .camera }
            Button("添加文件", systemImage: "doc") { picking = true }
                .disabled(draft.files.count >= AIAttachmentDraft.fileLimit)
        }
        .sheet(item: $media) { value in
            AIPhotoFlow(source: value, purpose: .attachment) { image in
                draft.image = image
                issue = nil
                media = nil
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: AIAttachmentFile.types, allowsMultipleSelection: true) { result in
            Task {
                draft.loading = true
                issue = nil
                defer { draft.loading = false }
                do {
                    let urls = try result.get()
                    guard urls.count + draft.files.count <= AIAttachmentDraft.fileLimit else {
                        throw AIError.generation("每条消息最多添加 3 份文件。")
                    }
                    let files = try await BackgroundWork.run { try urls.map(AIAttachmentFile.load) }
                    guard (draft.files + files).reduce(0, { $0 + $1.text.utf8.count }) <= AIAttachmentFile.maximumTextBytes else {
                        throw AIError.contextLimit
                    }
                    draft.files += files
                } catch { issue = error.localizedDescription }
            }
        }
    }
}

struct AIAttachmentTray: View {
    @Binding var draft: AIAttachmentDraft
    let issue: String?
    let disabled: Bool
    @State private var zoom: ZoomableImageItem?

    var body: some View {
        Group {
            if !draft.isEmpty || draft.loading || issue != nil {
                VStack(alignment: .leading, spacing: 6) {
                    if !draft.isEmpty {
                        ScrollView(.horizontal) {
                            HStack {
                                if let image = draft.image {
                                    AIAttachmentImageTile(image: image, revision: draft.imageRevision, disabled: disabled,
                                                          open: { decoded in zoom = ZoomableImageItem(image: decoded, title: "已选图片") },
                                                          remove: { draft.image = nil })
                                }
                                ForEach(draft.files) { file in
                                    chip(file.name, icon: "doc") { draft.files.removeAll { $0.id == file.id } }
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                    }
                    if draft.loading { ProgressView("正在读取文件").font(.caption) }
                    if let issue { Text(issue).font(.caption).foregroundStyle(AppTheme.dangerText).textSelection(.enabled) }
                }
            }
        }
        .fullScreenCover(item: $zoom) { item in
            ZoomableImageViewer(image: item.image, title: item.title)
        }
    }

    private func chip(_ name: String, icon: String, remove: @escaping () -> Void) -> some View {
        Button(action: remove) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(name).lineLimit(1)
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .font(.caption)
            .padding(7)
            .background(AppTheme.surface, in: Capsule())
            .overlay {
                Capsule().strokeBorder(StudyAppearance.separator, lineWidth: 1)
            }
            .studyHitArea()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("移除" + name)
        .disabled(disabled)
    }
}

private struct AIAttachmentImageTile: View {
    let image: AIImage
    let revision: Int
    let disabled: Bool
    let open: (UIImage) -> Void
    let remove: () -> Void
    @State private var decoded: UIImage?

    var body: some View {
        HStack(spacing: 0) {
            Button {
                if let decoded { open(decoded) }
            } label: {
                Group {
                    if let decoded {
                        Image(uiImage: decoded).resizable().scaledToFill()
                    } else {
                        Image(systemName: "photo").font(.title3).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 56, height: 56)
                .background(Color.primary.opacity(0.04))
                .clipped()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看图片")
            .accessibilityHint("全屏放大查看")
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 56)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            .accessibilityLabel("移除图片")
        }
        .background(AppTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous)
                .strokeBorder(StudyAppearance.separator, lineWidth: 1)
        }
        .task(id: revision) {
            decoded = UIImage(data: image.data)
        }
    }
}

struct AIAttachmentPicker: ViewModifier {
    @Binding var draft: AIAttachmentDraft
    let disabled: Bool
    var buttonSymbol = "paperclip"
    @State private var issue: String?

    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            AIAttachmentTray(draft: $draft, issue: issue, disabled: disabled)
            HStack(alignment: .bottom, spacing: 6) {
                AIAttachmentAddMenu(draft: $draft, disabled: disabled, buttonSymbol: buttonSymbol, issue: $issue)
                content
            }
        }
    }
}
