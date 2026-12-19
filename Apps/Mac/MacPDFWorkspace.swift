import Foundation
import AppKit
import PDFKit
import Combine
import CryptoKit
import UniformTypeIdentifiers
import AICore
import LearningCore

struct MacPDFDraftSelection: Equatable {
    var pageIndex: Int
    var rect: StandalonePDFRect
    var quote: String?
    var thumbnail: Data?
}

struct MacPDFNavigationRequest: Equatable {
    let id: UUID
    var pageIndex: Int
    var rect: StandalonePDFRect?
    var recordID: UUID?

    init(pageIndex: Int, rect: StandalonePDFRect? = nil, recordID: UUID? = nil) {
        self.id = UUID()
        self.pageIndex = pageIndex
        self.rect = rect
        self.recordID = recordID
    }
}

struct MacPDFTextSelection: Equatable {
    var segments: [StandalonePDFTextSegment]
    var context: String
    var pageIndex: Int

    var text: String {
        segments.map(\.quote).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var anchor: String { "page=\(pageIndex + 1)" }

    var preview: String {
        let compact = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return compact.count > 72 ? String(compact.prefix(72)) + "…" : compact
    }

    var aiText: String {
        let value = text
        return value.count > 4_000 ? String(value.prefix(4_000)) + "…" : value
    }
}

struct MacPDFAnnotationEditorRequest: Identifiable, Equatable {
    var annotation: StandalonePDFTextAnnotation
    let isNew: Bool
    var id: UUID { annotation.id }
}

enum MacPDFPanelTab: String, CaseIterable, Identifiable {
    case ai, records, annotations, outline

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ai: return "AI 问答"
        case .records: return "提问记录"
        case .annotations: return "标注"
        case .outline: return "大纲"
        }
    }
}

struct MacPDFToast: Identifiable, Equatable {
    let id = UUID()
    let message: String
    var allowsUndo = false
}

struct MacPDFOverlaySnapshot: Equatable {
    struct Record: Equatable {
        let id: UUID
        let pageIndex: Int
        let rect: StandalonePDFRect
        let createdAt: Date
    }

    var records: [Record] = []
    var selectedRecordID: UUID?
    var textAnnotations: [StandalonePDFTextAnnotation] = []
    var selectedAnnotationID: UUID?
    var draft: MacPDFDraftSelection?
    var panelTab: MacPDFPanelTab = .ai
}

@MainActor
final class MacPDFWorkspace: ObservableObject {
    static let fallbackDraftSuggestions = ["解释这段内容", "这一步为什么成立？", "帮我总结要点"]
    static let fallbackRecordSuggestions = ["能举个具体例子吗？", "这一步的依据是什么？", "帮我概括成一句话"]
    static let fallbackPageSuggestions = ["解释这个公式", "这一步为什么成立？", "总结这一页"]
    static let pageSuggestionsAutoRefreshKey = "pdfPageSuggestionsAutoRefresh"
    static let annotationStyleKey = "macPDFAnnotationStyle"
    static let annotationColorKey = "macPDFAnnotationColor"
    static let annotationPalette = ["#FFE08A", "#7FA8E8", "#B8F0C8", "#BFD9FF", "#FFC9C9", "#DCCBFF", "#F7C59F"]

    let ai: MacAIService
    private let repository: StandalonePDFRepository

    @Published private(set) var library = StandalonePDFLibrary()
    @Published private(set) var document: PDFDocument?
    private(set) var documentFileID: UUID?
    @Published var panelTab: MacPDFPanelTab = .ai
    @Published private(set) var captureMode = false
    @Published private(set) var annotationMode = false
    @Published private(set) var annotationStyle: StandalonePDFAnnotationStyle = .highlight
    @Published private(set) var annotationColor = StandalonePDFAnnotationStyle.highlight.defaultColor
    @Published private(set) var draft: MacPDFDraftSelection?
    @Published private(set) var selectedRecordID: UUID?
    @Published private(set) var textSelection: MacPDFTextSelection?
    @Published private(set) var selectedAnnotationID: UUID?
    @Published var annotationEditor: MacPDFAnnotationEditorRequest?
    @Published private(set) var selectionAIActive = false
    @Published private(set) var navigationRequest: MacPDFNavigationRequest?
    @Published private(set) var currentPageIndex = 0
    @Published var questionText = ""
    @Published private(set) var isAnswering = false
    @Published var answerError: String?
    @Published private(set) var outlineLoading = false
    @Published private(set) var outlineProgress: String?
    @Published var outlineError: String?
    @Published private(set) var predictingRecordIDs: Set<UUID> = []
    @Published private(set) var predictingPageIndex: Int?
    @Published private(set) var draftSuggestions: [String] = []
    @Published private(set) var toast: MacPDFToast?
    @Published var openError: String?

    private var scopedURL: URL?
    private var answerTask: Task<Void, Never>?
    private var activeAnswer: ActiveAnswer?
    private var outlineTask: Task<Void, Never>?
    private var outlineToken = UUID()
    private var pageSuggestionTask: Task<Void, Never>?
    private var draftSuggestionTask: Task<Void, Never>?
    private var draftGeneration = UUID()
    private var draftSuggestionCache: [String: [String]] = [:]
    private var recordSuggestionTasks: [UUID: Task<Void, Never>] = [:]
    private var recordSuggestionTokens: [UUID: UUID] = [:]
    private var pendingCaptureQuestion: String?
    private var toastTask: Task<Void, Never>?
    private var scaleSaveTask: Task<Void, Never>?
    private var pendingScale: Double?
    private enum DeletedMarkup {
        case record(StandalonePDFRecord, index: Int)
        case annotation(StandalonePDFTextAnnotation, index: Int)
    }
    private var lastDeletion: DeletedMarkup?

    private struct ActiveAnswer {
        let fileID: UUID
        let recordID: UUID
        let turnID: UUID
        let generation: UUID
    }

