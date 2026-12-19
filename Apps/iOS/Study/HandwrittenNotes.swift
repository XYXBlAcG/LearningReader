import SwiftUI
import PencilKit
import UIKit

enum PaperTemplate: String, Codable, CaseIterable, Identifiable {
    case blank, lined, grid, dotted, cornell, planner, music, storyboard
    var id: String { rawValue }
    var title: String {
        switch self {
        case .blank: return "空白"
        case .lined: return "横线"
        case .grid: return "方格"
        case .dotted: return "点阵"
        case .cornell: return "Cornell"
        case .planner: return "计划"
        case .music: return "五线谱"
        case .storyboard: return "故事板"
        }
    }
    var symbol: String {
        switch self {
        case .blank: return "doc"
        case .lined: return "text.alignleft"
        case .grid: return "grid"
        case .dotted: return "circle.grid.3x3"
        case .cornell: return "rectangle.split.3x1"
        case .planner: return "calendar"
        case .music: return "music.note"
        case .storyboard: return "rectangle.3.group"
        }
    }
}

enum PaperColor: String, Codable, CaseIterable, Identifiable {
    case white, cream, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .white: return "白色"
        case .cream: return "米白"
        case .dark: return "深色"
        }
    }
    var background: Color {
        switch self {
        case .white: return .white
        case .cream: return Color(red: 0.98, green: 0.96, blue: 0.90)
        case .dark: return Color(red: 0.11, green: 0.12, blue: 0.14)
        }
    }
    var rule: Color {
        switch self {
        case .white: return Color.black.opacity(0.12)
        case .cream: return Color(red: 0.35, green: 0.28, blue: 0.18).opacity(0.18)
        case .dark: return Color.white.opacity(0.22)
        }
    }
}

enum PageSize: String, Codable, CaseIterable, Identifiable {
    case a4, letter, a5, widescreen
    var id: String { rawValue }
    var title: String {
        switch self {
        case .a4: return "A4"
        case .letter: return "Letter"
        case .a5: return "A5"
        case .widescreen: return "宽屏"
        }
    }
    var width: Double {
        switch self {
        case .a4: return 1024
        case .letter: return 1024
        case .a5: return 724
        case .widescreen: return 1448
        }
    }
    var height: Double {
        switch self {
        case .a4: return 1448
        case .letter: return 1325
        case .a5: return 1024
        case .widescreen: return 815
        }
    }
}

struct HandwrittenPage: Identifiable, Codable, Equatable {
    let id: UUID
    var template: PaperTemplate
    var color: PaperColor
    var width: Double
    var height: Double
}

struct HandwrittenNote: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var pages: [HandwrittenPage]

    init(id: UUID, title: String, createdAt: Date, updatedAt: Date, pages: [HandwrittenPage]) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.pages = pages
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, createdAt, updatedAt, pages, canvasWidth, canvasHeight
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        if let pages = try container.decodeIfPresent([HandwrittenPage].self, forKey: .pages), !pages.isEmpty {
            self.pages = pages
        } else {
            let width = try container.decodeIfPresent(Double.self, forKey: .canvasWidth) ?? PageSize.a4.width
            let height = try container.decodeIfPresent(Double.self, forKey: .canvasHeight) ?? PageSize.a4.height
            self.pages = [HandwrittenPage(id: id, template: .blank, color: .white, width: width, height: height)]
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(pages, forKey: .pages)
    }
}

@MainActor
final class HandwrittenNoteStore: ObservableObject {
    @Published private(set) var notes: [HandwrittenNote] = []
    @Published private(set) var issue:String?
    private var readable=true
    private var persisted:[HandwrittenNote]=[]
    private var unreadablePages=Set<UUID>()
    private let directory: URL

    init(directory: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.directory = directory ?? support.appendingPathComponent("LearningReader/HandwrittenNotes", isDirectory: true)
        load()
    }

    func create(template: PaperTemplate = .blank, size: PageSize = .a4, color: PaperColor = .white) -> HandwrittenNote? {
        let page = HandwrittenPage(id: UUID(), template: template, color: color, width: size.width, height: size.height)
        let note = HandwrittenNote(id: UUID(), title: "手写笔记 \(notes.count + 1)", createdAt: Date(), updatedAt: Date(), pages: [page])
        notes.insert(note, at: 0)
        guard saveManifest() else{return nil}
        return note
    }

