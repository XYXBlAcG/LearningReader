import SwiftUI
import PDFKit
import AppKit
import LearningCore
import AICore

@MainActor
struct MacPDFReaderView: NSViewRepresentable {
    @ObservedObject var pdf: MacPDFWorkspace

    func makeCoordinator() -> Coordinator { Coordinator(pdf: pdf) }

    func makeNSView(context: Context) -> MacPDFContainerView {
        let view = MacPDFContainerView()
        context.coordinator.attach(view)
        return view
    }

    func updateNSView(_ view: MacPDFContainerView, context: Context) {
        context.coordinator.pdf = pdf
        view.apply(pdf: pdf)
    }

    static func dismantleNSView(_ view: MacPDFContainerView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator {
        var pdf: MacPDFWorkspace
        weak var container: MacPDFContainerView?

        init(pdf: MacPDFWorkspace) { self.pdf = pdf }

        func attach(_ view: MacPDFContainerView) {
            container = view
            view.onPageChange = { [weak self] index in self?.pdf.pageDidChange(index) }
            view.onScaleChange = { [weak self] scale in self?.pdf.scaleDidChange(scale) }
            view.onCapture = { [weak self] pageIndex, rect, quote, thumbnail in
                self?.pdf.completeCapture(pageIndex: pageIndex, rect: rect, quote: quote, thumbnail: thumbnail)
            }
            view.onTooSmallSelection = { [weak self] in self?.pdf.reportTooSmallSelection() }
            view.onPinClick = { [weak self] id in self?.pdf.activateRecord(id, openAI: true, withToast: false) }
            view.onOpenSelectedRecord = { [weak self] in self?.pdf.openSelectedRecordInAI() }
            view.onCancelCapture = { [weak self] in
                guard let self else { return }
                self.pdf.cancelCapture()
                self.pdf.showToast("已取消框选")
            }
            view.onTextSelection = { [weak self] selection in
                self?.pdf.setTextSelection(selection)
            }
            view.onAnnotationSelection = { [weak self] selection in
                self?.pdf.applyAnnotationSelection(selection)
            }
            view.onExitAnnotationMode = { [weak self] in
                self?.pdf.stopAnnotationMode()
            }
        }

        func detach() {
            container?.teardown()
            container = nil
        }
    }
}

@MainActor
final class MacEditablePDFView: PDFView {
    var onMouseUp: (() -> Void)?

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        onMouseUp?()
    }
}

@MainActor
final class MacPDFContainerView: NSView {
    let pdfView = MacEditablePDFView()
    let overlay = MacPDFOverlayView()

    var onPageChange: ((Int) -> Void)?
    var onScaleChange: ((Double) -> Void)?
    var onCapture: ((Int, StandalonePDFRect, String?, Data?) -> Void)?
    var onTooSmallSelection: (() -> Void)?
    var onPinClick: ((UUID) -> Void)?
    var onOpenSelectedRecord: (() -> Void)?
    var onCancelCapture: (() -> Void)?
    var onTextSelection: ((MacPDFTextSelection?) -> Void)?
    var onAnnotationSelection: ((MacPDFTextSelection) -> Void)?
    var onExitAnnotationMode: (() -> Void)?