    init(ai: MacAIService, repository: StandalonePDFRepository = StandalonePDFRepository()) {
        self.ai = ai
        self.repository = repository
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: Self.annotationStyleKey),
           let saved = StandalonePDFAnnotationStyle(rawValue: raw) {
            annotationStyle = saved
        }
        annotationColor = defaults.string(forKey: Self.annotationColorKey) ?? annotationStyle.defaultColor
        do { library = try repository.load() }
        catch { openError = "无法读取 PDF 记录：" + error.localizedDescription }
    }

    var pageSuggestionsAutoRefresh: Bool {
        UserDefaults.standard.object(forKey: Self.pageSuggestionsAutoRefreshKey) as? Bool ?? true
    }

    var canUndoDeletion: Bool { toast?.allowsUndo == true && lastDeletion != nil }

    func setAnnotationStyle(_ style: StandalonePDFAnnotationStyle) {
        guard annotationStyle != style else { return }
        let previous = annotationStyle
        annotationStyle = style
        if annotationColor.uppercased() == previous.defaultColor.uppercased() {
            annotationColor = style.defaultColor
        }
        persistAnnotationPreference()
    }

    func setAnnotationColor(_ hex: String) {
        guard annotationColor.uppercased() != hex.uppercased() else { return }
        annotationColor = hex
        persistAnnotationPreference()
    }

    private func persistAnnotationPreference() {
        let defaults = UserDefaults.standard
        defaults.set(annotationStyle.rawValue, forKey: Self.annotationStyleKey)
        defaults.set(annotationColor, forKey: Self.annotationColorKey)
    }

    // MARK: - Derived state

    var file: StandalonePDFFile? { library.selectedFile }
    var activeFileID: UUID? { library.selectedFileID }
    var pageCount: Int { document?.pageCount ?? file?.pageCount ?? 0 }
    var currentPageNumber: Int { min(max(currentPageIndex + 1, 1), max(pageCount, 1)) }

    var selectedRecord: StandalonePDFRecord? {
        guard let id = selectedRecordID else { return nil }
        return file?.records.first { $0.id == id }
    }

    var selectedAnnotation: StandalonePDFTextAnnotation? {
        guard let id = selectedAnnotationID else { return nil }
        return file?.textAnnotations.first { $0.id == id }
    }

    var hasImageProfile: Bool { ai.settings.profile(forImage: true) != nil }
    var hasTextProfile: Bool { ai.settings.profile(forImage: false) != nil }
    var hasSuggestionProfile: Bool { ai.settings.suggestionProfile() != nil }

    var overlaySnapshot: MacPDFOverlaySnapshot {
        let items = (file?.records ?? []).map {
            MacPDFOverlaySnapshot.Record(id: $0.id, pageIndex: $0.pageIndex, rect: $0.rect, createdAt: $0.createdAt)
        }
        return MacPDFOverlaySnapshot(records: items, selectedRecordID: selectedRecordID,
                                     textAnnotations: file?.textAnnotations ?? [],
                                     selectedAnnotationID: selectedAnnotationID,
                                     draft: draft, panelTab: panelTab)
    }

    var visibleDraftSuggestions: [String] {
        let items = draftSuggestions.isEmpty ? Self.fallbackDraftSuggestions : draftSuggestions
        return Array(items.prefix(3))
    }

    func suggestions(for record: StandalonePDFRecord) -> [String] {
        let items = record.suggestions.isEmpty ? Self.fallbackRecordSuggestions : record.suggestions
        return Array(items.prefix(3))
    }

    var visiblePageSuggestions: [String] {
        guard let file, file.records.isEmpty,
              let cache = file.pageSuggestions[String(currentPageIndex)],
              !cache.items.isEmpty else { return Self.fallbackPageSuggestions }
        return Array(cache.items.prefix(3))
    }

    var isPredictingSelectedRecord: Bool {
        guard let id = selectedRecordID else { return false }
        return predictingRecordIDs.contains(id)
    }

    var activeOutlineItemID: UUID? {
        guard let items = file?.outline?.items, !items.isEmpty else { return nil }
        return items.last(where: { $0.pageIndex <= currentPageIndex })?.id ?? items.first?.id
    }

    var panelContext: String {
        guard file != nil else {
            switch panelTab {
            case .records: return "还没有提问记录"
            case .annotations: return "还没有打开 PDF"
            case .outline: return "文档大纲"
            case .ai: return "还没有打开 PDF"
            }
        }
        switch panelTab {
        case .ai:
            if draft != nil { return "第 \(currentPageNumber) 页 · 已框选，准备提问" }
            if let record = selectedRecord { return "第 \(record.pageIndex + 1) 页 · 已关联截图区域" }
            return "第 \(currentPageNumber) 页 · 可框选任意区域提问"
        case .records:
            let count = file?.records.count ?? 0
            return count > 0 ? "\(count) 处提问 · 点按跳回原文" : "还没有提问记录"
        case .annotations:
            if let selected = selectedAnnotation {
                return "第 \(selected.firstPageIndex + 1) 页 · \(selected.style.title)"
            }
            let count = file?.textAnnotations.count ?? 0
            return count > 0 ? "\(count) 处标注 · 点按跳回原文" : "选中文字可高亮、下划线或写笔记"
        case .outline:
            guard let file else { return "文档大纲" }
            if let outline = file.outline, let first = outline.items.first {
                let active = outline.items.last(where: { $0.pageIndex <= currentPageIndex }) ?? first
                return "\(pageCount) 页 · \(active.title)"
            }
            return "\(pageCount) 页 · AI 大纲"
        }
    }

    // MARK: - Toast / time helpers

    func showToast(_ message: String, allowsUndo: Bool = false) {
        let item = MacPDFToast(message: message, allowsUndo: allowsUndo)
        toast = item
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(allowsUndo ? 6000 : 2400))
            guard !Task.isCancelled else { return }
            if self?.toast?.id == item.id {
                self?.toast = nil
                if allowsUndo { self?.lastDeletion = nil }
            }
        }
    }

    static func relativeTime(_ date: Date, now: Date = Date()) -> String {
        let interval = max(0, now.timeIntervalSince(date))
        if interval < 60 { return "刚刚" }
        if interval < 3600 { return "\(Int(interval / 60)) 分钟前" }
        if Calendar.current.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(.dateTime.month().day().hour().minute())
    }

    static func shortTime(_ date: Date, now: Date = Date()) -> String {
        let interval = max(0, now.timeIntervalSince(date))
        if interval < 60 { return "刚刚" }
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// 把 Markdown 回答压成单行纯文本摘要，供提问记录列表预览。
    static func plainPreview(_ raw: String, limit: Int = 140) -> String {
        var text = raw
        text = text.replacingOccurrences(of: #"```[A-Za-z0-9_-]*"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "`", with: "")
        text = text.replacingOccurrences(of: #"(?m)^\s{0,3}#{1,6}\s*"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?m)^\s*[-*+]\s+"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?m)^\s*\d+[.)、]\s+"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\*\*|__|~~"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "$$", with: " ")
        text = text.replacingOccurrences(of: "$", with: "")
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.count <= limit ? text : String(text.prefix(limit)) + "…"
    }

    // MARK: - Opening files

    func choosePDF() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.message = "选择一份本地 PDF。知序只记住文件位置和阅读进度，不会复制或改动原文件。"
        panel.prompt = "打开"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url: url)
    }

    func open(url: URL) {
        takeScopedAccess(to: url)
        guard let doc = PDFDocument(url: url) else {
            releaseScopedAccess()
            openError = "无法打开这份 PDF，文件可能已损坏或受密码保护。"
            return
        }
        guard let bookmark = Self.bookmarkData(for: url) else {
            releaseScopedAccess()
            openError = "无法记住这份 PDF 的位置，请确认文件可读后再试。"
            return
        }
        let path = url.path
        let title = url.deletingPathExtension().lastPathComponent
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) }
        let existing = library.files.first { $0.sourcePath == path }
        var file = existing ?? StandalonePDFFile(bookmark: bookmark, sourcePath: path, title: title,
                                                 pageCount: doc.pageCount, fileSize: size)
        if existing != nil {
            if file.pageCount != doc.pageCount || (size != nil && file.fileSize != size) {
                file.pageSuggestions = [:]
                file.outline = nil
            }
            file.bookmark = bookmark
            file.title = title
            file.pageCount = doc.pageCount
            if let size { file.fileSize = size }
            file.openedAt = Date()
            file.lastPageIndex = min(max(file.lastPageIndex, 0), max(doc.pageCount - 1, 0))
        }
        cancelTransientWork()
        var next = library
        next.upsert(file)
        library = next
        openError = nil
        document = doc
        documentFileID = file.id
        resetTransientState(page: file.lastPageIndex)
        navigationRequest = MacPDFNavigationRequest(pageIndex: file.lastPageIndex)
        saveLibrary()
        showToast("已打开「\(file.displayName)」")
        schedulePageSuggestionsIfNeeded()
    }

    func restoreLastFileIfNeeded() {
        guard document == nil else { return }
        if let selected = library.selectedFile {
            activate(fileID: selected.id)
        } else if let first = library.files.first {
            activate(fileID: first.id)
        }
    }

    func activate(fileID: UUID) {
        if documentFileID == fileID, document != nil { return }
        guard let stored = library.files.first(where: { $0.id == fileID }) else { return }
        guard let resolved = resolve(stored) else {
            openError = "找不到「\(stored.displayName)」，原文件可能已被移动或删除。"
            return
        }
        takeScopedAccess(to: resolved.url)
        guard let doc = PDFDocument(url: resolved.url) else {
            releaseScopedAccess()
            openError = "无法打开「\(stored.displayName)」，文件可能已损坏或受密码保护。"
            return
        }
        cancelTransientWork()
        var updated = stored
        updated.openedAt = Date()
        if updated.pageCount != doc.pageCount {
            updated.pageSuggestions = [:]
            updated.outline = nil
        }
        updated.pageCount = doc.pageCount
        updated.lastPageIndex = min(max(updated.lastPageIndex, 0), max(doc.pageCount - 1, 0))
        if resolved.stale || updated.sourcePath != resolved.url.path {
            if let bookmark = Self.bookmarkData(for: resolved.url) { updated.bookmark = bookmark }
            updated.sourcePath = resolved.url.path
        }
        var next = library
        next.upsert(updated)
        library = next
        openError = nil
        document = doc
        documentFileID = updated.id
        resetTransientState(page: updated.lastPageIndex)
        navigationRequest = MacPDFNavigationRequest(pageIndex: updated.lastPageIndex)
        saveLibrary()
        schedulePageSuggestionsIfNeeded()
    }

    func deactivate() {
        cancelTransientWork()
        flushScaleSave()
        saveLibrary()
        releaseScopedAccess()
        document = nil
        documentFileID = nil
        navigationRequest = nil
        captureMode = false
        annotationMode = false
        pendingCaptureQuestion = nil
        draft = nil
        draftSuggestions = []
        selectedRecordID = nil
        textSelection = nil
        selectedAnnotationID = nil
        annotationEditor = nil
        selectionAIActive = false
        questionText = ""
        isAnswering = false
        answerError = nil
        outlineLoading = false
        outlineProgress = nil
        outlineError = nil
        pageSuggestionTask?.cancel()
        predictingPageIndex = nil
        toast = nil
        lastDeletion = nil
        openError = nil
    }

    func removeRecent(_ fileID: UUID) {
        let wasActive = documentFileID == fileID
        if wasActive {
            cancelTransientWork()
            flushScaleSave()
            releaseScopedAccess()
            document = nil
            documentFileID = nil
            navigationRequest = nil
            captureMode = false
            annotationMode = false
            draft = nil
            draftSuggestions = []
            selectedRecordID = nil
            textSelection = nil
            selectedAnnotationID = nil
            annotationEditor = nil
            selectionAIActive = false
            questionText = ""
            isAnswering = false
            answerError = nil
            outlineLoading = false
            outlineProgress = nil
            outlineError = nil
            pageSuggestionTask?.cancel()
            predictingPageIndex = nil
            lastDeletion = nil
        }
        var next = library
        next.remove(fileID)
        library = next
        saveLibrary()
        showToast("已从最近打开移除，不会删除原 PDF")
        if wasActive, let selected = next.selectedFile {
            activate(fileID: selected.id)
        }
    }

    private func resetTransientState(page: Int) {
        currentPageIndex = min(max(page, 0), max(pageCount - 1, 0))
        panelTab = .ai
        captureMode = false
        annotationMode = false
        pendingCaptureQuestion = nil
        draft = nil
        draftSuggestions = []
        draftGeneration = UUID()
        selectedRecordID = nil
        textSelection = nil
        selectedAnnotationID = nil
        annotationEditor = nil
        selectionAIActive = false
        questionText = ""
        isAnswering = false
        answerError = nil
        outlineLoading = false
        outlineProgress = nil
        outlineError = nil
        predictingPageIndex = nil
        predictingRecordIDs = []
        draftSuggestionCache.removeAll()
        recordSuggestionTokens.removeAll()
        toast = nil
    }

    private func cancelTransientWork() {
        answerTask?.cancel(); answerTask = nil; activeAnswer = nil
        outlineTask?.cancel(); outlineTask = nil; outlineToken = UUID()
        pageSuggestionTask?.cancel(); pageSuggestionTask = nil
        draftSuggestionTask?.cancel(); draftSuggestionTask = nil; draftGeneration = UUID()
        for task in recordSuggestionTasks.values { task.cancel() }
        recordSuggestionTasks.removeAll()
        recordSuggestionTokens.removeAll()
        predictingRecordIDs = []
        predictingPageIndex = nil
        draftSuggestions = []
    }

    private func takeScopedAccess(to url: URL) {
        releaseScopedAccess()
        if url.startAccessingSecurityScopedResource() { scopedURL = url }
    }

    private func releaseScopedAccess() {
        scopedURL?.stopAccessingSecurityScopedResource()
        scopedURL = nil
    }

    private static func bookmarkData(for url: URL) -> Data? {
        if let data = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil,
                                            relativeTo: nil) { return data }
        return try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private func resolve(_ file: StandalonePDFFile) -> (url: URL, stale: Bool)? {
        for options: URL.BookmarkResolutionOptions in [[.withSecurityScope], []] {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: file.bookmark, options: options, relativeTo: nil,
                                  bookmarkDataIsStale: &stale),
               FileManager.default.fileExists(atPath: url.path) {
                return (url, stale)
            }
        }
        let fallback = URL(fileURLWithPath: file.sourcePath)
        if FileManager.default.fileExists(atPath: fallback.path) { return (fallback, true) }
        return nil
    }

    // MARK: - Persistence

    private func saveLibrary() {
        do {
            try repository.save(library)
            if openError != nil { openError = nil }
        } catch {
            openError = "无法保存 PDF 记录：" + error.localizedDescription
        }
    }

    func pageDidChange(_ index: Int) {
        guard document != nil, let file else { return }
        let clamped = min(max(index, 0), max(pageCount - 1, 0))
        let changed = clamped != currentPageIndex
        if changed {
            currentPageIndex = clamped
            if let draft, draft.pageIndex != clamped { clearDraft() }
        }
        if let fi = library.files.firstIndex(where: { $0.id == file.id }),
           library.files[fi].lastPageIndex != clamped {
            var next = library
            next.files[fi].lastPageIndex = clamped
            library = next
            saveLibrary()
        }
        if changed { schedulePageSuggestionsIfNeeded() }
    }

    func scaleDidChange(_ scale: Double) {
        guard document != nil, let file else { return }
        guard scale.isFinite, scale > 0.05, scale < 20 else { return }
        pendingScale = scale
        let fileID = file.id
        scaleSaveTask?.cancel()
        scaleSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self, !Task.isCancelled else { return }
            self.persistPendingScale(fileID: fileID)
        }
    }

    private func persistPendingScale(fileID: UUID) {
        guard let scale = pendingScale else { return }
        pendingScale = nil
        guard let fi = library.files.firstIndex(where: { $0.id == fileID }) else { return }
        if let old = library.files[fi].lastScale, abs(old - scale) < 0.0001 { return }
        var next = library
        next.files[fi].lastScale = scale
        library = next
        saveLibrary()
    }

    func flushScaleSave() {
        scaleSaveTask?.cancel()
        scaleSaveTask = nil
        let activeID = documentFileID
        guard let scale = pendingScale else { return }
        pendingScale = nil
        guard let activeID, let fi = library.files.firstIndex(where: { $0.id == activeID }) else { return }
        if let old = library.files[fi].lastScale, abs(old - scale) < 0.0001 { return }
        var next = library
        next.files[fi].lastScale = scale
        library = next
        saveLibrary()
    }

    func flushPendingSave() {
        flushScaleSave()
        saveLibrary()
    }

    private func setCurrentPage(_ index: Int) {
        let clamped = min(max(index, 0), max(pageCount - 1, 0))
        currentPageIndex = clamped
        guard let file, let fi = library.files.firstIndex(where: { $0.id == file.id }) else { return }
        if library.files[fi].lastPageIndex != clamped {
            var next = library
            next.files[fi].lastPageIndex = clamped
            library = next
            saveLibrary()
        }
    }

    // MARK: - Page / record navigation

    func goToPage(_ index: Int) {
        guard document != nil else { return }
        let clamped = min(max(index, 0), max(pageCount - 1, 0))
        if captureMode { captureMode = false; pendingCaptureQuestion = nil }
        clearDraft()
        selectedRecordID = nil
        textSelection = nil
        selectedAnnotationID = nil
        answerError = nil
        setCurrentPage(clamped)
        navigationRequest = MacPDFNavigationRequest(pageIndex: clamped)
        schedulePageSuggestionsIfNeeded()
    }

    func activateRecord(_ id: UUID, openAI: Bool = false, withToast: Bool = true) {
        guard document != nil, let file,
              let record = file.records.first(where: { $0.id == id }) else { return }
        if captureMode { captureMode = false; pendingCaptureQuestion = nil }
        clearDraft()
        selectedRecordID = record.id
        textSelection = nil
        selectedAnnotationID = nil
        selectionAIActive = false
        answerError = nil
        if openAI { panelTab = .ai }
        let clamped = min(max(record.pageIndex, 0), max(pageCount - 1, 0))
        setCurrentPage(clamped)
        navigationRequest = MacPDFNavigationRequest(pageIndex: clamped, rect: record.rect, recordID: record.id)
        if withToast {
            showToast("已定位到第 \(clamped + 1) 页 · \(Self.relativeTime(record.createdAt)) 的提问")
        } else if openAI {
            showToast("已打开第 \(clamped + 1) 页的提问")
        }
    }

    func openSelectedRecordInAI() {
        guard selectedRecord != nil else { return }
        selectionAIActive = false
        panelTab = .ai
    }

    // MARK: - Text selection & annotations

    func setTextSelection(_ selection: MacPDFTextSelection?) {
        guard document != nil, !captureMode else { return }
        let normalized = selection.flatMap { $0.text.isEmpty || $0.segments.isEmpty ? nil : $0 }
        guard textSelection != normalized else { return }
        textSelection = normalized
        if normalized != nil { selectedAnnotationID = nil }
    }

    func clearTextSelection() {
        guard textSelection != nil else { return }
        textSelection = nil
    }

    @discardableResult
    func addTextAnnotation(style: StandalonePDFAnnotationStyle) -> UUID? {
        guard let selection = textSelection, !selection.text.isEmpty else { return nil }
        return insertTextAnnotation(segments: selection.segments, style: style, color: style.defaultColor)
    }

    @discardableResult
    private func insertTextAnnotation(segments: [StandalonePDFTextSegment],
                                      style: StandalonePDFAnnotationStyle,
                                      color: String) -> UUID? {
        guard !segments.isEmpty, let file,
              let fi = library.files.firstIndex(where: { $0.id == file.id }) else { return nil }
        let annotation = StandalonePDFTextAnnotation(segments: segments, style: style, color: color)
        var next = library
        next.files[fi].textAnnotations.insert(annotation, at: 0)
        library = next
        selectedAnnotationID = annotation.id
        textSelection = nil
        saveLibrary()
        showToast(style == .highlight ? "已添加高亮" : "已添加下划线")
        return annotation.id
    }

    func startAnnotationMode() {
        guard document != nil else { return }
        guard !annotationMode else { return }
        if captureMode { captureMode = false; pendingCaptureQuestion = nil }
        textSelection = nil
        selectedAnnotationID = nil
        selectionAIActive = false
        annotationMode = true
        showToast("已进入标注模式：拖选文字即可\(annotationStyle.title)，按 Esc 退出")
    }

    func toggleAnnotationMode() {
        if annotationMode { stopAnnotationMode() } else { startAnnotationMode() }
    }

    func stopAnnotationMode(silent: Bool = false) {
        guard annotationMode else { return }
        annotationMode = false
        if !silent { showToast("已退出标注模式") }
    }

    @discardableResult
    func applyAnnotationSelection(_ selection: MacPDFTextSelection) -> UUID? {
        guard annotationMode, !captureMode, document != nil,
              !selection.text.isEmpty, !selection.segments.isEmpty else { return nil }
        return insertTextAnnotation(segments: selection.segments, style: annotationStyle, color: annotationColor)
    }

    @discardableResult
    func annotateCurrentSelection() -> UUID? {
        guard annotationMode, !captureMode, document != nil,
              let selection = textSelection, !selection.text.isEmpty, !selection.segments.isEmpty else { return nil }
        return insertTextAnnotation(segments: selection.segments, style: annotationStyle, color: annotationColor)
    }

    func beginAnnotationEditorForSelection() {
        guard let selection = textSelection, !selection.text.isEmpty else { return }
        let annotation = StandalonePDFTextAnnotation(segments: selection.segments, style: .highlight, note: "")
        annotationEditor = MacPDFAnnotationEditorRequest(annotation: annotation, isNew: true)
    }

    func editTextAnnotation(_ id: UUID) {
        guard let annotation = file?.textAnnotations.first(where: { $0.id == id }) else { return }
        annotationEditor = MacPDFAnnotationEditorRequest(annotation: annotation, isNew: false)
    }

    func saveTextAnnotation(_ annotation: StandalonePDFTextAnnotation, isNew: Bool) {
        guard let file, let fi = library.files.firstIndex(where: { $0.id == file.id }) else { return }
        let now = Date()
        var stored = annotation
        stored.note = annotation.note.trimmingCharacters(in: .whitespacesAndNewlines)
        stored.updatedAt = now
        var next = library
        if isNew {
            stored.createdAt = now
            next.files[fi].textAnnotations.insert(stored, at: 0)
        } else if let index = next.files[fi].textAnnotations.firstIndex(where: { $0.id == stored.id }) {
            stored.createdAt = next.files[fi].textAnnotations[index].createdAt
            next.files[fi].textAnnotations[index] = stored
        } else {
            return
        }
        library = next
        annotationEditor = nil
        selectedAnnotationID = stored.id
        panelTab = .annotations
        if textSelection != nil { textSelection = nil }
        saveLibrary()
        showToast(isNew ? "已保存标注" : "已更新标注")
    }

    func deleteTextAnnotation(_ id: UUID) {
        guard let file, let fi = library.files.firstIndex(where: { $0.id == file.id }),
              let index = library.files[fi].textAnnotations.firstIndex(where: { $0.id == id }) else { return }
        var next = library
        let removed = next.files[fi].textAnnotations.remove(at: index)
        library = next
        lastDeletion = .annotation(removed, index: index)
        if selectedAnnotationID == id { selectedAnnotationID = nil }
        if annotationEditor?.id == id { annotationEditor = nil }
        saveLibrary()
        showToast("已删除标注", allowsUndo: true)
    }

    func activateAnnotation(_ id: UUID) {
        guard document != nil, let file,
              let annotation = file.textAnnotations.first(where: { $0.id == id }) else { return }
        if captureMode { captureMode = false; pendingCaptureQuestion = nil }
        clearDraft()
        selectedRecordID = nil
        textSelection = nil
        selectionAIActive = false
        selectedAnnotationID = annotation.id
        answerError = nil
        let clamped = min(max(annotation.firstPageIndex, 0), max(pageCount - 1, 0))
        setCurrentPage(clamped)
        navigationRequest = MacPDFNavigationRequest(pageIndex: clamped)
        showToast("已定位到第 \(clamped + 1) 页的\(annotation.style.title)")
    }

    func showSelectionAI() {
        selectionAIActive = true
    }

    func closeSelectionAI() {
        selectionAIActive = false
    }

    func deleteRecord(_ id: UUID) {
        guard let file else { return }
        if activeAnswer?.recordID == id { stopAnswering() }
        guard let fi = library.files.firstIndex(where: { $0.id == file.id }),
              let ri = library.files[fi].records.firstIndex(where: { $0.id == id }) else { return }
        var next = library
        let removed = next.files[fi].records.remove(at: ri)
        library = next
        lastDeletion = .record(removed, index: ri)
        recordSuggestionTasks[id]?.cancel()
        recordSuggestionTasks[id] = nil
        recordSuggestionTokens[id] = nil
        predictingRecordIDs.remove(id)
        if selectedRecordID == id { selectedRecordID = nil }
        saveLibrary()
        showToast("已删除提问记录", allowsUndo: true)
        schedulePageSuggestionsIfNeeded()
    }

    func undoDeletion() {
        guard let toast, toast.allowsUndo, let deletion = lastDeletion,
              let file, let fi = library.files.firstIndex(where: { $0.id == file.id }) else { return }
        lastDeletion = nil
        var next = library
        let message: String
        switch deletion {
        case .record(let record, let index):
            let safeIndex = min(max(index, 0), next.files[fi].records.count)
            next.files[fi].records.insert(record, at: safeIndex)
            selectedRecordID = record.id
            message = "已恢复提问记录"
        case .annotation(let annotation, let index):
            let safeIndex = min(max(index, 0), next.files[fi].textAnnotations.count)
            next.files[fi].textAnnotations.insert(annotation, at: safeIndex)
            selectedAnnotationID = annotation.id
            message = "已恢复标注"
        }
        library = next
        showToast(message)
        schedulePageSuggestionsIfNeeded()
    }

    // MARK: - Capture

    func startCapture(prefillQuestion: String? = nil) {
        guard document != nil else { return }
        guard !captureMode else { return }
        if annotationMode { stopAnnotationMode(silent: true) }
        captureMode = true
        pendingCaptureQuestion = prefillQuestion
        textSelection = nil
        selectedAnnotationID = nil
        selectionAIActive = false
        answerError = nil
    }

    func startCapture(withQuestion question: String) {
        guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            startCapture()
            return
        }
        if captureMode { captureMode = false; pendingCaptureQuestion = nil }
        startCapture(prefillQuestion: question)
    }

    func toggleCapture() {
        if captureMode {
            cancelCapture()
            showToast("已取消框选")
        } else {
            startCapture()
        }
    }

    func cancelCapture() {
        guard captureMode else { return }
        captureMode = false
        pendingCaptureQuestion = nil
    }

    func reportTooSmallSelection() {
        guard captureMode else { return }
        showToast("拖出一个稍大的区域来框选截图")
    }

    func completeCapture(pageIndex: Int, rect: StandalonePDFRect, quote: String?, thumbnail: Data?) {
        guard document != nil, let file else {
            captureMode = false
            pendingCaptureQuestion = nil
            return
        }
        captureMode = false
        let prefill = pendingCaptureQuestion
        pendingCaptureQuestion = nil
        let clampedPage = min(max(pageIndex, 0), max(pageCount - 1, 0))
        let clampedRect = rect.clamped
        guard !clampedRect.isEmpty else { return }
        let thumb = thumbnail ?? renderThumbnail(pageIndex: clampedPage, rect: clampedRect)
        clearDraft()
        selectedRecordID = nil
        textSelection = nil
        selectedAnnotationID = nil
        selectionAIActive = false
        answerError = nil
        if let prefill { questionText = prefill }
        draft = MacPDFDraftSelection(pageIndex: clampedPage, rect: clampedRect, quote: quote, thumbnail: thumb)
        draftGeneration = UUID()
        panelTab = .ai
        if currentPageIndex != clampedPage { setCurrentPage(clampedPage) }
        _ = file
        pageSuggestionTask?.cancel()
        predictingPageIndex = nil
        showToast("已框选第 \(clampedPage + 1) 页，输入问题即可提问")
        scheduleDraftSuggestionsIfNeeded()
    }

    func clearDraft() {
        if draft == nil, draftSuggestions.isEmpty { answerError = nil; return }
        draft = nil
        draftSuggestions = []
        draftGeneration = UUID()
        draftSuggestionTask?.cancel()
        draftSuggestionTask = nil
        answerError = nil
    }

    // MARK: - Asking

    @discardableResult
    func submitQuestion() -> Bool {
        let text = questionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isAnswering else { return false }
        if let draft { return submitDraft(draft, question: text) }
        if let record = selectedRecord { return submitFollowUp(record, question: text) }
        startCapture()
        return false
    }

    /// 输入框获得焦点时，直接发送一条猜你想问。
    @discardableResult
    func sendSuggestedQuestion(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isAnswering else { return false }
        if draft != nil {
            questionText = trimmed
            return submitQuestion()
        }
        if let record = selectedRecord {
            return submitFollowUp(record, question: trimmed)
        }
        startCapture(withQuestion: trimmed)
        return false
    }

    private func submitDraft(_ selection: MacPDFDraftSelection, question: String) -> Bool {
        guard document != nil, let file else { return false }
        guard hasImageProfile else {
            answerError = "需要先在设置中添加支持图片的 AI 服务，才能发送 PDF 截图。"
            return false
        }
        guard let crop = renderCrop(pageIndex: selection.pageIndex, rect: selection.rect) else {
            answerError = "无法截取所选区域，请重新框选。"
            return false
        }
        guard let fi = library.files.firstIndex(where: { $0.id == file.id }) else { return false }
        let turn = StandalonePDFTurn(question: question)
        let record = StandalonePDFRecord(pageIndex: selection.pageIndex, rect: selection.rect,
                                         quote: selection.quote,
                                         thumbnail: crop.thumbnail ?? selection.thumbnail,
                                         turns: [turn])
        var next = library
        next.files[fi].records.insert(record, at: 0)
        library = next
        selectedRecordID = record.id
        draft = nil
        draftSuggestions = []
        draftGeneration = UUID()
        draftSuggestionTask?.cancel(); draftSuggestionTask = nil
        pageSuggestionTask?.cancel(); predictingPageIndex = nil
        questionText = ""
        answerError = nil
        panelTab = .ai
        saveLibrary()
        showToast("已保存到「提问记录」· 第 \(selection.pageIndex + 1) 页")
        startAnswer(fileID: file.id, recordID: record.id, turnID: turn.id, question: question,
                    pageIndex: selection.pageIndex, rect: selection.rect, quote: selection.quote,
                    image: crop.image, previousTurns: [])
        return true
    }

    private func submitFollowUp(_ record: StandalonePDFRecord, question: String) -> Bool {
        guard document != nil, let file else { return false }
        guard hasImageProfile else {
            answerError = "需要先在设置中添加支持图片的 AI 服务，才能发送 PDF 截图。"
            return false
        }
        guard let crop = renderCrop(pageIndex: record.pageIndex, rect: record.rect) else {
            answerError = "无法重新截取这个提问区域，请重新框选。"
            return false
        }
        let previous = completedTurns(of: record)
        guard let fi = library.files.firstIndex(where: { $0.id == file.id }),
              let ri = library.files[fi].records.firstIndex(where: { $0.id == record.id }) else { return false }
        let turn = StandalonePDFTurn(question: question)
        var next = library
        next.files[fi].records[ri].turns.append(turn)
        next.files[fi].records[ri].suggestions = []
        next.files[fi].records[ri].updatedAt = Date()
        library = next
        cancelRecordSuggestion(record.id)
        questionText = ""
        answerError = nil
        panelTab = .ai
        saveLibrary()
        startAnswer(fileID: file.id, recordID: record.id, turnID: turn.id, question: question,
                    pageIndex: record.pageIndex, rect: record.rect, quote: record.quote,
                    image: crop.image, previousTurns: Array(previous.suffix(5)))
        return true
    }

    func retryTurn(recordID: UUID, turnID: UUID) {
        guard !isAnswering, document != nil, let file,
              let record = file.records.first(where: { $0.id == recordID }),
              let turn = record.turns.first(where: { $0.id == turnID }) else { return }
        guard hasImageProfile else {
            answerError = "需要先在设置中添加支持图片的 AI 服务，才能发送 PDF 截图。"
            return
        }
        guard let crop = renderCrop(pageIndex: record.pageIndex, rect: record.rect) else {
            answerError = "无法重新截取这个提问区域，请重新框选。"
            return
        }
        let prior = record.turns.prefix { $0.id != turnID }.compactMap { item -> (question: String, answer: String)? in
            let answer = item.answer.trimmingCharacters(in: .whitespacesAndNewlines)
            return answer.isEmpty ? nil : (item.question, answer)
        }
        updateTurn(fileID: file.id, recordID: recordID, turnID: turnID) { item in
            item.answer = ""
            item.error = nil
        }
        cancelRecordSuggestion(recordID)
        answerError = nil
        panelTab = .ai
        saveLibrary()
        startAnswer(fileID: file.id, recordID: record.id, turnID: turnID, question: turn.question,
                    pageIndex: record.pageIndex, rect: record.rect, quote: record.quote,
                    image: crop.image, previousTurns: Array(prior.suffix(5)))
    }

    private func completedTurns(of record: StandalonePDFRecord) -> [(question: String, answer: String)] {
        record.turns.compactMap { item in
            let answer = item.answer.trimmingCharacters(in: .whitespacesAndNewlines)
            return answer.isEmpty ? nil : (item.question, answer)
        }
    }

    private func startAnswer(fileID: UUID, recordID: UUID, turnID: UUID, question: String,
                             pageIndex: Int, rect: StandalonePDFRect, quote: String?, image: AIImage,
                             previousTurns: [(question: String, answer: String)]) {
        guard let file = library.files.first(where: { $0.id == fileID }) else { return }
        answerTask?.cancel()
        let generation = UUID()
        activeAnswer = ActiveAnswer(fileID: fileID, recordID: recordID, turnID: turnID, generation: generation)
        isAnswering = true
        answerError = nil
        let title = file.displayName
        let pageText = fullPageText(pageIndex)
        let pageNumber = pageIndex + 1
        let model = ai.settings.profile(forImage: true).map { $0.model.isEmpty ? $0.name : $0.model }
        answerTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let answer = try await self.ai.answerPDFQuestion(
                    question: question, title: title, pageNumber: pageNumber, pageText: pageText,
                    quote: quote, image: image, previousTurns: previousTurns,
                    onPartial: { [weak self] partial in
                        await MainActor.run {
                            guard let self, self.activeAnswer?.generation == generation else { return }
                            self.updateTurn(fileID: fileID, recordID: recordID, turnID: turnID) { item in
                                item.answer = partial
                            }
                        }
                    })
                guard self.activeAnswer?.generation == generation, !Task.isCancelled else { return }
                self.updateTurn(fileID: fileID, recordID: recordID, turnID: turnID) { item in
                    item.answer = answer
                    item.error = nil
                    item.model = model
                }
                self.updateRecordTimestamp(fileID: fileID, recordID: recordID)
                self.activeAnswer = nil
                self.answerTask = nil
                self.isAnswering = false
                self.saveLibrary()
                self.scheduleRecordSuggestionsIfNeeded(fileID: fileID, recordID: recordID)
            } catch {
                guard self.activeAnswer?.generation == generation else { return }
                let stopped = Task.isCancelled || error is CancellationError
                    || (error as? URLError)?.code == .cancelled
                self.updateTurn(fileID: fileID, recordID: recordID, turnID: turnID) { item in
                    if stopped {
                        item.error = "已停止生成"
                    } else {
                        item.error = error.localizedDescription
                    }
                }
                self.updateRecordTimestamp(fileID: fileID, recordID: recordID)
                self.activeAnswer = nil
                self.answerTask = nil
                self.isAnswering = false
                if !stopped { self.answerError = nil }
                self.saveLibrary()
            }
        }
    }

    func stopAnswering() {
        guard let active = activeAnswer else { return }
        answerTask?.cancel()
        answerTask = nil
        activeAnswer = nil
        isAnswering = false
        updateTurn(fileID: active.fileID, recordID: active.recordID, turnID: active.turnID) { item in
            item.error = "已停止生成"
        }
        updateRecordTimestamp(fileID: active.fileID, recordID: active.recordID)
        saveLibrary()
    }

    // MARK: - Outline

    func generateOutline() {
        guard let file, let doc = document, !outlineLoading else { return }
        guard hasTextProfile else {
            outlineError = "需要先在设置中添加文字 AI 服务，才能梳理 PDF 大纲。"
            return
        }
        let fileID = file.id
        let title = file.displayName
        let docRef = doc
        let pageTotal = doc.pageCount
        let token = UUID()
        outlineTask?.cancel()
        outlineToken = token
        outlineLoading = true
        outlineError = nil
        outlineProgress = "正在读取 \(pageTotal) 页文字…"
        outlineTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var pages: [AIOutlinePage] = []
            pages.reserveCapacity(pageTotal)
            for index in 0..<pageTotal {
                if Task.isCancelled { return }
                if let page = docRef.page(at: index) {
                    let text = page.string ?? ""
                    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        pages.append(AIOutlinePage(page: index + 1, text: text))
                    }
                }
                if index % 16 == 15 { await Task.yield() }
            }
            guard !Task.isCancelled, self.outlineToken == token else { return }
            guard !pages.isEmpty else {
                self.outlineLoading = false
                self.outlineProgress = nil
                self.outlineTask = nil
                self.outlineError = "这份 PDF 没有可提取的文字（可能是扫描件），暂时无法自动梳理大纲。"
                return
            }
            self.outlineProgress = "AI 正在梳理 \(pageTotal) 页内容的大纲，通常需要十几秒…"
            do {
                let result = try await self.ai.generatePDFOutline(title: title, pages: pages, pageCount: pageTotal)
                guard !Task.isCancelled, self.outlineToken == token else { return }
                let mapped = result.items.compactMap { item -> StandalonePDFOutlineItem? in
                    guard item.page >= 1, item.page <= pageTotal else { return nil }
                    let cleanTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleanTitle.isEmpty else { return nil }
                    let summary = item.summary?.trimmingCharacters(in: .whitespacesAndNewlines)
                    return StandalonePDFOutlineItem(title: cleanTitle, pageIndex: item.page - 1,
                                                    level: min(3, max(1, item.level)),
                                                    summary: (summary?.isEmpty ?? true) ? nil : summary)
                }
                guard !mapped.isEmpty else {
                    throw AIError.generation("AI 返回的大纲没有可用条目，请重试。")
                }
                let hash = self.contextFingerprint([title, String(pageTotal)] + pages.map { "\($0.page):\($0.text)" })
                let outline = StandalonePDFOutline(generatedAt: Date(), model: result.model,
                                                   sourceHash: hash, items: mapped)
                if let fi = self.library.files.firstIndex(where: { $0.id == fileID }) {
                    var next = self.library
                    next.files[fi].outline = outline
                    self.library = next
                    self.saveLibrary()
                }
                self.outlineLoading = false
                self.outlineProgress = nil
                self.outlineError = nil
                self.outlineTask = nil
                self.showToast("已梳理出 \(mapped.count) 条大纲")
            } catch {
                guard self.outlineToken == token else { return }
                if Task.isCancelled || error is CancellationError { return }
                self.outlineLoading = false
                self.outlineProgress = nil
                self.outlineError = error.localizedDescription
                self.outlineTask = nil
            }
        }
    }

    func cancelOutline() {
        guard outlineLoading else { return }
        outlineTask?.cancel()
        outlineTask = nil
        outlineToken = UUID()
        outlineLoading = false
        outlineProgress = nil
        outlineError = nil
        showToast("已取消大纲梳理")
    }

    // MARK: - Low-reasoning suggestion prediction

    func refreshSuggestions() {
        if draft != nil {
            scheduleDraftSuggestionsIfNeeded()
        } else if let record = selectedRecord {
            if record.suggestions.isEmpty, record.isAnswered, let fileID = documentFileID {
                scheduleRecordSuggestionsIfNeeded(fileID: fileID, recordID: record.id)
            }
        } else {
            schedulePageSuggestionsIfNeeded()
        }
    }

    func refreshPageSuggestions() {
        guard document != nil, file != nil else { return }
        guard ai.settings.suggestionProfile() != nil else {
            showToast("请先在 AI 设置中配置文字或建议服务")
            return
        }
        schedulePageSuggestionsIfNeeded(force: true)
    }

    func pageSuggestionsAutoRefreshPreferenceChanged() {
        guard pageSuggestionsAutoRefresh else { return }
        schedulePageSuggestionsIfNeeded()
    }

    private func schedulePageSuggestionsIfNeeded(force: Bool = false) {
        pageSuggestionTask?.cancel()
        pageSuggestionTask = nil
        predictingPageIndex = nil
        guard let file, document != nil,
              file.records.isEmpty, draft == nil, selectedRecordID == nil,
              ai.settings.suggestionProfile() != nil else { return }
        guard force || pageSuggestionsAutoRefresh else { return }
        let page = currentPageIndex
        let excerpt = pageExcerpt(page)
        guard !excerpt.isEmpty else { return }
        let title = file.displayName
        let hash = pageSuggestionHash(file: file, pageIndex: page, excerpt: excerpt)
        let cached = file.pageSuggestions[String(page)]
        if !force, let cached, !cached.items.isEmpty, cached.contextHash == hash {
            return
        }
        let previous = cached?.items ?? []
        let fileID = file.id
        predictingPageIndex = page
        pageSuggestionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let items = try await self.ai.nextPDFQuestions(title: title, pageNumber: page + 1,
                                                                excerpt: excerpt,
                                                                recentQuestions: force ? previous : [],
                                                                latestQuestion: nil, latestAnswer: nil)
                guard !Task.isCancelled else { return }
                self.storePageSuggestions(fileID: fileID, pageIndex: page, contextHash: hash, items: items)
            } catch {
                guard !Task.isCancelled else { return }
                if force, self.file?.id == fileID {
                    self.showToast("刷新建议失败，已保留当前建议")
                }
            }
            if !Task.isCancelled, self.predictingPageIndex == page { self.predictingPageIndex = nil }
        }
    }

    private func pageSuggestionHash(file: StandalonePDFFile, pageIndex: Int, excerpt: String) -> String {
        contextFingerprint([file.displayName, String(pageIndex + 1), excerpt])
    }

    private func storePageSuggestions(fileID: UUID, pageIndex: Int, contextHash: String, items: [String]) {
        guard let fi = library.files.firstIndex(where: { $0.id == fileID }), !items.isEmpty else { return }
        var next = library
        next.files[fi].pageSuggestions[String(pageIndex)] = StandalonePDFSuggestionCache(
            contextHash: contextHash, items: Array(items.prefix(3)))
        library = next
        saveLibrary()
    }

    private func scheduleDraftSuggestionsIfNeeded() {
        guard let draft, let file, document != nil,
              ai.settings.suggestionProfile() != nil else {
            draftSuggestionTask?.cancel()
            draftSuggestionTask = nil
            return
        }
        let page = draft.pageIndex
        let pageExcerpt = pageExcerpt(page)
        let quote = draft.quote?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let excerpt = [quote, pageExcerpt].filter { !$0.isEmpty }.joined(separator: "\n")
        guard !excerpt.isEmpty else { return }
        let title = file.displayName
        let cacheKey = contextFingerprint([title, String(page + 1), excerpt, "draft"])
        if let cached = draftSuggestionCache[cacheKey], !cached.isEmpty {
            draftSuggestions = cached
            return
        }
        if draftSuggestionTask != nil { return }
        draftSuggestionTask?.cancel()
        draftSuggestions = []
        let token = draftGeneration
        draftSuggestionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let items = try await self.ai.nextPDFQuestions(title: title, pageNumber: page + 1,
                                                                excerpt: excerpt, recentQuestions: [],
                                                                latestQuestion: nil, latestAnswer: nil)
                guard !Task.isCancelled, self.draftGeneration == token, self.draft != nil else { return }
                self.draftSuggestionCache[cacheKey] = items
                self.draftSuggestions = items
            } catch { }
            if self.draftGeneration == token { self.draftSuggestionTask = nil }
        }
    }

    private func scheduleRecordSuggestionsIfNeeded(fileID: UUID, recordID: UUID) {
        guard ai.settings.suggestionProfile() != nil,
              let file = library.files.first(where: { $0.id == fileID }),
              let record = file.records.first(where: { $0.id == recordID }),
              let lastTurn = record.turns.last(where: { !$0.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              record.turns.last?.error == nil else { return }
        let excerptParts = [record.quote ?? "", pageExcerpt(record.pageIndex)].filter { !$0.isEmpty }
        let excerpt = excerptParts.joined(separator: "\n")
        guard !excerpt.isEmpty else { return }
        let title = file.displayName
        let recent = record.turns.map(\.question)
        let token = UUID()
        cancelRecordSuggestion(recordID)
        recordSuggestionTokens[recordID] = token
        predictingRecordIDs.insert(recordID)
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let items = try await self.ai.nextPDFQuestions(
                    title: title, pageNumber: record.pageIndex + 1, excerpt: excerpt,
                    recentQuestions: recent, latestQuestion: lastTurn.question, latestAnswer: lastTurn.answer)
                guard !Task.isCancelled, self.recordSuggestionTokens[recordID] == token else { return }
                self.storeRecordSuggestions(fileID: fileID, recordID: recordID, items: items)
            } catch { }
            if self.recordSuggestionTokens[recordID] == token {
                self.recordSuggestionTokens[recordID] = nil
                self.recordSuggestionTasks[recordID] = nil
                self.predictingRecordIDs.remove(recordID)
            }
        }
        recordSuggestionTasks[recordID] = task
    }

    private func cancelRecordSuggestion(_ recordID: UUID) {
        recordSuggestionTasks[recordID]?.cancel()
        recordSuggestionTasks[recordID] = nil
        recordSuggestionTokens[recordID] = nil
        predictingRecordIDs.remove(recordID)
    }

    private func storeRecordSuggestions(fileID: UUID, recordID: UUID, items: [String]) {
        guard !items.isEmpty, let fi = library.files.firstIndex(where: { $0.id == fileID }),
              let ri = library.files[fi].records.firstIndex(where: { $0.id == recordID }),
              fileID == library.selectedFileID else { return }
        var next = library
        next.files[fi].records[ri].suggestions = Array(items.prefix(3))
        library = next
        saveLibrary()
    }

    // MARK: - Record mutation helpers

    private func updateTurn(fileID: UUID, recordID: UUID, turnID: UUID, _ body: (inout StandalonePDFTurn) -> Void) {
        guard let fi = library.files.firstIndex(where: { $0.id == fileID }),
              let ri = library.files[fi].records.firstIndex(where: { $0.id == recordID }),
              let ti = library.files[fi].records[ri].turns.firstIndex(where: { $0.id == turnID }) else { return }
        var next = library
        body(&next.files[fi].records[ri].turns[ti])
        library = next
    }

    private func updateRecordTimestamp(fileID: UUID, recordID: UUID) {
        guard let fi = library.files.firstIndex(where: { $0.id == fileID }),
              let ri = library.files[fi].records.firstIndex(where: { $0.id == recordID }) else { return }
        var next = library
        next.files[fi].records[ri].updatedAt = Date()
        library = next
    }

    // MARK: - Page text / images

    private func fullPageText(_ index: Int) -> String {
        String((document?.page(at: index)?.string ?? "").prefix(12_000))
    }

    private func pageExcerpt(_ index: Int) -> String {
        String((document?.page(at: index)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(6_000))
    }

    private func renderCrop(pageIndex: Int, rect: StandalonePDFRect) -> MacPDFImageRenderer.Crop? {
        guard let doc = document, let page = doc.page(at: pageIndex) else { return nil }
        return MacPDFImageRenderer.crop(page: page, rect: rect)
    }

    private func renderThumbnail(pageIndex: Int, rect: StandalonePDFRect) -> Data? {
        guard let doc = document, let page = doc.page(at: pageIndex) else { return nil }
        return MacPDFImageRenderer.thumbnailOnly(page: page, rect: rect)
    }

    private func contextFingerprint(_ parts: [String]) -> String {
        var hasher = SHA256()
        for part in parts {
            hasher.update(data: Data(part.utf8))
            hasher.update(data: Data([0x1F]))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
