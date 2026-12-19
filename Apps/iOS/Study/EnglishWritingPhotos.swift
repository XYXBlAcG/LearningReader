import SwiftUI
import AICore
import LearningCore

struct EnglishWritingPhotos: View {
    @ObservedObject var workspace: EnglishPaperWorkspace
    let attemptID: UUID
    let questionID: String
    @Binding var answer: String
    @EnvironmentObject private var ai: AIWorkspace
    @State private var imageSource: AIImageSource?
    @State private var reviewing: EnglishPhotoPage?
    @State private var pages: [EnglishPhotoPage] = []
    @State private var aiPage: EnglishPhotoPage?
    @State private var issue: String?
    @State private var replaceAnswer = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack { photoActions }
                VStack(alignment: .leading) { photoActions }
            }
            ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                HStack {
                    Button {
                        reviewing = page
                    } label: {
                        Label("第 \(index + 1) 页", systemImage: "doc.text.viewfinder")
                    }
                    .buttonStyle(.borderless)
                    .disabled(workspace.photoJobs.contains(page.id))
                    Spacer()
                    if workspace.photoJobs.contains(page.id) {
                        ProgressView().controlSize(.small)
                    } else if page.needsReview {
                        Button("AI 转写", systemImage: "sparkles") { aiPage = page }
                            .font(.caption)
                    }
                    Menu {
                        if index > 0 {
                            Button("前移一页", systemImage: "chevron.up") { move(from: index, to: index - 1) }
                        }
                        if index + 1 < pages.count {
                            Button("后移一页", systemImage: "chevron.down") { move(from: index, to: index + 1) }
                        }
                        if !page.needsReview {
                            Button("使用 AI 转写", systemImage: "sparkles") { aiPage = page }
                        }
                        Button("删除此页", systemImage: "trash", role: .destructive) { remove(page) }
                    } label: { Image(systemName: "ellipsis.circle").appMenuIcon().padding(8) }
                    .accessibilityLabel("第 \(index + 1) 页操作")
                    .disabled(workspace.photoJobs.contains(page.id))
                }
                if let issue = workspace.photoFailures[page.id] ?? page.issue {
                    Text(issue).font(.caption).foregroundStyle(.secondary)
                }
            }
            if !pages.isEmpty {
                Button("确认转写并填入作答") {
                    if answer.isEmpty { useTranscripts() }
                    else { replaceAnswer = true }
                }
                .buttonStyle(.bordered)
                .disabled(pages.contains { workspace.photoJobs.contains($0.id) || $0.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
            }
        }
        .sheet(item: $imageSource) { source in
            AIPhotoFlow(source: source, purpose: .english) { image in
                imageSource = nil
                add(image)
            }
        }
        .sheet(item: $reviewing) { page in
            EnglishTranscriptEditor(page: page) { updated in update(updated) }
        }
        .confirmationDialog("使用 AI 转写此页？", isPresented: Binding(get: { aiPage != nil }, set: { if !$0 { aiPage = nil } }), presenting: aiPage) { page in
            Button("发送图片并转写") { workspace.recognize(page, in: attemptID, with: ai) }
        } message: { _ in Text("此页图片将发送给你在知序中配置的图片模型。") }
        .confirmationDialog("替换当前作答？", isPresented: $replaceAnswer) {
            Button("用逐页转写替换", role: .destructive) { useTranscripts() }
        }
        .alert("英语照片", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(issue ?? "") }
        .task(id: questionID) { loadPages() }
        .onChange(of: workspace.photoJobs) { _, _ in loadPages() }
    }

    @ViewBuilder private var photoActions: some View {
        HStack(spacing: 8) {
            Button { imageSource = .camera } label: {
                Label("拍照", systemImage: "camera")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard))
            .overlay {
                RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard).strokeBorder(StudyAppearance.separator, lineWidth: 1)
            }
            Button { imageSource = .library } label: {
                Label("选照片", systemImage: "photo")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard))
            .overlay {
                RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard).strokeBorder(StudyAppearance.separator, lineWidth: 1)
            }
        }
    }

    private func loadPages() {
        do {
            pages = try (workspace.attempt(attemptID)?.pageIDs[questionID] ?? []).map { try workspace.page($0, in: attemptID) }
        } catch { issue = error.localizedDescription }
    }

    private func add(_ image: AIImage) {
        do {
            let id = try workspace.attach(image, to: questionID, attemptID: attemptID)
            let page = try workspace.page(id, in: attemptID)
            loadPages()
            workspace.recognize(page, in: attemptID)
        } catch { issue = error.localizedDescription }
    }

    private func update(_ page: EnglishPhotoPage) {
        do { try workspace.save(page, in: attemptID); loadPages() }
        catch { issue = error.localizedDescription }
    }

    private func move(from: Int, to: Int) {
        var ids = pages.map(\.id)
        ids.swapAt(from, to)
        do {
            try workspace.update(attemptID) { try $0.setPages(ids, for: questionID) }
            loadPages()
        } catch { issue = error.localizedDescription }
    }

    private func remove(_ page: EnglishPhotoPage) {
        do { try workspace.removePage(page.id, from: questionID, attemptID: attemptID); loadPages() }
        catch { loadPages(); issue = error.localizedDescription }
    }

    private func useTranscripts() {
        answer = pages.map(\.transcript).joined(separator: "\n\n")
    }
}

private struct EnglishTranscriptEditor: View {
    let page: EnglishPhotoPage
    let onSave: (EnglishPhotoPage) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if let image = UIImage(data: page.image.data) {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(maxHeight: 360)
                        .accessibilityLabel("纸笔作答原图")
                }
                TextEditor(text: $text)
                    .frame(minHeight: 120)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityLabel("本页转写")
            }
            .padding()
            .navigationTitle("校对转写")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        var updated = page
                        updated.transcript = text
                        updated.needsReview = false
                        updated.issue = nil
                        onSave(updated)
                        dismiss()
                    }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { text = page.transcript }
        }
        .interactiveDismissDisabled()
        .presentationDragIndicator(.hidden)
    }
}