    private var loadedFileID: UUID?
    private var lastNavigationID: UUID?
    private var captureActive = false
    private var annotationActive = false
    private var didSetup = false
    private var clipObserver: NSObjectProtocol?
    private var annotationKeyMonitor: Any?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        guard !didSetup else { return }
        didSetup = true
        wantsLayer = true
        pdfView.translatesAutoresizingMaskIntoConstraints = false
        overlay.translatesAutoresizingMaskIntoConstraints = false
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.displayBox = .mediaBox
        pdfView.displaysPageBreaks = true
        pdfView.pageShadowsEnabled = true
        pdfView.backgroundColor = NSColor(StudyAppearance.macCanvas)
        overlay.pdfView = pdfView
        overlay.onPinClick = { [weak self] id in self?.onPinClick?(id) }
        overlay.onTagAction = { [weak self] in self?.onOpenSelectedRecord?() }
        overlay.onCancelCapture = { [weak self] in self?.onCancelCapture?() }
        overlay.onCapture = { [weak self] index, rect, quote, thumbnail in
            self?.onCapture?(index, rect, quote, thumbnail)
        }
        overlay.onTooSmall = { [weak self] in self?.onTooSmallSelection?() }
        pdfView.onMouseUp = { [weak self] in self?.finishAnnotationSelection() }
        addSubview(pdfView)
        addSubview(overlay)
        NSLayoutConstraint.activate([
            pdfView.leadingAnchor.constraint(equalTo: leadingAnchor),
            pdfView.trailingAnchor.constraint(equalTo: trailingAnchor),
            pdfView.topAnchor.constraint(equalTo: topAnchor),
            pdfView.bottomAnchor.constraint(equalTo: bottomAnchor),
            overlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            overlay.topAnchor.constraint(equalTo: topAnchor),
            overlay.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(handlePageChanged(_:)),
                                               name: .PDFViewPageChanged, object: pdfView)
        NotificationCenter.default.addObserver(self, selector: #selector(handleScaleChanged(_:)),
                                               name: .PDFViewScaleChanged, object: pdfView)
        NotificationCenter.default.addObserver(self, selector: #selector(handleSelectionChanged(_:)),
                                               name: .PDFViewSelectionChanged, object: pdfView)
        ensureClipObserver()
    }