    func addPage(to noteID: UUID, after pageID: UUID?, template: PaperTemplate, width: Double, height: Double, color: PaperColor) -> HandwrittenPage? {
        guard let index = notes.firstIndex(where: { $0.id == noteID }) else { return nil }
        let page = HandwrittenPage(id: UUID(), template: template, color: color, width: width, height: height)
        let position = pageID.flatMap { target in notes[index].pages.firstIndex(where: { $0.id == target }).map { $0 + 1 } } ?? notes[index].pages.count
        notes[index].pages.insert(page, at: min(position, notes[index].pages.count))
        notes[index].updatedAt = Date()
        guard saveManifest() else{return nil}
        return page
    }

    func deletePage(noteID: UUID, pageID: UUID) -> HandwrittenPage? {
        guard let index = notes.firstIndex(where: { $0.id == noteID }),
              notes[index].pages.count > 1,
              let position = notes[index].pages.firstIndex(where: { $0.id == pageID }) else { return nil }
        notes[index].pages.remove(at: position)
        notes[index].updatedAt = Date()
        guard saveManifest() else{return nil}
        return notes[index].pages[min(position, notes[index].pages.count - 1)]
    }

    func updatePage(noteID: UUID, pageID: UUID, template: PaperTemplate, color: PaperColor) {
        guard let noteIndex = notes.firstIndex(where: { $0.id == noteID }),
              let pageIndex = notes[noteIndex].pages.firstIndex(where: { $0.id == pageID }) else { return }
        notes[noteIndex].pages[pageIndex].template = template
        notes[noteIndex].pages[pageIndex].color = color
        notes[noteIndex].updatedAt = Date()
        saveManifest()
    }

    func drawing(for noteID: UUID, page pageID: UUID) -> PKDrawing {
        let url=drawingURL(for:pageID)
        guard FileManager.default.fileExists(atPath:url.path) else{return PKDrawing()}
        do{return try PKDrawing(data:Data(contentsOf:url))}catch{unreadablePages.insert(pageID);issue="手写页读取失败，原文件已保留";return PKDrawing()}
    }

    func saveDrawing(_ drawing: PKDrawing, for noteID: UUID, page pageID: UUID) {
        guard readable,!unreadablePages.contains(pageID),let index = notes.firstIndex(where: { $0.id == noteID }) else { return }
        do {
            try FileManager.default.createDirectory(at: drawingsURL, withIntermediateDirectories: true)
            try drawing.dataRepresentation().write(to: drawingURL(for: pageID), options: .atomic)
            notes[index].updatedAt = Date()
            saveManifest()
        } catch {issue=error.localizedDescription}
    }

    func rename(_ noteID: UUID, title: String) {
        guard let index = notes.firstIndex(where: { $0.id == noteID }) else { return }
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        notes[index].title = value.isEmpty ? "未命名笔记" : value
        notes[index].updatedAt = Date()
        saveManifest()
    }

    func delete(_ note: HandwrittenNote) {
        notes.removeAll { $0.id == note.id }
        saveManifest()
    }

    private func load() {
        do {
            try FileManager.default.createDirectory(at: drawingsURL, withIntermediateDirectories: true)
            guard FileManager.default.fileExists(atPath: manifestURL.path) else { return }
            notes = try JSONDecoder().decode([HandwrittenNote].self, from: Data(contentsOf: manifestURL));persisted=notes
        } catch {readable=false;issue="手写库读取失败："+error.localizedDescription}
    }

    @discardableResult private func saveManifest()->Bool {
        guard readable else{notes=persisted;return false}
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(notes).write(to: manifestURL, options: .atomic);persisted=notes;issue=nil;return true
        } catch {notes=persisted;issue=error.localizedDescription;return false}
    }

    private var manifestURL: URL { directory.appendingPathComponent("notes.json") }
    private var drawingsURL: URL { directory.appendingPathComponent("drawings", isDirectory: true) }
    private func drawingURL(for pageID: UUID) -> URL { drawingsURL.appendingPathComponent(pageID.uuidString + ".drawing") }
}

