import SwiftUI
import LearningCore

struct MacReaderSettingsView: View {
    private static let customWidthTag = -1.0
    private static let widthPresets: [(id: Double, title: String)] = [
        (26, "较窄"), (30, "适中"), (34, "较宽")
    ]

    @State private var fontScale: Double
    @State private var lineHeight: Double
    @State private var width: Double
    @State private var widthSelection: Double
    @State private var isEditing = false
    @State private var pendingCommit: Task<Void, Never>?
    @AppStorage(MacPDFWorkspace.pageSuggestionsAutoRefreshKey) private var pageSuggestionsAutoRefresh = true

    var onChange: () -> Void = {}

    init() {
        let defaults = UserDefaults.standard
        let fallback = ReaderTypography.platformDefaults
        let scale = defaults.object(forKey: "readerFontScale") as? Double ?? fallback.scale
        let spacing = defaults.object(forKey: "readerLineHeight") as? Double ?? fallback.lineHeight
        let readingWidth = defaults.object(forKey: "readerWidth") as? Double ?? fallback.width
        _fontScale = State(initialValue: min(max(scale, 0.8), 1.4))
        _lineHeight = State(initialValue: min(max(spacing, 1.5), 2.2))
        _width = State(initialValue: min(max(readingWidth, 24), 42))
        _widthSelection = State(initialValue: Self.selection(for: readingWidth))
    }

    var body: some View {
        Form {
            Section("正文") {
                LabeledContent("字号") {
                    HStack(spacing: 10) {
                        Slider(value: $fontScale, in: ReaderTypography.fontScaleRange, step: 0.05) { editing in
                            handleEditing(editing)
                        }
                        Text("\(Int((fontScale * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                LabeledContent("行距") {
                    HStack(spacing: 10) {
                        Slider(value: $lineHeight, in: ReaderTypography.lineHeightRange, step: 0.05) { editing in
                            handleEditing(editing)
                        }
                        Text(String(format: "%.2f", lineHeight))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Text("版心宽度")
                        Spacer(minLength: 0)
                        Text(widthDescription)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Picker("版心宽度预设", selection: $widthSelection) {
                        ForEach(Self.widthPresets, id: \.id) { preset in
                            Text(preset.title).tag(preset.id)
                        }
                        Text("自定义").tag(Self.customWidthTag)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .onChange(of: widthSelection) { _, value in
                        guard value > 0, abs(width - value) > 0.001 else { return }
                        width = value
                    }
                    HStack(spacing: 10) {
                        Text("精调")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 38, alignment: .leading)
                        Slider(value: $width, in: ReaderTypography.macWidthRange, step: 1) { editing in
                            handleEditing(editing)
                        }
                        Text("\(Int(width))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            }
            Section("PDF 阅读") {
                Toggle("自动刷新「读 PDF 时可以这样问」", isOn: $pageSuggestionsAutoRefresh)
                Text("关闭后不再随翻页自动请求新建议，已生成的问题仍会保留；可在右侧建议栏点「换一组」手动刷新。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("预览") {
                ReaderAppearancePreview(typography: .init(scale: fontScale, lineHeight: lineHeight, width: width))
                    .frame(height: 320)
                    .clipShape(RoundedRectangle(cornerRadius: StudyAppearance.radiusControl))
                    .overlay(RoundedRectangle(cornerRadius: StudyAppearance.radiusControl).stroke(StudyAppearance.separator))
            }
            Section {
                Button("恢复默认") { restoreDefaults() }
            }
        }
        .formStyle(.grouped)
        .macSettingsChrome()
        .frame(minWidth: 420)
        .onChange(of: fontScale) { _, _ in
            scheduleCommit()
        }
        .onChange(of: lineHeight) { _, _ in
            scheduleCommit()
        }
        .onChange(of: width) { _, value in
            let selection = Self.selection(for: value)
            if widthSelection != selection { widthSelection = selection }
            scheduleCommit()
        }
        .onReceive(NotificationCenter.default.publisher(for: ReaderTypographySettings.didChangeNotification)) { _ in
            guard !isEditing else { return }
            syncFromStored()
        }
        .onDisappear {
            pendingCommit?.cancel()
            pendingCommit = nil
            commit()
        }
    }

    private static func selection(for width: Double) -> Double {
        widthPresets.first(where: { abs($0.id - width) < 0.5 })?.id ?? customWidthTag
    }

    private var widthDescription: String {
        let pixels = Int((width * 16).rounded())
        if let preset = Self.widthPresets.first(where: { $0.id == widthSelection }) {
            return "\(preset.title) · \(Int(width.rounded())) rem（约 \(pixels) px）"
        }
        return "自定义 \(Int(width.rounded())) rem（约 \(pixels) px）"
    }

    private func handleEditing(_ editing: Bool) {
        isEditing = editing
        if editing {
            pendingCommit?.cancel()
            pendingCommit = nil
        } else {
            commit()
        }
    }

    private func scheduleCommit() {
        guard !isEditing else { return }
        pendingCommit?.cancel()
        pendingCommit = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, !isEditing else { return }
            commit()
        }
    }

    private func commit() {
        pendingCommit?.cancel()
        pendingCommit = nil
        let normalized = ReaderTypography(scale: fontScale, lineHeight: lineHeight, width: width).normalized
        widthSelection = Self.selection(for: normalized.width)
        guard normalized != ReaderTypographySettings.load() else { return }
        ReaderTypographySettings.save(normalized)
        ReaderTypographySettings.postDidChange()
        onChange()
    }

    private func syncFromStored() {
        let stored = ReaderTypographySettings.load()
        if abs(stored.scale - fontScale) > 0.0001 { fontScale = stored.scale }
        if abs(stored.lineHeight - lineHeight) > 0.0001 { lineHeight = stored.lineHeight }
        if abs(stored.width - width) > 0.0001 { width = stored.width }
        let selection = Self.selection(for: stored.width)
        if widthSelection != selection { widthSelection = selection }
    }

    private func restoreDefaults() {
        let defaults = ReaderTypography.platformDefaults
        fontScale = defaults.scale
        lineHeight = defaults.lineHeight
        width = defaults.width
        widthSelection = Self.selection(for: defaults.width)
        commit()
    }
}