    private func ensureClipObserver() {
        guard clipObserver == nil, let scroll = Self.findScrollView(in: pdfView) else { return }
        let clip = scroll.contentView
        clip.postsBoundsChangedNotifications = true
        clipObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
                                                              object: clip, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.overlay.needsDisplay = true
            }
        }
    }

    private static func findScrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for sub in view.subviews {
            if let found = findScrollView(in: sub) { return found }
        }
        return nil
    }

    func teardown() {
        if let clipObserver { NotificationCenter.default.removeObserver(clipObserver) }
        clipObserver = nil
        removeAnnotationKeyMonitor()
        annotationActive = false
        captureActive = false
        pdfView.onMouseUp = nil
        NotificationCenter.default.removeObserver(self)
        overlay.pdfView = nil
        pdfView.document = nil
    }

    override func layout() {
        super.layout()
        overlay.needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        pdfView.backgroundColor = NSColor(StudyAppearance.macCanvas)
        overlay.needsDisplay = true
    }

    func apply(pdf: MacPDFWorkspace) {
        ensureClipObserver()
        let file = pdf.file
        let fileID = file?.id
        if loadedFileID != fileID || pdfView.document !== pdf.document {
            loadedFileID = fileID
            lastNavigationID = nil
            overlay.dragReset()
            pdfView.document = pdf.document
            if let doc = pdf.document, let file {
                let index = min(max(pdf.currentPageIndex, 0), max(doc.pageCount - 1, 0))
                if let page = doc.page(at: index) { pdfView.go(to: page) }
                if let scale = file.lastScale, scale > 0.05, scale < 20 {
                    pdfView.autoScales = false
                    pdfView.scaleFactor = CGFloat(scale)
                } else {
                    pdfView.autoScales = true
                }
            }
            ensureClipObserver()
            overlay.needsDisplay = true
        }
        if let request = pdf.navigationRequest, request.id != lastNavigationID {
            lastNavigationID = request.id
            navigate(to: request)
        }
        let capturing = pdf.captureMode && pdf.document != nil && file != nil
        if capturing != captureActive {
            captureActive = capturing
            overlay.dragReset()
            if capturing && !pdf.captureMode { /* handled below */ }
            overlay.captureMode = capturing
            overlay.window?.invalidateCursorRects(for: overlay)
            if capturing {
                DispatchQueue.main.async { [weak overlay] in
                    guard let overlay, overlay.captureMode, let window = overlay.window else { return }
                    window.makeFirstResponder(overlay)
                }
            } else if let window = window, window.firstResponder === overlay {
                window.makeFirstResponder(pdfView)
            }
        }
        let annotating = pdf.annotationMode && pdf.document != nil && file != nil && !capturing
        if annotating != annotationActive {
            annotationActive = annotating
            if annotating {
                installAnnotationKeyMonitor()
                if let window, window.firstResponder === overlay {
                    window.makeFirstResponder(pdfView)
                }
            } else {
                removeAnnotationKeyMonitor()
            }
            overlay.needsDisplay = true
        }
        let snapshot = pdf.overlaySnapshot
        if overlay.snapshot != snapshot {
            overlay.snapshot = snapshot
            overlay.needsDisplay = true
        }
        if overlay.captureMode != capturing {
            overlay.captureMode = capturing
            overlay.needsDisplay = true
        }
        if capturing || pdf.textSelection == nil, pdfView.currentSelection != nil {
            pdfView.clearSelection()
        }
    }

    private func finishAnnotationSelection() {
        guard annotationActive, !captureActive else { return }
        Task { @MainActor [weak self] in
            guard let self, self.annotationActive, !self.captureActive,
                  let doc = self.pdfView.document,
                  let selection = self.pdfView.currentSelection,
                  let converted = Self.makeTextSelection(from: selection, document: doc) else { return }
            self.onAnnotationSelection?(converted)
        }
    }

    private func installAnnotationKeyMonitor() {
        guard annotationKeyMonitor == nil else { return }
        annotationKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return MainActor.assumeIsolated {
                guard self.annotationActive, event.keyCode == 53, self.window?.isKeyWindow == true else { return event }
                self.onExitAnnotationMode?()
                return nil
            }
        }
    }

    private func removeAnnotationKeyMonitor() {
        if let annotationKeyMonitor { NSEvent.removeMonitor(annotationKeyMonitor) }
        annotationKeyMonitor = nil
    }

    private func navigate(to request: MacPDFNavigationRequest) {
        guard let doc = pdfView.document, doc.pageCount > 0 else { return }
        let index = min(max(request.pageIndex, 0), doc.pageCount - 1)
        guard let page = doc.page(at: index) else { return }
        pdfView.go(to: page)
        guard let normalized = request.rect else {
            overlay.needsDisplay = true
            return
        }
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, self.pdfView.document === doc, self.pdfView.currentPage === page else { return }
            self.pdfView.layoutSubtreeIfNeeded()
            let pageRect = self.pdfView.convert(page.bounds(for: .mediaBox), from: page)
            let selectionRect = normalized.viewRect(in: pageRect, flipped: self.pdfView.isFlipped)
            let pageRectCoordinates = self.pdfView.convert(selectionRect, to: page)
            self.pdfView.go(to: pageRectCoordinates, on: page)
            self.overlay.needsDisplay = true
        }
    }

    @objc private func handlePageChanged(_ notification: Notification) {
        ensureClipObserver()
        overlay.needsDisplay = true
        guard let doc = pdfView.document, doc.pageCount > 0, let page = pdfView.currentPage else { return }
        let index = doc.index(for: page)
        guard index >= 0, index < doc.pageCount else { return }
        onPageChange?(index)
    }

    @objc private func handleScaleChanged(_ notification: Notification) {
        overlay.needsDisplay = true
        let scale = Double(pdfView.scaleFactor)
        guard scale.isFinite, scale > 0.05, scale < 20 else { return }
        onScaleChange?(scale)
    }

    @objc private func handleSelectionChanged(_ notification: Notification) {
        guard !captureActive else { return }
        guard let doc = pdfView.document, let selection = pdfView.currentSelection else {
            onTextSelection?(nil)
            return
        }
        onTextSelection?(Self.makeTextSelection(from: selection, document: doc))
    }

    private static func makeTextSelection(from selection: PDFSelection, document: PDFDocument) -> MacPDFTextSelection? {
        var segments: [StandalonePDFTextSegment] = []
        var context = ""
        for page in selection.pages {
            let pageIndex = document.index(for: page)
            guard pageIndex >= 0, pageIndex < document.pageCount else { continue }
            let pageString = (page.string ?? "") as NSString
            let count = selection.numberOfTextRanges(on: page)
            guard count > 0, pageString.length > 0 else { continue }
            for rangeIndex in 0..<count {
                let raw = selection.range(at: rangeIndex, on: page)
                guard raw.location != NSNotFound, raw.location >= 0, raw.length > 0 else { continue }
                let start = min(max(raw.location, 0), pageString.length)
                let end = min(max(raw.location + raw.length, start), pageString.length)
                guard end > start else { continue }
                let range = NSRange(location: start, length: end - start)
                let quote = pageString.substring(with: range)
                guard !quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                let prefixStart = max(0, start - 80)
                let prefix = normalizeContext(pageString.substring(with: NSRange(location: prefixStart, length: start - prefixStart)))
                let suffixEnd = min(pageString.length, end + 80)
                let suffix = normalizeContext(pageString.substring(with: NSRange(location: end, length: suffixEnd - end)))
                segments.append(StandalonePDFTextSegment(pageIndex: pageIndex, quote: quote, prefix: prefix,
                                                         suffix: suffix, location: start, length: range.length))
                if context.isEmpty {
                    let contextStart = max(0, start - 800)
                    let contextEnd = min(pageString.length, end + 800)
                    let normalized = normalizeContext(pageString.substring(
                        with: NSRange(location: contextStart, length: contextEnd - contextStart)))
                    context = normalized.count > 1_800 ? String(normalized.prefix(1_800)) + "…" : normalized
                }
            }
        }
        guard let first = segments.first else { return nil }
        return MacPDFTextSelection(segments: segments, context: context, pageIndex: first.pageIndex)
    }

    private static func normalizeContext(_ value: String) -> String {
        value.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@MainActor
final class MacPDFOverlayView: NSView {
    weak var pdfView: PDFView?
    var snapshot = MacPDFOverlaySnapshot() {
        didSet { if oldValue != snapshot { needsDisplay = true } }
    }
    var captureMode = false {
        didSet {
            guard oldValue != captureMode else { return }
            if !captureMode { clearDrag() }
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
    }

    var onPinClick: ((UUID) -> Void)?
    var onTagAction: (() -> Void)?
    var onCancelCapture: (() -> Void)?
    var onCapture: ((Int, StandalonePDFRect, String?, Data?) -> Void)?
    var onTooSmall: (() -> Void)?

    private var dragStart: CGPoint?
    private var dragCurrent: CGPoint?
    private var dragPage: PDFPage?
    private var dragPageIndex: Int?
    private var dragPageRect: CGRect?
    private var pinHitRects: [(id: UUID, rect: CGRect)] = []
    private var tagActionHitRect: CGRect?

    override var isFlipped: Bool { pdfView?.isFlipped ?? true }
    override var acceptsFirstResponder: Bool { captureMode }
    override var isOpaque: Bool { false }

    func dragReset() {
        clearDrag()
        needsDisplay = true
    }

    private func clearDrag() {
        dragStart = nil
        dragCurrent = nil
        dragPage = nil
        dragPageIndex = nil
        dragPageRect = nil
    }

    override func resetCursorRects() {
        guard captureMode else { return }
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview.map { convert(point, from: $0) } ?? point
        guard bounds.contains(local) else { return nil }
        if captureMode { return self }
        if pinHitRects.contains(where: { $0.rect.contains(local) }) { return self }
        if let rect = tagActionHitRect, rect.contains(local) { return self }
        return nil
    }

    override func keyDown(with event: NSEvent) {
        if captureMode, event.keyCode == 53 {
            onCancelCapture?()
            return
        }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if captureMode {
            window?.makeFirstResponder(self)
            guard let pdfView, let doc = pdfView.document,
                  let page = pdfView.page(for: point, nearest: false) else { return }
            let pageIndex = doc.index(for: page)
            guard pageIndex >= 0, pageIndex < doc.pageCount else { return }
            let pageRect = pdfView.convert(page.bounds(for: .mediaBox), from: page)
            guard pageRect.width > 1, pageRect.height > 1 else { return }
            let clamped = clamp(point, to: pageRect)
            dragStart = clamped
            dragCurrent = clamped
            dragPage = page
            dragPageIndex = pageIndex
            dragPageRect = pageRect
            needsDisplay = true
            return
        }
        if let hit = pinHitRects.first(where: { $0.rect.contains(point) }) {
            onPinClick?(hit.id)
            return
        }
        if let rect = tagActionHitRect, rect.contains(point) {
            onTagAction?()
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard captureMode, dragStart != nil, let pageRect = dragPageRect else { return }
        let point = convert(event.locationInWindow, from: nil)
        dragCurrent = clamp(point, to: pageRect)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard captureMode, let start = dragStart, let page = dragPage,
              let pageIndex = dragPageIndex, let pageRect = dragPageRect, let pdfView else { return }
        let point = clamp(convert(event.locationInWindow, from: nil), to: pageRect)
        let selection = CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
                               width: abs(point.x - start.x), height: abs(point.y - start.y))
            .intersection(pageRect)
        clearDrag()
        needsDisplay = true
        guard !selection.isNull, selection.width >= 14, selection.height >= 14,
              let normalized = StandalonePDFRect.normalize(selection: selection, in: pageRect, flipped: isFlipped) else {
            onTooSmall?()
            return
        }
        let pageRectCoordinates = pdfView.convert(selection, to: page)
        let pdfSelection = page.selection(for: pageRectCoordinates)
        let quote = MacPDFImageRenderer.quote(page: page, selection: pdfSelection)
        let thumbnail = MacPDFImageRenderer.thumbnailOnly(page: page, rect: normalized)
        onCapture?(pageIndex, normalized, quote, thumbnail)
    }

    override func scrollWheel(with event: NSEvent) {
        if captureMode { return }
        super.scrollWheel(with: event)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        pinHitRects = []
        tagActionHitRect = nil
        guard let pdfView, let doc = pdfView.document else { return }

        if captureMode {
            drawDragOverlay(in: ctx)
            return
        }

        let ink = NSColor(StudyAppearance.appInk)
        let inkStrong = NSColor(StudyAppearance.appInkStrong)
        let muted = NSColor(StudyAppearance.appMuted)
        let accent = NSColor(StudyAppearance.appAccent)
        let accentStrong = NSColor(StudyAppearance.appAccentStrong)
        let accentSoft = NSColor(StudyAppearance.appAccentSoft)
        let accentLine = NSColor(StudyAppearance.appAccentLine)
        let paper = NSColor(StudyAppearance.macPanelCard)
        let paperOpaque = NSColor(StudyAppearance.macPaper)
        let hair = NSColor(StudyAppearance.macHair)
        let accentText = NSColor(StudyAppearance.appAccent)
        _ = ink

        let activeID = snapshot.selectedRecordID
        let pageRects: [Int: CGRect] = Dictionary(uniqueKeysWithValues: (0..<doc.pageCount).compactMap { index in
            guard let page = doc.page(at: index) else { return nil }
            let rect = pdfView.convert(page.bounds(for: .mediaBox), from: page)
            return (index, rect)
        })

        drawTextAnnotations(document: doc, pageRects: pageRects)

        var drawOrder: [(index: Int, record: MacPDFOverlaySnapshot.Record)] = []
        for (index, record) in snapshot.records.enumerated() {
            guard record.id != activeID else { continue }
            drawOrder.append((index, record))
        }
        if let activeIndex = snapshot.records.firstIndex(where: { $0.id == activeID }) {
            drawOrder.append((activeIndex, snapshot.records[activeIndex]))
        }

        for (index, record) in drawOrder {
            guard let pageRect = pageRects[record.pageIndex], pageRect.intersects(bounds),
                  pageRect.width > 1, pageRect.height > 1 else { continue }
            let rect = toVisual(record.rect.viewRect(in: pageRect, flipped: isFlipped))
            guard rect.width > 0, rect.height > 0 else { continue }
            let page = toVisual(pageRect)
            let pinSize: CGFloat = 19
            let pinX = clamp(rect.maxX - 6, min: page.minX + 2, max: max(page.minX + 2, page.maxX - pinSize - 2))
            let pinTop = clamp(rect.minY - 7, min: page.minY + 2, max: max(page.minY + 2, page.maxY - pinSize - 2))
            let pinRect = toView(CGRect(x: pinX, y: pinTop, width: pinSize, height: pinSize))
            let active = record.id == activeID
            drawPin(number: index + 1, in: pinRect, active: active, fill: active ? inkStrong : accentStrong,
                    foreground: active ? paperOpaque : paperOpaque, border: paperOpaque)
            pinHitRects.append((record.id, pinRect.insetBy(dx: -2, dy: -2)))
        }

        if let draft = snapshot.draft, let pageRect = pageRects[draft.pageIndex] {
            let rect = draft.rect.viewRect(in: pageRect, flipped: isFlipped)
            drawSelectionBox(rect: rect, pageRect: pageRect, accent: accentStrong, accentLine: accentLine,
                             paper: paperOpaque, padded: true, handles: true)
            drawLabel(text: "新截图 · 第 \(draft.pageIndex + 1) 页", anchorRect: paddedBox(rect, in: pageRect),
                      pageRect: pageRect, accent: accent, accentText: accentText, inkStrong: inkStrong,
                      paper: paper, hair: hair, accentSoft: accentSoft, actionTitle: nil)
        } else if let activeID, let index = snapshot.records.firstIndex(where: { $0.id == activeID }) {
            let record = snapshot.records[index]
            if let pageRect = pageRects[record.pageIndex] {
                let rect = record.rect.viewRect(in: pageRect, flipped: isFlipped)
                drawSelectionBox(rect: rect, pageRect: pageRect, accent: accent,
                                 accentLine: accentLine, paper: paperOpaque, padded: true, handles: true)
                let box = paddedBox(rect, in: pageRect)
                let label: String
                let action: String?
                if snapshot.panelTab == .ai {
                    label = "截图区域 · 第 \(record.pageIndex + 1) 页"
                    action = nil
                } else {
                    label = "第 \(record.pageIndex + 1) 页 · \(MacPDFWorkspace.shortTime(record.createdAt)) 提问"
                    action = "查看回答"
                }
                drawLabel(text: label, anchorRect: box, pageRect: pageRect, accent: accent,
                          accentText: accentText, inkStrong: inkStrong, paper: paper, hair: hair,
                          accentSoft: accentSoft, actionTitle: action)
            }
        }
        _ = (muted, accentLine, hair, inkStrong)
    }

    private func drawTextAnnotations(document: PDFDocument, pageRects: [Int: CGRect]) {
        guard !snapshot.textAnnotations.isEmpty, let pdfView else { return }
        for annotation in snapshot.textAnnotations {
            let selected = annotation.id == snapshot.selectedAnnotationID
            let baseColor = NSColor(hex: annotation.color) ?? NSColor.systemYellow
            for segment in annotation.segments {
                guard let pageRect = pageRects[segment.pageIndex], pageRect.intersects(bounds),
                      let page = document.page(at: segment.pageIndex) else { continue }
                let pageString = (page.string ?? "") as NSString
                guard segment.location >= 0, segment.length > 0,
                      segment.location + segment.length <= pageString.length,
                      let selection = page.selection(for: NSRange(location: segment.location, length: segment.length))
                else { continue }
                let lines = selection.selectionsByLine()
                for line in lines {
                    let raw = line.bounds(for: page)
                    guard !raw.isEmpty, raw.width > 0.5, raw.height > 0.5 else { continue }
                    let rect = pdfView.convert(raw, from: page)
                    guard rect.width > 0.5, rect.height > 0.5 else { continue }
                    switch annotation.style {
                    case .highlight:
                        let padded = rect.insetBy(dx: -0.6, dy: -0.2)
                        let path = NSBezierPath(roundedRect: padded, xRadius: 1.6, yRadius: 1.6)
                        baseColor.withAlphaComponent(selected ? 0.44 : 0.30).setFill()
                        path.fill()
                        if selected {
                            baseColor.withAlphaComponent(0.82).setStroke()
                            path.lineWidth = 1
                            path.stroke()
                        }
                    case .underline:
                        let visual = toVisual(rect)
                        let thickness: CGFloat = selected ? 2.2 : 1.5
                        let underline = toView(CGRect(x: visual.minX, y: visual.maxY - thickness,
                                                      width: visual.width, height: thickness))
                        let path = NSBezierPath(roundedRect: underline, xRadius: thickness / 2, yRadius: thickness / 2)
                        baseColor.withAlphaComponent(selected ? 1.0 : 0.85).setFill()
                        path.fill()
                    }
                }
            }
        }
    }

    private func drawDragOverlay(in ctx: CGContext) {
        guard let start = dragStart, let current = dragCurrent, let pageRect = dragPageRect else { return }
        let selection = CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
                               width: abs(current.x - start.x), height: abs(current.y - start.y))
            .intersection(pageRect)
        guard !selection.isNull, selection.width > 0.5, selection.height > 0.5 else { return }
        let accent = NSColor(StudyAppearance.appAccentStrong)
        drawDimMask(outside: selection, within: pageRect, alpha: 0.11)
        ctx.saveGState()
        let path = CGPath(roundedRect: selection, cornerWidth: 2, cornerHeight: 2, transform: nil)
        ctx.addPath(path)
        ctx.setFillColor(accent.withAlphaComponent(0.13).cgColor)
        ctx.fillPath()
        ctx.addPath(path)
        ctx.setStrokeColor(accent.cgColor)
        ctx.setLineWidth(1.5)
        ctx.setLineDash(phase: 0, lengths: [5, 4])
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func paddedBox(_ rect: CGRect, in pageRect: CGRect) -> CGRect {
        let pad: CGFloat = 7
        let r = toVisual(rect), p = toVisual(pageRect)
        let left = max(p.minX + 3, r.minX - pad)
        let right = min(p.maxX - 3, r.maxX + pad)
        let top = max(p.minY + 3, r.minY - pad)
        let bottom = min(p.maxY - 3, r.maxY + pad)
        return toView(CGRect(x: left, y: top, width: max(10, right - left), height: max(10, bottom - top)))
    }

    private func drawSelectionBox(rect: CGRect, pageRect: CGRect, accent: NSColor, accentLine: NSColor,
                                  paper: NSColor, padded: Bool, handles: Bool) {
        let box = padded ? paddedBox(rect, in: pageRect) : rect
        drawDimMask(outside: box, within: pageRect, alpha: 0.13)
        NSGraphicsContext.saveGraphicsState()
        let path = NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3)
        path.lineWidth = 1.5
        accent.setStroke()
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()
        guard handles else { return }
        let size: CGFloat = 8
        let boxV = toVisual(box)
        let corners = [
            CGPoint(x: boxV.minX, y: boxV.minY),
            CGPoint(x: boxV.maxX, y: boxV.minY),
            CGPoint(x: boxV.minX, y: boxV.maxY),
            CGPoint(x: boxV.maxX, y: boxV.maxY),
        ]
        for point in corners {
            let hRect = toView(CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size))
            let handlePath = NSBezierPath(roundedRect: hRect, xRadius: 2, yRadius: 2)
            paper.setFill()
            handlePath.fill()
            accent.setStroke()
            handlePath.lineWidth = 1.5
            handlePath.stroke()
        }
    }

    private func drawPin(number: Int, in rect: CGRect, active: Bool, fill: NSColor,
                         foreground: NSColor, border: NSColor) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 6, color: NSColor.black.withAlphaComponent(0.26).cgColor)
        let oval = NSBezierPath(ovalIn: rect)
        fill.setFill()
        oval.fill()
        ctx.restoreGState()
        let stroke = NSBezierPath(ovalIn: rect.insetBy(dx: 0.75, dy: 0.75))
        stroke.lineWidth = 1.5
        border.setStroke()
        stroke.stroke()
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .bold)
        let text = NSAttributedString(string: String(number), attributes: [
            .font: font, .foregroundColor: foreground,
        ])
        let size = text.size()
        let origin = CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2)
        text.draw(at: origin)
    }

    private func drawLabel(text: String, anchorRect: CGRect, pageRect: CGRect, accent: NSColor,
                           accentText: NSColor, inkStrong: NSColor, paper: NSColor, hair: NSColor,
                           accentSoft: NSColor, actionTitle: String?) {
        let tagFont = NSFont.systemFont(ofSize: 9.8, weight: .semibold)
        let actionFont = NSFont.systemFont(ofSize: 9.2, weight: .semibold)
        let textColor = NSColor(StudyAppearance.appInk)
        let attributes: [NSAttributedString.Key: Any] = [.font: tagFont, .foregroundColor: textColor]
        let textString = NSAttributedString(string: text, attributes: attributes)
        let textSize = textString.size()
        let iconSize: CGFloat = 11
        let hPad: CGFloat = 6
        let iconGap: CGFloat = 5
        let actionPadH: CGFloat = 5
        let actionGap: CGFloat = 4
        let actionSize: CGSize? = actionTitle.map { title in
            let s = NSAttributedString(string: title, attributes: [.font: actionFont])
            return CGSize(width: s.size().width + actionPadH * 2, height: s.size().height + 3)
        }
        let baseWidth = hPad + iconSize + iconGap + textSize.width + hPad
        let totalWidth = baseWidth + (actionSize.map { actionGap + $0.width } ?? 0)
        let height: CGFloat = 21

        let anchor = toVisual(anchorRect)
        let page = toVisual(pageRect)
        let aboveTop = anchor.minY - 7 - height
        let useAbove = aboveTop >= page.minY + 2
        let top = useAbove ? aboveTop : anchor.maxY + 7
        let maxX = max(page.minX + 4, page.maxX - totalWidth - 4)
        let originX = clamp(anchor.minX, min: page.minX + 4, max: maxX)
        let tagRect = toView(CGRect(x: originX, y: top, width: totalWidth, height: height))

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
        shadow.shadowBlurRadius = 8
        shadow.shadowOffset = CGSize(width: 0, height: -3)
        shadow.set()
        let rounded = NSBezierPath(roundedRect: tagRect, xRadius: 8, yRadius: 8)
        paper.setFill()
        rounded.fill()
        NSGraphicsContext.restoreGraphicsState()
        let border = NSBezierPath(roundedRect: tagRect.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        border.lineWidth = 1
        accent.withAlphaComponent(0.26).setStroke()
        border.stroke()

        let iconRect = toView(CGRect(x: originX + hPad, y: top + (height - iconSize) / 2, width: iconSize, height: iconSize))
        if let icon = Self.symbol("crop", pointSize: 10, weight: .medium, color: accentText) {
            icon.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        let textRect = toView(CGRect(x: originX + hPad + iconSize + iconGap,
                                     y: top + (height - textSize.height) / 2,
                                     width: textSize.width + 1, height: textSize.height))
        textString.draw(in: textRect)
        if let actionTitle, let actionSize {
            let actionRect = toView(CGRect(x: originX + baseWidth + actionGap,
                                           y: top + (height - actionSize.height) / 2,
                                           width: actionSize.width, height: actionSize.height))
            let pill = NSBezierPath(roundedRect: actionRect, xRadius: 5, yRadius: 5)
            NSColor(StudyAppearance.appAccentStrong).withAlphaComponent(0.12).setFill()
            pill.fill()
            let attr = NSAttributedString(string: actionTitle, attributes: [
                .font: actionFont, .foregroundColor: accentText,
            ])
            let s = attr.size()
            attr.draw(at: CGPoint(x: actionRect.midX - s.width / 2, y: actionRect.midY - s.height / 2))
            tagActionHitRect = actionRect.insetBy(dx: -2, dy: -2)
        }
    }

    private static func symbol(_ name: String, pointSize: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSImage? {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        return base.withSymbolConfiguration(config)
    }

    private func drawDimMask(outside cut: CGRect, within boundsRect: CGRect, alpha: CGFloat) {
        let path = NSBezierPath(rect: boundsRect)
        path.appendRect(cut)
        path.windingRule = .evenOdd
        NSColor(srgbRed: 0.035, green: 0.09, blue: 0.07, alpha: alpha).setFill()
        path.fill()
    }

    private func clamp(_ point: CGPoint, to rect: CGRect) -> CGPoint {
        CGPoint(x: min(max(point.x, rect.minX), rect.maxX),
                y: min(max(point.y, rect.minY), rect.maxY))
    }

    private func clamp(_ value: CGFloat, min lower: CGFloat, max upper: CGFloat) -> CGFloat {
        Swift.max(lower, Swift.min(upper, value))
    }

    /// 视图坐标与“视觉坐标”（左上原点、向下 y 增大）互换；非 flipped 视图需要垂直翻转。
    private func toVisual(_ rect: CGRect) -> CGRect {
        isFlipped ? rect : CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }

    private func toView(_ rect: CGRect) -> CGRect {
        isFlipped ? rect : CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }
}

private extension NSColor {
    convenience init?(hex: String) {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6, let number = UInt32(value, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((number >> 16) & 0xFF) / 255,
                  green: CGFloat((number >> 8) & 0xFF) / 255,
                  blue: CGFloat(number & 0xFF) / 255,
                  alpha: 1)
    }
}