struct CatalogNotesSection: View {
    @ObservedObject var store: HandwrittenNoteStore
    let selectedNoteID: UUID?
    let onCreate: () -> Void
    let onOpen: (HandwrittenNote) -> Void
    let onDelete: (HandwrittenNote) -> Void

    @AppStorage("showSidebarPencilNotes") private var expanded = true
    @State private var pendingDelete: HandwrittenNote?

    var body: some View {
        Section {
            DisclosureGroup("手写笔记", isExpanded: $expanded) {
                Button("新建手写笔记", systemImage: "square.and.pencil", action: onCreate)
                ForEach(store.notes) { note in
                    Button { onOpen(note) } label: {
                        HStack(spacing: 8) {
                            Label(note.title, systemImage: "scribble")
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Text("\(note.pages.count) 页")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            if note.id == selectedNoteID {
                                Image(systemName: "checkmark").foregroundStyle(AppTheme.accentText)
                            }
                        }
                    }
                    .contextMenu {
                        Button("删除", systemImage: "trash", role: .destructive) { pendingDelete = note }
                    }
                }
            }
        }
        .confirmationDialog("删除“\(pendingDelete?.title ?? "")”？", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible, presenting: pendingDelete) { note in
            Button("删除笔记", role: .destructive) { onDelete(note) }
            Button("取消", role: .cancel) {}
        } message: { note in
            Text("将删除 \(note.pages.count) 页手写内容，无法撤销。")
        }
    }
}

@MainActor
final class PencilCanvasHandle: ObservableObject {
    weak var view: PKCanvasView?
    func undo() { view?.undoManager?.undo() }
    func redo() { view?.undoManager?.redo() }
}

struct PencilCanvas: UIViewRepresentable {
    let initialDrawing: PKDrawing
    let handle: PencilCanvasHandle
    let toolPicker: PKToolPicker
    let onChange: (PKDrawing) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(handle: handle, toolPicker: toolPicker, onChange: onChange) }

    func makeUIView(context: Context) -> PKCanvasView {
        let view = PKCanvasView()
        view.drawing = initialDrawing
        view.delegate = context.coordinator
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.isOpaque = false
        #if targetEnvironment(simulator)
        view.drawingPolicy = .anyInput
        #else
        view.drawingPolicy = UIDevice.current.userInterfaceIdiom == .pad ? .pencilOnly : .anyInput
        #endif
        if handle.view == nil { handle.view = view }
        return view
    }

    func updateUIView(_ view: PKCanvasView, context: Context) {}

    static func dismantleUIView(_ view: PKCanvasView, coordinator: Coordinator) {
        if coordinator.handle.view === view {
            coordinator.toolPicker.setVisible(false, forFirstResponder: view)
            coordinator.handle.view = nil
        }
        view.resignFirstResponder()
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        let handle: PencilCanvasHandle
        let toolPicker: PKToolPicker
        let onChange: (PKDrawing) -> Void

        init(handle: PencilCanvasHandle, toolPicker: PKToolPicker, onChange: @escaping (PKDrawing) -> Void) {
            self.handle = handle
            self.toolPicker = toolPicker
            self.onChange = onChange
        }

        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            handle.view = canvasView
            toolPicker.setVisible(true, forFirstResponder: canvasView)
            canvasView.becomeFirstResponder()
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            onChange(canvasView.drawing)
        }
    }
}

struct PaperBackground: View {
    let page: HandwrittenPage

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(page.color.background))
            let rule = page.color.rule
            let margin: CGFloat = 48
            let top: CGFloat = 64
            let bottom = size.height - 64
            switch page.template {
            case .blank:
                break
            case .lined:
                drawLines(context: &context, size: size, horizontal: stride(from: top, through: bottom, by: 32).map { $0 }, margin: margin, color: rule)
            case .grid:
                drawGrid(context: &context, size: size, margin: margin, spacing: 32, color: rule)
            case .dotted:
                drawDots(context: &context, size: size, margin: margin, spacing: 32, color: rule)
            case .cornell:
                drawLines(context: &context, size: size, horizontal: stride(from: top, through: bottom, by: 32).map { $0 }, margin: margin, color: rule)
                drawLine(context: &context, from: CGPoint(x: size.width * 0.72, y: top), to: CGPoint(x: size.width * 0.72, y: bottom), color: rule)
                drawLine(context: &context, from: CGPoint(x: margin, y: size.height * 0.2), to: CGPoint(x: size.width - margin, y: size.height * 0.2), color: rule)
            case .planner:
                drawGrid(context: &context, size: size, margin: margin, spacing: 28, color: rule)
                for y in [top, top + 56, top + 112] {
                    drawLine(context: &context, from: CGPoint(x: margin, y: y), to: CGPoint(x: size.width - margin, y: y), color: rule, width: 1.2)
                }
            case .music:
                for group in stride(from: top, through: bottom - 50, by: 72) {
                    for line in 0..<5 {
                        drawLine(context: &context, from: CGPoint(x: margin, y: group + CGFloat(line) * 10), to: CGPoint(x: size.width - margin, y: group + CGFloat(line) * 10), color: rule)
                    }
                }
            case .storyboard:
                drawStoryboard(context: &context, size: size, margin: margin, color: rule)
            }
        }
    }

    private func drawLine(context: inout GraphicsContext, from: CGPoint, to: CGPoint, color: Color, width: CGFloat = 0.8) {
        var path = Path()
        path.move(to: from)
        path.addLine(to: to)
        context.stroke(path, with: .color(color), lineWidth: width)
    }

    private func drawLines(context: inout GraphicsContext, size: CGSize, horizontal: [CGFloat], margin: CGFloat, color: Color) {
        for y in horizontal {
            drawLine(context: &context, from: CGPoint(x: margin, y: y), to: CGPoint(x: size.width - margin, y: y), color: color)
        }
    }

    private func drawGrid(context: inout GraphicsContext, size: CGSize, margin: CGFloat, spacing: CGFloat, color: Color) {
        for x in stride(from: margin, through: size.width - margin, by: spacing) {
            drawLine(context: &context, from: CGPoint(x: x, y: 64), to: CGPoint(x: x, y: size.height - 64), color: color)
        }
        for y in stride(from: 64, through: size.height - 64, by: spacing) {
            drawLine(context: &context, from: CGPoint(x: margin, y: y), to: CGPoint(x: size.width - margin, y: y), color: color)
        }
    }

    private func drawDots(context: inout GraphicsContext, size: CGSize, margin: CGFloat, spacing: CGFloat, color: Color) {
        for x in stride(from: margin, through: size.width - margin, by: spacing) {
            for y in stride(from: 64, through: size.height - 64, by: spacing) {
                context.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: .color(color))
            }
        }
    }

    private func drawStoryboard(context: inout GraphicsContext, size: CGSize, margin: CGFloat, color: Color) {
        let columns = 3
        let rows = 4
        let gap: CGFloat = 16
        let width = (size.width - margin * 2 - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let height = (size.height - margin * 2 - gap * CGFloat(rows - 1)) / CGFloat(rows)
        for row in 0..<rows {
            for column in 0..<columns {
                let rect = CGRect(x: margin + CGFloat(column) * (width + gap), y: margin + CGFloat(row) * (height + gap), width: width, height: height)
                context.stroke(Path(roundedRect: rect, cornerRadius: 8), with: .color(color), lineWidth: 0.8)
            }
        }
    }
}

struct PageStylePicker: View {
    let page: HandwrittenPage
    let onApply: (PaperTemplate, PaperColor) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var template: PaperTemplate
    @State private var color: PaperColor

    init(page: HandwrittenPage, onApply: @escaping (PaperTemplate, PaperColor) -> Void) {
        self.page = page
        self.onApply = onApply
        _template = State(initialValue: page.template)
        _color = State(initialValue: page.color)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("页面类型") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 12)], spacing: 12) {
                        ForEach(PaperTemplate.allCases) { item in
                            Button {
                                template = item
                            } label: {
                                VStack(spacing: 8) {
                                    Image(systemName: item.symbol).font(.title3)
                                    Text(item.title).font(.caption)
                                }
                                .frame(maxWidth: .infinity, minHeight: 64)
                                .background(template == item ? AppTheme.accent.opacity(0.16) : Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: StudyAppearance.radiusControl))
                                .overlay { RoundedRectangle(cornerRadius: StudyAppearance.radiusControl).strokeBorder(template == item ? AppTheme.accentText : Color.clear, lineWidth: 1.5) }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Section("纸张颜色") {
                    Picker("颜色", selection: $color) {
                        ForEach(PaperColor.allCases) { item in Text(item.title).tag(item) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    PaperBackground(page: HandwrittenPage(id: page.id, template: template, color: color, width: page.width, height: page.height))
                        .frame(height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: StudyAppearance.radiusControl))
                }
            }
            .navigationTitle("页面样式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        onApply(template, color)
                        dismiss()
                    }
                }
            }
        }
    }
}



struct HandwrittenPageView: View {
    let noteID: UUID
    let page: HandwrittenPage
    let index: Int
    let pageCount: Int
    @ObservedObject var store: HandwrittenNoteStore
    let handle: PencilCanvasHandle
    let toolPicker: PKToolPicker
    @State private var drawing = PKDrawing()
    @State private var lastDrawing = PKDrawing()
    @State private var loaded = false
    @State private var saveTask: Task<Void, Never>?
    @State private var editingStyle = false
    @State private var confirmsDelete = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            PaperBackground(page: page)
            if loaded {
                PencilCanvas(initialDrawing: drawing, handle: handle, toolPicker: toolPicker, onChange: scheduleSave)
            }
            HStack(spacing: 8) {
                Text("\(index + 1)")
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                Menu {
                    Button("页面样式", systemImage: "square.grid.2x2") { editingStyle = true }
                    Button("删除此页", systemImage: "trash", role: .destructive) {
                        confirmsDelete = true
                    }
                    .disabled(pageCount <= 1)
                } label: {
                    Image(systemName: "ellipsis")
                        .padding(8)
                        .background(.regularMaterial, in: Circle())
                }
            }
            .padding(12)
        }
        .frame(width: page.width, height: page.height)
        .clipShape(RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous))
        .task {
            guard !loaded else { return }
            drawing = store.drawing(for: noteID, page: page.id)
            lastDrawing = drawing
            loaded = true
        }
        .onDisappear {
            saveTask?.cancel()
            if loaded { store.saveDrawing(lastDrawing, for: noteID, page: page.id) }
        }
        .sheet(isPresented: $editingStyle) {
            PageStylePicker(page: page) { template, color in
                store.updatePage(noteID: noteID, pageID: page.id, template: template, color: color)
            }
        }
        .confirmationDialog("删除第 \(index + 1) 页？", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("删除此页", role: .destructive) {
                _ = store.deletePage(noteID: noteID, pageID: page.id)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("此页手写内容将被删除，无法撤销。")
        }
    }

    private func scheduleSave(_ value: PKDrawing) {
        lastDrawing = value
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            store.saveDrawing(value, for: noteID, page: page.id)
        }
    }
}

struct HandwrittenNoteEditor: View {
    let noteID: UUID
    @ObservedObject var store: HandwrittenNoteStore
    let onClose: () -> Void
    let onDelete: () -> Void
    @State private var title = ""
    @State private var loaded = false
    @StateObject private var handle = PencilCanvasHandle()
    @State private var toolPicker = PKToolPicker()
    @State private var autoPageTask: Task<Void, Never>?
    @State private var confirmDelete = false
    @State private var shareURL: URL?
    @State private var sharing = false
    @State private var exportIssue: String?

    private var note: HandwrittenNote? { store.notes.first(where: { $0.id == noteID }) }

    var body: some View {
        Group {
            if let note, loaded {
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(spacing: 24) {
                        ForEach(Array(note.pages.enumerated()), id: \.element.id) { index, page in
                            HandwrittenPageView(
                                noteID: noteID,
                                page: page,
                                index: index,
                                pageCount: note.pages.count,
                                store: store,
                                handle: handle,
                                toolPicker: toolPicker
                            )
                        }
                    }
                    .padding(24)
                }
                .background(AppTheme.pageBackground)
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y + geometry.containerSize.height >= geometry.contentSize.height - 80
                } action: { _, nearBottom in
                    if nearBottom { scheduleAutoPage() }
                    else { autoPageTask?.cancel(); autoPageTask = nil }
                }
                .navigationTitle(title.isEmpty ? "手写笔记" : title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("完成") { close() }
                    }
                    ToolbarItem(placement: .principal) {
                        TextField("手写笔记", text: $title)
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.center)
                            .frame(minWidth: 180, maxWidth: 360)
                            .onSubmit { store.rename(noteID, title: title) }
                    }
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button { handle.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                            .accessibilityLabel("撤销")
                        Button { handle.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                            .accessibilityLabel("重做")
                        Button { showTools() } label: { Image(systemName: "paintbrush") }
                            .accessibilityLabel("工具")
                        Button { addPage() } label: { Image(systemName: "plus.square") }
                            .accessibilityLabel("添加页面")
                        Button { exportNote() } label: { Image(systemName: "square.and.arrow.up") }
                            .accessibilityLabel("导出 PDF")
                        Menu {
                            Button("删除笔记", systemImage: "trash", role: .destructive) { confirmDelete = true }
                        } label: { Image(systemName: "ellipsis.circle").appMenuIcon() }
                    }
                }
            } else {
                ProgressView("正在打开手写笔记")
            }
        }
        .task { load() }
        .onDisappear { autoPageTask?.cancel() }
        .confirmationDialog("删除这条手写笔记？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                autoPageTask?.cancel()
                if let note { store.delete(note) }
                onDelete()
            }
        }
        .sheet(isPresented: $sharing) {
            if let shareURL { ExportShareSheet(items: [shareURL]) }
        }
        .alert("导出手写笔记", isPresented: Binding(get: { exportIssue != nil }, set: { if !$0 { exportIssue = nil } })) {
            Button("知道了") { exportIssue = nil }
        } message: {
            Text(exportIssue ?? "")
        }
    }

    private func load() {
        guard !loaded, let note else { return }
        title = note.title
        loaded = true
    }

    private func showTools() {
        guard let view = handle.view else { return }
        toolPicker.setVisible(true, forFirstResponder: view)
        view.becomeFirstResponder()
    }

    private func addPage() {
        guard let note, let last = note.pages.last else { return }
        _ = store.addPage(to: noteID, after: last.id, template: last.template, width: last.width, height: last.height, color: last.color)
    }

    private func scheduleAutoPage() {
        guard autoPageTask == nil, let note, let last = note.pages.last else { return }
        autoPageTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else {
                autoPageTask = nil
                return
            }
            if let current = store.notes.first(where: { $0.id == noteID }), let last = current.pages.last {
                _ = store.addPage(to: noteID, after: last.id, template: last.template, width: last.width, height: last.height, color: last.color)
            }
            autoPageTask = nil
        }
    }

    private func exportNote() {
        guard let note else { return }
        do {
            shareURL = try HandwrittenNoteExporter.export(note: note, store: store)
            sharing = shareURL != nil
        } catch { exportIssue = error.localizedDescription }
    }

    private func close() {
        autoPageTask?.cancel()
        if !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            store.rename(noteID, title: title)
        }
        onClose()
    }
}

@MainActor
enum HandwrittenNoteExporter {
    static func export(note: HandwrittenNote, store: HandwrittenNoteStore) throws -> URL {
        guard let first = note.pages.first else { throw CocoaError(.fileNoSuchFile) }
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: first.width, height: first.height))
        let data = renderer.pdfData { context in
            for page in note.pages {
                let rect = CGRect(x: 0, y: 0, width: page.width, height: page.height)
                context.beginPage(withBounds: rect, pageInfo: [:])
                let paper = ImageRenderer(content: PaperBackground(page: page).frame(width: page.width, height: page.height))
                paper.scale = 2
                paper.uiImage?.draw(in: rect)
                let drawing = store.drawing(for: note.id, page: page.id)
                guard !drawing.strokes.isEmpty else { continue }
                drawing.image(from: rect, scale: 2).draw(in: rect)
            }
        }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("手写笔记-\(UUID().uuidString).pdf")
        try data.write(to: output, options: .atomic)
        return output
    }
}
