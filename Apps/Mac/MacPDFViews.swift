import SwiftUI
import AppKit
import AICore
import LearningCore

// MARK: - Sidebar

struct MacPDFSidebarView: View {
    @ObservedObject var pdf: MacPDFWorkspace

    var body: some View {
        VStack(spacing: 0) {
            Button {
                pdf.choosePDF()
            } label: {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(StudyAppearance.accentSurface)
                        Image(systemName: "doc.badge.plus")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(StudyAppearance.accentText)
                    }
                    .frame(width: 20, height: 20)
                    Text("打开 PDF…")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(StudyAppearance.accentText)
                    Spacer(minLength: 0)
                    Text("⌘O")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(StudyAppearance.appMuted)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(StudyAppearance.appChip, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .padding(.horizontal, 9)
                .frame(height: 36)
                .background(StudyAppearance.appAccentSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(StudyAppearance.appAccentLine, lineWidth: 1)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 8)
            .padding(.top, 10)
            .help("打开本地单文件 PDF（⌘O）")

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    sectionLabel("最近打开")
                    if pdf.library.files.isEmpty {
                        Text("还没有打开过 PDF")
                            .font(.system(size: 10.5))
                            .foregroundStyle(StudyAppearance.appMuted)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                    } else {
                        VStack(spacing: 3) {
                            ForEach(pdf.library.files) { file in
                                MacPDFRecentRow(pdf: pdf, file: file)
                            }
                        }
                    }
                    sectionLabel("当前文件")
                    if let file = pdf.file {
                        MacPDFFileCard(pdf: pdf, file: file)
                    } else {
                        Text("打开一份 PDF 后会显示页数、阅读位置和提问记录。")
                            .font(.system(size: 10.5))
                            .lineSpacing(2.5)
                            .foregroundStyle(StudyAppearance.appMuted)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
            .scrollIndicators(.hidden)

            if let file = pdf.file {
                footer(file)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                StudyAppearance.macSidebar
            }
        }
        .overlay(alignment: .trailing) {
            Rectangle().fill(StudyAppearance.macHair).frame(width: 1)
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(StudyAppearance.appMuted)
            .padding(.horizontal, 9)
            .padding(.top, 15)
            .padding(.bottom, 5)
    }

    private func footer(_ file: StandalonePDFFile) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(StudyAppearance.appAccent)
                .frame(width: 6, height: 6)
            Text("已记住 · 第 \(pdf.currentPageNumber) 页")
                .font(.system(size: 11))
                .foregroundStyle(StudyAppearance.appMuted)
                .lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "pin")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(StudyAppearance.appMuted)
                .opacity(0.6)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 11)
        .overlay(alignment: .top) {
            Rectangle().fill(StudyAppearance.macHair).frame(height: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("已记住，第 \(pdf.currentPageNumber) 页")
        .help("阅读位置自动保存在本机")
    }
}

private struct MacPDFRecentRow: View {
    @ObservedObject var pdf: MacPDFWorkspace
    let file: StandalonePDFFile
    @State private var hovering = false

    private var active: Bool { pdf.activeFileID == file.id }

    private var meta: String {
        if active {
            return "\(file.pageCount) 页 · 读到第 \(min(max(pdf.currentPageIndex, 0), max(pdf.pageCount - 1, 0)) + 1) 页"
        }
        return "\(file.pageCount) 页 · \(MacPDFWorkspace.relativeTime(file.openedAt))"
    }

    var body: some View {
        Button {
            switchTo()
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "doc.text")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(active ? StudyAppearance.accentText : StudyAppearance.appMuted)
                    .frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.displayName)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(active ? StudyAppearance.accentText : StudyAppearance.appInk)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(meta)
                        .font(.system(size: 9.8))
                        .foregroundStyle(StudyAppearance.appMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(background, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(active ? StudyAppearance.appAccentLine : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(file.sourcePath)
        .contextMenu {
            Button("在访达中显示") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.sourcePath)])
            }
            Divider()
            Button("从最近打开移除", role: .destructive) {
                pdf.removeRecent(file.id)
            }
        }
    }

    private var background: Color {
        if active { return StudyAppearance.appAccentSoft }
        if hovering { return StudyAppearance.appChip }
        return .clear
    }

    private func switchTo() {
        guard pdf.activeFileID != file.id else { return }
        pdf.activate(fileID: file.id)
        if pdf.activeFileID == file.id, pdf.document != nil {
            pdf.showToast("已记住并切换到「\(file.displayName)」")
        }
    }
}

private struct MacPDFFileCard: View {
    @ObservedObject var pdf: MacPDFWorkspace
    let file: StandalonePDFFile

    var body: some View {
        VStack(spacing: 7) {
            kv("本地文件", "\(pdf.pageCount) 页 · \(file.displayFileSize ?? "—")")
            kv("阅读位置", "第 \(pdf.currentPageNumber) 页")
            kv("提问记录", "\(file.records.count) 处")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(StudyAppearance.macPanelCard.opacity(0.76),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
        )
    }

    private func kv(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(StudyAppearance.appMuted)
            Spacer(minLength: 0)
            Text(value)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(StudyAppearance.appInk)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

// MARK: - Reader area

struct MacPDFReaderArea: View {
    @ObservedObject var pdf: MacPDFWorkspace
    var onExplainSelection: () -> Void = {}
    var onContextualSelection: () -> Void = {}

    var body: some View {
        ZStack {
            StudyAppearance.macCanvas
                .ignoresSafeArea()
            if pdf.document != nil, pdf.file != nil {
                MacPDFReaderView(pdf: pdf)
                if pdf.captureMode {
                    captureHint
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, 10)
                        .transition(.opacity)
                        .zIndex(8)
                }
                if pdf.annotationMode, !pdf.captureMode {
                    MacPDFAnnotationModeToolbar(pdf: pdf)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, 10)
                        .padding(.horizontal, 14)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                        .zIndex(8)
                }
                if let selection = pdf.textSelection, !pdf.captureMode, !pdf.annotationMode {
                    MacPDFSelectionToolbar(pdf: pdf, selection: selection,
                                           onExplain: onExplainSelection,
                                           onContextual: onContextualSelection)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, 10)
                        .padding(.horizontal, 14)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                        .zIndex(8)
                }
                if let toast = pdf.toast {
                    toastView(toast)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 38)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                        .zIndex(9)
                }
                MacPDFProgressOverlay(pdf: pdf)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .zIndex(6)
            } else if let file = pdf.file {
                openFailure(file)
            } else {
                emptyState
            }
        }
        .animation(.easeOut(duration: 0.18), value: pdf.captureMode)
        .animation(.easeOut(duration: 0.18), value: pdf.annotationMode)
        .animation(.easeOut(duration: 0.18), value: pdf.textSelection != nil)
        .animation(.easeOut(duration: 0.18), value: pdf.toast?.id)
    }

    private var captureHint: some View {
        HStack(spacing: 6) {
            Image(systemName: "crop")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(StudyAppearance.appAccent)
            Text("在页面上按住并拖动，框选要问 AI 的区域")
                .font(.system(size: 10.8, weight: .medium))
                .foregroundStyle(StudyAppearance.appInk)
            Text("Esc")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(StudyAppearance.appMuted)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(StudyAppearance.appChip, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text("取消")
                .font(.system(size: 10.8))
                .foregroundStyle(StudyAppearance.appMuted)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(StudyAppearance.glassStrong, in: Capsule())
        .overlay(Capsule().strokeBorder(StudyAppearance.macHair, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.14), radius: 8, x: 0, y: 3)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }

    private func toastView(_ toast: MacPDFToast) -> some View {
        HStack(spacing: 8) {
            Text(toast.message)
                .font(.system(size: 10.8))
                .foregroundStyle(StudyAppearance.appInk)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if toast.allowsUndo {
                Button("撤销") { pdf.undoDeletion() }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.8, weight: .semibold))
                    .foregroundStyle(StudyAppearance.accentText)
                    .padding(.horizontal, 7)
                    .frame(height: 22)
                    .background(StudyAppearance.appAccentSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .contentShape(Rectangle())
                    .help("恢复刚刚删除的内容")
                    .accessibilityLabel("撤销删除")
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(StudyAppearance.macPanelCard, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(StudyAppearance.macHair, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.16), radius: 9, x: 0, y: 3)
        .padding(.horizontal, 24)
        .allowsHitTesting(toast.allowsUndo)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("打开一份本地 PDF", systemImage: "doc.richtext")
        } description: {
            Text("不用先建课程仓库。知序会记住打开的文件和读到第几页；在页面上框选任意区域，就能截图问 AI。")
        } actions: {
            Button("打开 PDF…") { pdf.choosePDF() }
                .buttonStyle(MacCompactPrimaryButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func openFailure(_ file: StandalonePDFFile) -> some View {
        ContentUnavailableView {
            Label("无法打开「\(file.displayName)」", systemImage: "exclamationmark.triangle")
        } description: {
            Text(pdf.openError ?? "原文件可能已被移动、重命名或删除。重新选择这份 PDF 即可恢复阅读位置与提问记录。")
        } actions: {
            HStack(spacing: 10) {
                Button("重新选择 PDF…") { pdf.choosePDF() }
                    .buttonStyle(MacCompactPrimaryButtonStyle())
                Button("重试") { pdf.activate(fileID: file.id) }
                Button("从最近打开移除", role: .destructive) { pdf.removeRecent(file.id) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct MacPDFSelectionToolbar: View {
    @ObservedObject var pdf: MacPDFWorkspace
    let selection: MacPDFTextSelection
    let onExplain: () -> Void
    let onContextual: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "text.quote")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(StudyAppearance.appAccent)
                    .padding(.top, 1)
                Text(selection.preview)
                    .font(.system(size: 11.2, weight: .medium))
                    .foregroundStyle(StudyAppearance.appInkStrong)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text("第 \(selection.pageIndex + 1) 页")
                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(StudyAppearance.appMuted)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(StudyAppearance.appChip, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                Button {
                    pdf.clearTextSelection()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(StudyAppearance.appMuted)
                        .frame(width: 20, height: 20)
                        .background(StudyAppearance.appChip, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("取消选中")
                .accessibilityLabel("取消选中")
            }
            HStack(spacing: 5) {
                MacPDFSelectionActionButton(title: "高亮", icon: "highlighter") {
                    _ = pdf.addTextAnnotation(style: .highlight)
                }
                MacPDFSelectionActionButton(title: "下划线", icon: "underline") {
                    _ = pdf.addTextAnnotation(style: .underline)
                }
                MacPDFSelectionActionButton(title: "笔记…", icon: "square.and.pencil") {
                    pdf.beginAnnotationEditorForSelection()
                }
                Rectangle().fill(StudyAppearance.macHair).frame(width: 1, height: 16)
                    .padding(.horizontal, 1)
                MacPDFSelectionActionButton(title: "讲一讲", icon: "sparkles", action: onExplain)
                MacPDFSelectionActionButton(title: "语境理解", icon: "magnifyingglass", action: onContextual)
                    .help("用低推理结合上下文解释所选文字（⌥⌘T）")
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: 470, alignment: .leading)
        .background(StudyAppearance.macPanelCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.16), radius: 12, x: 0, y: 4)
    }
}

private struct MacPDFSelectionActionButton: View {
    let title: String
    let icon: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.8, weight: .semibold))
            }
            .foregroundStyle(hovering ? StudyAppearance.accentText : StudyAppearance.appInk)
            .padding(.horizontal, 8)
            .frame(height: 25)
            .background(hovering ? StudyAppearance.appAccentSoftStrong : StudyAppearance.appSurface2,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct MacPDFAnnotationModeToolbar: View {
    @ObservedObject var pdf: MacPDFWorkspace

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "highlighter")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("标注模式")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(StudyAppearance.accentText)
                Rectangle().fill(StudyAppearance.macHair).frame(width: 1, height: 16)
                ForEach(StandalonePDFAnnotationStyle.allCases, id: \.self) { style in
                    Button { pdf.setAnnotationStyle(style) } label: {
                        HStack(spacing: 4) {
                            Image(systemName: style == .highlight ? "highlighter" : "underline")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(style.title)
                                .font(.system(size: 10.8, weight: .semibold))
                        }
                        .foregroundStyle(pdf.annotationStyle == style ? StudyAppearance.accentText : StudyAppearance.appInk)
                        .padding(.horizontal, 8)
                        .frame(height: 25)
                        .background(pdf.annotationStyle == style ? StudyAppearance.appAccentSoftStrong : StudyAppearance.appSurface2,
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("连续\(style.title)（拖选后自动应用）")
                    .accessibilityLabel("标注样式：\(style.title)")
                    .accessibilityValue(pdf.annotationStyle == style ? "当前" : "")
                }
                Rectangle().fill(StudyAppearance.macHair).frame(width: 1, height: 16)
                HStack(spacing: 3) {
                    ForEach(MacPDFWorkspace.annotationPalette, id: \.self) { hex in
                        Button { pdf.setAnnotationColor(hex) } label: {
                            ZStack {
                                Circle()
                                    .fill(Color(hexString: hex))
                                    .frame(width: 14, height: 14)
                                if pdf.annotationColor.uppercased() == hex.uppercased() {
                                    Circle()
                                        .strokeBorder(StudyAppearance.appInkStrong, lineWidth: 1.5)
                                        .frame(width: 20, height: 20)
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 7, weight: .bold))
                                        .foregroundStyle(StudyAppearance.appInkStrong)
                                }
                            }
                            .frame(width: 22, height: 22)
                            .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("使用此颜色")
                        .accessibilityLabel("标注颜色 \(hex)")
                        .accessibilityValue(pdf.annotationColor.uppercased() == hex.uppercased() ? "当前" : "")
                    }
                }
                if pdf.textSelection != nil {
                    Rectangle().fill(StudyAppearance.macHair).frame(width: 1, height: 16)
                    MacPDFSelectionActionButton(title: "标注所选", icon: "checkmark") {
                        _ = pdf.annotateCurrentSelection()
                    }
                    .help("为当前选区应用标注")
                }
                Spacer(minLength: 4)
                Button { pdf.stopAnnotationMode() } label: {
                    HStack(spacing: 4) {
                        Text("退出")
                            .font(.system(size: 10.8, weight: .semibold))
                        Text("Esc")
                            .font(.system(size: 9, weight: .medium))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(StudyAppearance.appChip, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    .foregroundStyle(StudyAppearance.appInk)
                    .padding(.horizontal, 8)
                    .frame(height: 25)
                    .background(StudyAppearance.appSurface2, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("退出标注模式（Esc）")
                .accessibilityLabel("退出标注模式")
            }
            Text("拖选文字或词后松开鼠标即可自动标注，可连续选择；选中文字时也可点「标注所选」。")
                .font(.system(size: 9.8))
                .foregroundStyle(StudyAppearance.appMuted)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .frame(maxWidth: 620, alignment: .leading)
        .background(StudyAppearance.macPanelCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.16), radius: 12, x: 0, y: 4)
    }
}

private struct MacPDFProgressOverlay: View {
    @ObservedObject var pdf: MacPDFWorkspace
    @State private var hovering = false

    private var pageTotal: Int { max(pdf.pageCount, 1) }
    private var fraction: Double {
        min(1, max(0, Double(min(max(pdf.currentPageNumber, 1), pageTotal)) / Double(pageTotal)))
    }
    private var percent: Int { Int((fraction * 100).rounded()) }

    private var label: String {
        let fileName = pdf.file?.displayName ?? "当前文档"
        let title: String
        if let items = pdf.file?.outline?.items, let active = items.last(where: { $0.pageIndex <= pdf.currentPageIndex }) ?? items.first {
            title = active.title
        } else {
            title = fileName
        }
        return "\(title) · 第 \(pdf.currentPageNumber) / \(pageTotal) 页 · \(percent)%"
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
            if hovering {
                Text(label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(StudyAppearance.appInkStrong)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(StudyAppearance.glassStrong, in: Capsule())
                    .overlay(Capsule().strokeBorder(StudyAppearance.glassBorder, lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.12), radius: 8, x: 0, y: 3)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .allowsHitTesting(false)
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(StudyAppearance.appChip)
                    Capsule()
                        .fill(StudyAppearance.appAccentStrong)
                        .frame(width: geometry.size.width * fraction)
                }
            }
            .frame(height: hovering ? 6 : 2)
            .padding(.horizontal, 16)
            .padding(.bottom, 7)
            .animation(.easeOut(duration: 0.18), value: hovering)
            .allowsHitTesting(false)
        }
        .frame(height: 24)
        .animation(.easeOut(duration: 0.18), value: hovering)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("阅读进度")
        .accessibilityValue("第 \(pdf.currentPageNumber) 页，共 \(pageTotal) 页，已读 \(percent)%")
    }
}

// MARK: - Assistant panel

struct MacPDFAssistantPanel: View {
    @ObservedObject var pdf: MacPDFWorkspace
    @ObservedObject var ai: MacAIService
    var onOpenAISettings: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            if pdf.selectionAIActive {
                MacPDFSelectionAIView(pdf: pdf, ai: ai)
            } else {
                header
                switch pdf.panelTab {
                case .ai:
                    MacPDFAIView(pdf: pdf, ai: ai, onOpenAISettings: onOpenAISettings)
                case .records:
                    MacPDFRecordsView(pdf: pdf)
                case .annotations:
                    MacPDFAnnotationsView(pdf: pdf)
                case .outline:
                    MacPDFOutlineView(pdf: pdf, onOpenAISettings: onOpenAISettings)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                StudyAppearance.macPanel
            }
        }
        .overlay(alignment: .leading) {
            Rectangle().fill(StudyAppearance.macHair).frame(width: 1)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("PDF 面板", selection: $pdf.panelTab) {
                Text("AI 问答").tag(MacPDFPanelTab.ai)
                Text(recordTabTitle).tag(MacPDFPanelTab.records)
                Text(annotationTabTitle).tag(MacPDFPanelTab.annotations)
                Text("大纲").tag(MacPDFPanelTab.outline)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack(spacing: 6) {
                Circle()
                    .fill(StudyAppearance.appAccent)
                    .frame(width: 5, height: 5)
                Text(pdf.panelContext)
                    .font(.system(size: 10.5))
                    .foregroundStyle(StudyAppearance.appMuted)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 2)
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, 12)
        .padding(.top, 11)
        .padding(.bottom, 9)
        .overlay(alignment: .bottom) {
            Rectangle().fill(StudyAppearance.macHair).frame(height: 1)
        }
    }

    private var recordTabTitle: String {
        let count = pdf.file?.records.count ?? 0
        return count > 0 ? "提问 \(count)" : "提问"
    }

    private var annotationTabTitle: String {
        let count = pdf.file?.textAnnotations.count ?? 0
        return count > 0 ? "标注 \(count)" : "标注"
    }
}

// MARK: - Selection AI

private struct MacPDFSelectionAIView: View {
    @ObservedObject var pdf: MacPDFWorkspace
    @ObservedObject var ai: MacAIService
    @State private var followUp = ""
    @FocusState private var inputFocused: Bool

    private var conversation: AIConversation? { ai.conversation }
    private var running: Bool { conversation?.running ?? false }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let conversation {
                MacConversationCard(conversation: conversation, context: ai.conversationContext,
                                    onOpenCitation: { _ in })
            } else {
                MacPDFEmptyCard(icon: "sparkles", title: "选区讲解已关闭",
                                message: "在 PDF 中拖选文字，点击浮出的「讲一讲」或「语境理解」即可继续。",
                                buttonTitle: "返回", buttonIcon: "chevron.left",
                                action: { pdf.closeSelectionAI() })
                Spacer(minLength: 0)
            }
            if let issue = ai.issue, conversation == nil {
                Text(issue)
                    .font(.system(size: 10.5))
                    .foregroundStyle(StudyAppearance.warningText)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
            }
            if conversation != nil {
                Divider().overlay(StudyAppearance.macHair)
                composer
            }
        }
        .onAppear { inputFocused = true }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button {
                if let conversation, conversation.running { conversation.stop() }
                pdf.closeSelectionAI()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("返回")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(StudyAppearance.accentText)
                .frame(height: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("返回 PDF 面板")
            Spacer(minLength: 4)
            HStack(spacing: 5) {
                Image(systemName: "sparkles")
                    .font(.system(size: 10, weight: .semibold))
                Text(conversation?.actionTitle ?? "选区讲解")
                    .font(.system(size: 11.2, weight: .semibold))
            }
            .foregroundStyle(StudyAppearance.appInk)
            Spacer(minLength: 4)
            Text(pdf.file.map { String($0.displayName.prefix(12)) } ?? "")
                .font(.system(size: 9.8))
                .foregroundStyle(StudyAppearance.appMuted)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 86, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .overlay(alignment: .bottom) {
            Rectangle().fill(StudyAppearance.macHair).frame(height: 1)
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField("继续追问…", text: $followUp, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(StudyAppearance.appInk)
                .lineLimit(1...4)
                .focused($inputFocused)
                .onSubmit { send() }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(StudyAppearance.appSurface2, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(inputFocused ? StudyAppearance.appAccentLine : StudyAppearance.macHair, lineWidth: 1)
                )
            if running {
                Button {
                    conversation?.stop()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(StudyAppearance.primaryForeground)
                        .frame(width: 30, height: 30)
                        .background(StudyAppearance.appAccentStrong, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("停止生成")
            } else {
                Button {
                    send()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(StudyAppearance.primaryForeground)
                        .frame(width: 30, height: 30)
                        .background(canSend ? StudyAppearance.appAccentStrong : StudyAppearance.appAccentStrong.opacity(0.35),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .help("发送追问")
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
    }

    private var canSend: Bool {
        !followUp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !running
            && !(conversation?.answer.isEmpty ?? true)
    }

    private func send() {
        let text = followUp.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !running else { return }
        guard ai.followUp(text) else { return }
        followUp = ""
        inputFocused = true
    }
}

// MARK: - AI tab

private struct MacPDFAIView: View {
    @ObservedObject var pdf: MacPDFWorkspace
    @ObservedObject var ai: MacAIService
    var onOpenAISettings: () -> Void = {}
    @AppStorage(MacPDFWorkspace.pageSuggestionsAutoRefreshKey) private var pageSuggestionsAutoRefresh = true
    @FocusState private var composerFocused: Bool

    private var hasSelection: Bool { pdf.draft != nil || pdf.selectedRecord != nil }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        content
                        Color.clear.frame(height: 1).id("pdf-ai-bottom")
                    }
                    .padding(.horizontal, 13)
                    .padding(.top, 13)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.hidden)
                .onChange(of: pdf.selectedRecord?.turns.last?.answer) { _, _ in
                    guard pdf.isAnswering else { return }
                    withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo("pdf-ai-bottom", anchor: .bottom) }
                }
                .onChange(of: pdf.selectedRecordID) { _, _ in
                    proxy.scrollTo("pdf-ai-top", anchor: .top)
                }
            }
            if let answerError = pdf.answerError {
                answerErrorBanner(answerError)
            }
            composer
        }
        .onChange(of: pdf.draft != nil) { _, hasDraft in
            if hasDraft {
                DispatchQueue.main.async { composerFocused = true }
            }
        }
        .onAppear {
            if pdf.draft != nil {
                DispatchQueue.main.async { composerFocused = true }
            }
        }
    }

    @ViewBuilder private var content: some View {
        Color.clear.frame(height: 0).id("pdf-ai-top")
        if pdf.file == nil {
            MacPDFEmptyCard(icon: "doc.badge.plus", title: "打开一份 PDF",
                            message: "从左侧「打开 PDF…」选一份本地文件，就能开始框选提问；也可以直接到「大纲」梳理整份文档。",
                            buttonTitle: "打开 PDF…", buttonIcon: "folder", action: { pdf.choosePDF() })
        } else if pdf.draft != nil {
            draftContent
        } else if let record = pdf.selectedRecord {
            recordContent(record)
        } else {
            pageEmptyContent
        }
    }

    private var draftContent: some View {
        Group {
            if let draft = pdf.draft {
                contextChip(icon: "crop", text: "已框选 · 第 \(draft.pageIndex + 1) 页 · 准备提问")
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        MacPDFThumbnail(data: draft.thumbnail, fallback: "新截图", plain: true)
                        Text("截图已就绪")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(StudyAppearance.appInkStrong)
                        Spacer(minLength: 0)
                    }
                    Text("输入你的问题，截图会随问题一起发送给知序 AI；也可以直接选一个常见问法。")
                        .font(.system(size: 11.5))
                        .lineSpacing(3.8)
                        .foregroundStyle(StudyAppearance.appInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StudyAppearance.macPanelCard, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(StudyAppearance.appAccentLine, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.04), radius: 7, x: 0, y: 2)
                if !pdf.hasImageProfile {
                    setupHint("需要配置支持图片的 AI 服务，才能发送 PDF 截图。")
                }
                suggestionRow(label: "可以这样问", items: pdf.visibleDraftSuggestions) { text in
                    _ = pdf.sendSuggestedQuestion(text)
                }
            }
        }
    }

    @ViewBuilder private func recordContent(_ record: StandalonePDFRecord) -> some View {
        let file = pdf.file
        let recordIndex = (file?.records.firstIndex(where: { $0.id == record.id }) ?? 0) + 1
        let pageNumber = record.pageIndex + 1
        let turns = record.turns
        contextChip(icon: "crop", text: "第 \(pageNumber) 页 · 截图区域")
        if let first = turns.first {
            questionCard(thumbnail: record.thumbnail, meta: "你问 · 第 \(pageNumber) 页 · \(MacPDFWorkspace.relativeTime(record.createdAt))",
                         question: first.question)
            MacPDFAnswerCard(pageNumber: pageNumber, turn: first, isFirst: true,
                             isStreaming: pdf.isAnswering && pdf.selectedRecord?.id == record.id && turns.count == 1 && first.id == turns.last?.id,
                             onRetry: { pdf.retryTurn(recordID: record.id, turnID: first.id) })
            citeButton(record: record, recordIndex: recordIndex, pageNumber: pageNumber)
            if let quote = record.quote?.trimmingCharacters(in: .whitespacesAndNewlines), !quote.isEmpty {
                sourceSnippet(quote: quote, pageNumber: pageNumber)
            }
        }
        ForEach(Array(turns.dropFirst())) { turn in
            questionCard(thumbnail: record.thumbnail, meta: "追问 · 第 \(pageNumber) 页", question: turn.question)
            MacPDFAnswerCard(pageNumber: pageNumber, turn: turn, isFirst: false,
                             isStreaming: pdf.isAnswering && pdf.selectedRecord?.id == record.id && turn.id == turns.last?.id,
                             onRetry: { pdf.retryTurn(recordID: record.id, turnID: turn.id) })
        }
        suggestionRow(label: "接着问", items: pdf.suggestions(for: record),
                      isPredicting: pdf.isPredictingSelectedRecord,
                      isDisabled: pdf.isAnswering) { text in
            _ = pdf.sendSuggestedQuestion(text)
        }
        if !pdf.hasImageProfile {
            setupHint("需要配置支持图片的 AI 服务，才能继续发送 PDF 截图。")
        }
    }

    private var pageEmptyContent: some View {
        let records = pdf.file?.records ?? []
        let hasRecords = !records.isEmpty
        let pageRecordCount = records.filter { $0.pageIndex == pdf.currentPageIndex }.count
        return VStack(alignment: .leading, spacing: 10) {
            MacPDFEmptyCard(icon: "sparkles",
                            title: hasRecords ? "这一页还没有提问" : "开始读这份 PDF",
                            message: hasRecords
                                ? "在页面上框选公式、段落或图表，截图会自动附在问题里，问过的位置会出现在页面上。"
                                : "在页面上框选公式、段落或图表，截图会自动附在问题里；问过的位置会保存成可跳回的记录。",
                            buttonTitle: "框选提问", buttonIcon: "crop",
                            action: { pdf.startCapture() })
            if hasRecords {
                if pageRecordCount > 0 {
                    footText("这一页有 **\(pageRecordCount)** 条提问记录，可点页面上的编号圆点快速打开，或到右栏「提问记录」查看全部。")
                } else {
                    footText("这一份 PDF 已有 **\(records.count)** 条提问记录，可到右栏「提问记录」查看全部，或点页面上的编号圆点快速打开对应问答。")
                }
            } else if pdf.hasSuggestionProfile {
                pageSuggestionRow
            } else if let suggestionProfileNote {
                footText(suggestionProfileNote)
            }
        }
    }

    private var pageSuggestionRow: some View {
        let predicting = pdf.predictingPageIndex == pdf.currentPageIndex
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("读 PDF 时可以这样问")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(StudyAppearance.appMuted)
                if predicting {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.8)
                }
                Spacer(minLength: 0)
                Button {
                    pdf.refreshPageSuggestions()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(predicting ? "生成中…" : "换一组")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(predicting ? StudyAppearance.appMuted : StudyAppearance.accentText)
                    .padding(.horizontal, 6)
                    .frame(height: 22)
                    .background(StudyAppearance.appSurface2, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(predicting)
                .help("忽略已缓存的建议，重新生成一组问题")
                .accessibilityLabel("换一组建议")
                Button {
                    pageSuggestionsAutoRefresh.toggle()
                    if pageSuggestionsAutoRefresh { pdf.pageSuggestionsAutoRefreshPreferenceChanged() }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: pageSuggestionsAutoRefresh ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("自动刷新")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(pageSuggestionsAutoRefresh ? StudyAppearance.accentText : StudyAppearance.appMuted)
                    .padding(.horizontal, 6)
                    .frame(height: 22)
                    .background(pageSuggestionsAutoRefresh ? StudyAppearance.appAccentSoft : StudyAppearance.appSurface2,
                                in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(pageSuggestionsAutoRefresh ? "翻页时自动更新建议，点此关闭" : "翻页时按当前页自动更新建议，点此开启")
                .accessibilityLabel("自动刷新页面建议")
                .accessibilityValue(pageSuggestionsAutoRefresh ? "已开启" : "已关闭")
            }
            .padding(.top, 2)
            MacPDFFlowLayout(spacing: 6) {
                ForEach(Array(pdf.visiblePageSuggestions.enumerated()), id: \.offset) { _, text in
                    MacPDFSuggestionChip(text: text) { pdf.startCapture(withQuestion: text) }
                        .disabled(pdf.captureMode)
                }
            }
        }
    }

    private var suggestionProfileNote: String? {
        if pdf.hasTextProfile { return "在 AI 设置里指定一个「下一步建议」服务，就会按当前页内容预测你想问的问题。" }
        return nil
    }

    private func contextChip(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .semibold))
            Text(text)
                .font(.system(size: 10.5, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(StudyAppearance.appAccent)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(StudyAppearance.appAccentSoft, in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private func questionCard(thumbnail: Data?, meta: String, question: String) -> some View {
        HStack(spacing: 9) {
            MacPDFThumbnail(data: thumbnail, fallback: "截图", plain: thumbnail == nil)
            VStack(alignment: .leading, spacing: 3) {
                Text(meta)
                    .font(.system(size: 9.8, weight: .medium))
                    .foregroundStyle(StudyAppearance.appMuted)
                    .lineLimit(1)
                Text(question)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineSpacing(2.5)
                    .foregroundStyle(StudyAppearance.appInkStrong)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(StudyAppearance.appAccentSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(StudyAppearance.appAccentLine, lineWidth: 1)
        )
    }

    private func citeButton(record: StandalonePDFRecord, recordIndex: Int, pageNumber: Int) -> some View {
        Button {
            pdf.activateRecord(record.id, openAI: false, withToast: true)
        } label: {
            HStack(spacing: 7) {
                Text("\(recordIndex)")
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(StudyAppearance.appAccent)
                    .frame(width: 17, height: 17)
                    .background(StudyAppearance.appAccentSoft, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                Text("回到原位置 · 第 \(pageNumber) 页")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(StudyAppearance.appInk)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(StudyAppearance.appMuted)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(StudyAppearance.macPanelCard, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("跳回第 \(pageNumber) 页并框出提问区域")
    }

    private func sourceSnippet(quote: String, pageNumber: Int) -> some View {
        let display = quote.count > 280 ? String(quote.prefix(280)) + "…" : quote
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("截图原文")
                    .font(.system(size: 10, weight: .semibold))
                Spacer(minLength: 6)
                Text("第 \(pageNumber) 页")
                    .font(.system(size: 10))
            }
            .foregroundStyle(StudyAppearance.appMuted)
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1)
                    .fill(StudyAppearance.appAccentLine)
                    .frame(width: 2)
                Text(display)
                    .font(.system(size: 11))
                    .lineSpacing(3.7)
                    .foregroundStyle(StudyAppearance.appInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 11)
        .padding(.top, 9)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StudyAppearance.macPanelCard, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
        )
        .help(quote)
    }

    private func suggestionRow(label: String, items: [String], isPredicting: Bool = false,
                               isDisabled: Bool = false, action: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text(label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(StudyAppearance.appMuted)
                if isPredicting {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.8)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 2)
            MacPDFFlowLayout(spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, text in
                    MacPDFSuggestionChip(text: text) { action(text) }
                        .disabled(isDisabled)
                }
            }
        }
    }

    private func footText(_ text: String) -> some View {
        Text(.init(text))
            .font(.system(size: 10.2))
            .lineSpacing(3.4)
            .foregroundStyle(StudyAppearance.appMuted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
            .padding(.top, 2)
    }

    private func setupHint(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(StudyAppearance.warningText)
            Text(text)
                .font(.system(size: 10.5))
                .foregroundStyle(StudyAppearance.warningText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("配置") { onOpenAISettings() }
                .buttonStyle(.link)
                .font(.system(size: 10.5, weight: .medium))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(StudyAppearance.warningSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func answerErrorBanner(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(StudyAppearance.dangerText)
            Text(text)
                .font(.system(size: 10.5))
                .foregroundStyle(StudyAppearance.dangerText)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if !pdf.hasImageProfile {
                Button("配置") { onOpenAISettings() }
                    .buttonStyle(.link)
                    .font(.system(size: 10.5, weight: .medium))
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private var composer: some View {
        let placeholder: String
        if pdf.draft != nil {
            placeholder = "描述你想问的问题…"
        } else if pdf.selectedRecord != nil {
            placeholder = "就这张截图继续问…"
        } else {
            placeholder = "先框选页面上的内容再提问…"
        }
        let trimmed = pdf.questionText.trimmingCharacters(in: .whitespacesAndNewlines)
        let canSend = hasSelection && !trimmed.isEmpty && !pdf.isAnswering
        return VStack(spacing: 0) {
            HStack(spacing: 7) {
                HStack(spacing: 6) {
                    composerThumb
                    TextField("", text: $pdf.questionText,
                              prompt: Text(placeholder).foregroundColor(StudyAppearance.appMuted))
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.8))
                        .foregroundStyle(StudyAppearance.appInk)
                        .focused($composerFocused)
                        .disabled(!hasSelection)
                        .onSubmit { _ = pdf.submitQuestion() }
                        .accessibilityLabel("向 AI 提问")
                }
                .padding(.leading, 6)
                .padding(.trailing, 6)
                .frame(height: 34)
                .background(StudyAppearance.macField, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(composerFocused && hasSelection ? StudyAppearance.appAccentLine : StudyAppearance.appSeparator,
                                      lineWidth: 1)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(StudyAppearance.appAccentSoft, lineWidth: 2)
                        .padding(-2)
                        .opacity(composerFocused && hasSelection ? 1 : 0)
                )
                .allowsHitTesting(true)

                if pdf.isAnswering {
                    Button {
                        pdf.stopAnswering()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(StudyAppearance.appAccent)
                            .frame(width: 32, height: 32)
                            .background(StudyAppearance.appAccentSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("停止生成")
                    .accessibilityLabel("停止生成")
                } else {
                    Button {
                        _ = pdf.submitQuestion()
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(StudyAppearance.primaryForeground)
                            .frame(width: 32, height: 32)
                            .background(StudyAppearance.appAccentStrong.opacity(canSend ? 1 : 0.4),
                                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .help("发送问题")
                    .accessibilityLabel("发送")
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 9)
            .padding(.bottom, 11)
        }
        .overlay(alignment: .top) {
            Rectangle().fill(StudyAppearance.macHair).frame(height: 1)
        }
    }

    @ViewBuilder private var composerThumb: some View {
        let data: Data? = pdf.draft?.thumbnail ?? pdf.selectedRecord?.thumbnail
        Button {
            pdf.startCapture()
        } label: {
            Group {
                if let data, let image = NSImage(data: data) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 27, height: 22)
                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(StudyAppearance.macHair, lineWidth: 0.7))
                } else if hasSelection {
                    ZStack {
                        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color(red: 1, green: 0.996, blue: 0.98))
                        Text(pdf.draft != nil ? "新截图" : "截图")
                            .font(.system(size: 5.8, weight: .semibold))
                            .foregroundStyle(Color(red: 0.09, green: 0.23, blue: 0.2))
                    }
                    .frame(width: 27, height: 22)
                    .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(StudyAppearance.macHair, lineWidth: 0.7))
                } else {
                    Image(systemName: "crop")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(StudyAppearance.appMuted)
                        .frame(width: 27, height: 22)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(hasSelection ? "重新框选截图" : "框选要问 AI 的区域")
        .accessibilityLabel(hasSelection ? "重新框选截图" : "框选要问 AI 的区域")
    }
}

private struct MacPDFAnswerCard: View {
    let pageNumber: Int
    let turn: StandalonePDFTurn
    let isFirst: Bool
    let isStreaming: Bool
    let onRetry: () -> Void

    private var hasAnswer: Bool {
        !turn.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var showTools: Bool {
        isFirst && hasAnswer && !isStreaming && turn.error == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isFirst {
                HStack(spacing: 6) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(StudyAppearance.accentSurface)
                        Image(systemName: "sparkles")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(StudyAppearance.appAccent)
                    }
                    .frame(width: 19, height: 19)
                    Text("知序 AI")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(StudyAppearance.appInk)
                    Spacer(minLength: 4)
                    Text("基于第 \(pageNumber) 页截图")
                        .font(.system(size: 9.8))
                        .foregroundStyle(StudyAppearance.appMuted)
                        .lineLimit(1)
                }
                .padding(.bottom, 6)
            } else {
                HStack(spacing: 6) {
                    Text("知序 AI")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(StudyAppearance.appMuted)
                    Spacer(minLength: 4)
                    if let model = turn.model, !model.isEmpty {
                        Text(model)
                            .font(.system(size: 9.6))
                            .foregroundStyle(StudyAppearance.appMuted)
                            .lineLimit(1)
                    }
                }
                .padding(.bottom, 4)
            }

            if hasAnswer {
                MacPDFAnswerBody(text: turn.answer)
            }

            if isStreaming {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(hasAnswer ? "正在继续生成…" : "正在读取截图并组织回答…")
                        .font(.system(size: 10.8))
                        .foregroundStyle(StudyAppearance.appMuted)
                }
                .padding(.top, hasAnswer ? 8 : 0)
            }

            if let error = turn.error, !error.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(StudyAppearance.warningText)
                    Text(error)
                        .font(.system(size: 10.8))
                        .foregroundStyle(StudyAppearance.warningText)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if !isStreaming {
                        Button("重试") { onRetry() }
                            .buttonStyle(.link)
                            .font(.system(size: 10.8, weight: .medium))
                    }
                }
                .padding(.top, hasAnswer ? 8 : 0)
            }

            if showTools {
                Rectangle()
                    .fill(StudyAppearance.appSeparator)
                    .frame(height: 1)
                    .padding(.top, 9)
                HStack(spacing: 5) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(StudyAppearance.appAccent)
                    Text("已引用截图 · 第 \(pageNumber) 页")
                        .font(.system(size: 10.5))
                        .foregroundStyle(StudyAppearance.appMuted)
                    Spacer(minLength: 4)
                    if let model = turn.model, !model.isEmpty {
                        Text(model)
                            .font(.system(size: 9.8))
                            .foregroundStyle(StudyAppearance.appMuted)
                            .lineLimit(1)
                    }
                }
                .padding(.top, 8)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 11)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StudyAppearance.macPanelCard,
                    in: RoundedRectangle(cornerRadius: isFirst ? 13 : 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: isFirst ? 13 : 11, style: .continuous)
                .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
        )
        .shadow(color: isFirst ? Color.black.opacity(0.04) : .clear, radius: 7, x: 0, y: 2)
    }
}

private struct MacPDFAnswerBody: View {
    let text: String

    var body: some View {
        Group {
            if let attributed = try? AttributedString(
                markdown: text,
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                Text(attributed)
            } else {
                Text(text)
            }
        }
        .font(.system(size: 12.2))
        .foregroundStyle(StudyAppearance.appInk)
        .lineSpacing(4.2)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }
}

// MARK: - Records tab

private struct MacPDFRecordsView: View {
    @ObservedObject var pdf: MacPDFWorkspace
    @State private var pendingDelete: StandalonePDFRecord?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let file = pdf.file {
                    if file.records.isEmpty {
                        MacPDFEmptyCard(icon: "pin", title: "还没有提问记录",
                                        message: "在页面上框选并提问后，这里会记下页码、位置和问题，点一下就能跳回原文。",
                                        buttonTitle: "框选提问", buttonIcon: "crop",
                                        action: { pdf.startCapture() })
                        footText("记录按 PDF 单独保存在本机，不会混进课程笔记，也不会把原 PDF 复制一份。")
                    } else {
                        HStack(alignment: .firstTextBaseline) {
                            Text("问过的地方")
                                .font(.system(size: 11.8, weight: .bold))
                                .foregroundStyle(StudyAppearance.appInkStrong)
                            Spacer(minLength: 6)
                            Text("\(file.records.count) 处 · 自动保存在本机")
                                .font(.system(size: 10))
                                .foregroundStyle(StudyAppearance.appMuted)
                        }
                        .padding(.horizontal, 2)
                        .padding(.bottom, 1)
                        ForEach(file.records) { record in
                            MacPDFRecordRow(pdf: pdf, record: record,
                                            number: (file.records.firstIndex(where: { $0.id == record.id }) ?? 0) + 1,
                                            onDelete: { pendingDelete = record })
                        }
                        footText("点击任意记录，PDF 会跳到提问位置并框出原始区域；右侧垃圾桶或右键可以删除记录，删除后可在提示条中撤销。")
                    }
                } else {
                    MacPDFEmptyCard(icon: "pin", title: "还没有提问记录",
                                    message: "打开一份 PDF 并框选提问后，记录会按文件保存在这里。",
                                    buttonTitle: "打开 PDF…", buttonIcon: "folder",
                                    action: { pdf.choosePDF() })
                }
            }
            .padding(.horizontal, 13)
            .padding(.top, 13)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .confirmationDialog("删除这条提问记录？", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible, presenting: pendingDelete) { record in
            Button("删除", role: .destructive) {
                pdf.deleteRecord(record.id)
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: { record in
            Text("将删除第 \(record.pageIndex + 1) 页的提问与回答，删除后可在提示条中撤销。")
        }
    }

    private func footText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.2))
            .lineSpacing(3.4)
            .foregroundStyle(StudyAppearance.appMuted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
            .padding(.top, 2)
    }
}

private struct MacPDFRecordRow: View {
    @ObservedObject var pdf: MacPDFWorkspace
    let record: StandalonePDFRecord
    let number: Int
    let onDelete: () -> Void
    @State private var hovering = false

    private var active: Bool {
        pdf.selectedRecordID == record.id && pdf.draft == nil
    }

    private var snippet: String {
        let answer = record.lastAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !answer.isEmpty {
            return MacPDFWorkspace.plainPreview(answer, limit: 120)
        }
        if let error = record.turns.last?.error, !error.isEmpty { return error }
        return "等待回答…"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            Button {
                pdf.activateRecord(record.id, openAI: false, withToast: true)
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    MacPDFThumbnail(data: record.thumbnail, fallback: "P\(record.pageIndex + 1)", plain: record.thumbnail == nil)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text("P\(record.pageIndex + 1)")
                                .font(.system(size: 9, weight: .bold).monospacedDigit())
                                .foregroundStyle(active ? StudyAppearance.primaryForeground : StudyAppearance.appAccent)
                                .padding(.horizontal, 4)
                                .frame(height: 15)
                                .background(active ? StudyAppearance.appAccentStrong : StudyAppearance.accentSurface,
                                            in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            Text(MacPDFWorkspace.relativeTime(record.createdAt))
                                .font(.system(size: 9.5))
                                .foregroundStyle(StudyAppearance.appMuted)
                                .lineLimit(1)
                        }
                        Text(record.firstQuestion)
                            .font(.system(size: 11.6, weight: .semibold))
                            .foregroundStyle(active ? StudyAppearance.appAccent : StudyAppearance.appInkStrong)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(snippet)
                            .font(.system(size: 10.2))
                            .foregroundStyle(StudyAppearance.appMuted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(active ? StudyAppearance.appAccent : StudyAppearance.appFaint)
                        .padding(.top, 14)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(record.firstQuestion)
            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(hovering ? StudyAppearance.warningText : StudyAppearance.appMuted)
                    .frame(width: 24, height: 24)
                    .background(StudyAppearance.appSurface2, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("删除记录")
            .accessibilityLabel("删除记录")
            .padding(.top, 6)
        }
        .background(active ? StudyAppearance.appAccentSoft : StudyAppearance.macPanelCard,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(active || hovering ? StudyAppearance.appAccentLine : StudyAppearance.macHair, lineWidth: 1)
        )
        .onHover { hovering = $0 }
        .contextMenu {
            Button("回到原位置") { pdf.activateRecord(record.id, openAI: false, withToast: true) }
            Divider()
            Button("删除记录", role: .destructive) { onDelete() }
        }
        .accessibilityLabel("\(number). 第 \(record.pageIndex + 1) 页，\(record.firstQuestion)")
        .accessibilityValue(active ? "当前选中" : "")
    }
}

// MARK: - Annotations tab

private struct MacPDFAnnotationsView: View {
    @ObservedObject var pdf: MacPDFWorkspace
    @State private var pendingDelete: StandalonePDFTextAnnotation?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let file = pdf.file {
                    if file.textAnnotations.isEmpty {
                        MacPDFEmptyCard(icon: "highlighter", title: "还没有文本标注",
                                        message: "在 PDF 页面中拖选文字，浮出的工具条可以高亮、加下划线、写笔记，也可以直接问 AI；工具栏的「标注」可开启连续标注。",
                                        buttonTitle: nil, action: {})
                        footText("选中文字后按 ⌥⌘T 还能用低推理「语境理解」；所有标注只保存在本机记录里，不会改动原 PDF 文件。")
                    } else {
                        HStack(alignment: .firstTextBaseline) {
                            Text("划过的重点")
                                .font(.system(size: 11.8, weight: .bold))
                                .foregroundStyle(StudyAppearance.appInkStrong)
                            Spacer(minLength: 6)
                            Text("\(file.textAnnotations.count) 处 · 保存在本机")
                                .font(.system(size: 10))
                                .foregroundStyle(StudyAppearance.appMuted)
                        }
                        .padding(.horizontal, 2)
                        .padding(.bottom, 1)
                        ForEach(file.textAnnotations) { annotation in
                            MacPDFAnnotationRow(pdf: pdf, annotation: annotation,
                                                number: (file.textAnnotations.firstIndex(where: { $0.id == annotation.id }) ?? 0) + 1,
                                                onDelete: { pendingDelete = annotation })
                        }
                        footText("点击任意标注会跳回对应页面并强调显示；右侧铅笔按钮可编辑，垃圾桶按钮或右键可以删除，删除后可在提示条中撤销。")
                    }
                } else {
                    MacPDFEmptyCard(icon: "highlighter", title: "还没有文本标注",
                                    message: "打开一份 PDF 后，拖选文字即可高亮、加下划线或写笔记。",
                                    buttonTitle: "打开 PDF…", buttonIcon: "folder",
                                    action: { pdf.choosePDF() })
                }
            }
            .padding(.horizontal, 13)
            .padding(.top, 13)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .confirmationDialog("删除这条标注？", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible, presenting: pendingDelete) { annotation in
            Button("删除", role: .destructive) {
                pdf.deleteTextAnnotation(annotation.id)
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: { annotation in
            Text("将删除这处\(annotation.style.title)及其中的笔记，删除后可在提示条中撤销。")
        }
    }

    private func footText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.2))
            .lineSpacing(3.4)
            .foregroundStyle(StudyAppearance.appMuted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
            .padding(.top, 2)
    }
}

private struct MacPDFAnnotationRow: View {
    @ObservedObject var pdf: MacPDFWorkspace
    let annotation: StandalonePDFTextAnnotation
    let number: Int
    let onDelete: () -> Void
    @State private var hovering = false

    private var active: Bool { pdf.selectedAnnotationID == annotation.id }
    private var pages: [Int] { Array(Set(annotation.segments.map(\.pageIndex))).sorted() }
    private var pageLabel: String {
        guard let first = pages.first else { return "P?" }
        if let last = pages.last, last != first { return "P\(first + 1)–\(last + 1)" }
        return "P\(first + 1)"
    }
    private var quoteText: String {
        annotation.quote.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var noteText: String {
        annotation.note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            Button {
                pdf.activateAnnotation(annotation.id)
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color(hexString: annotation.color).opacity(active ? 0.9 : 0.55))
                        Image(systemName: annotation.style == .highlight ? "highlighter" : "underline")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(StudyAppearance.appInkStrong)
                    }
                    .frame(width: 26, height: 26)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(pageLabel)
                                .font(.system(size: 9, weight: .bold).monospacedDigit())
                                .foregroundStyle(active ? StudyAppearance.primaryForeground : StudyAppearance.appAccent)
                                .padding(.horizontal, 4)
                                .frame(height: 15)
                                .background(active ? StudyAppearance.appAccentStrong : StudyAppearance.accentSurface,
                                            in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            Text(annotation.style.title)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(StudyAppearance.appMuted)
                            Spacer(minLength: 4)
                            Text(MacPDFWorkspace.relativeTime(annotation.updatedAt))
                                .font(.system(size: 9.5))
                                .foregroundStyle(StudyAppearance.appMuted)
                                .lineLimit(1)
                        }
                        Text(quoteText.isEmpty ? "（空选区）" : quoteText)
                            .font(.system(size: 11.4, weight: .semibold))
                            .foregroundStyle(active ? StudyAppearance.appAccent : StudyAppearance.appInkStrong)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if !noteText.isEmpty {
                            HStack(alignment: .top, spacing: 4) {
                                Image(systemName: "note.text")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .padding(.top, 1.5)
                                Text(noteText)
                                    .font(.system(size: 10.3))
                                    .lineSpacing(2.4)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            .foregroundStyle(StudyAppearance.appMuted)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            VStack(spacing: 4) {
                Button {
                    pdf.editTextAnnotation(annotation.id)
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(active || hovering ? StudyAppearance.accentText : StudyAppearance.appMuted)
                        .frame(width: 24, height: 24)
                        .background(StudyAppearance.appSurface2, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("编辑标注")
                .accessibilityLabel("编辑标注")
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(hovering ? StudyAppearance.warningText : StudyAppearance.appMuted)
                        .frame(width: 24, height: 24)
                        .background(StudyAppearance.appSurface2, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("删除标注")
                .accessibilityLabel("删除标注")
            }
            .padding(.top, 6)
        }
        .background(active ? StudyAppearance.appAccentSoft : StudyAppearance.macPanelCard,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(active || hovering ? StudyAppearance.appAccentLine : StudyAppearance.macHair, lineWidth: 1)
        )
        .onHover { hovering = $0 }
        .help(quoteText)
        .contextMenu {
            Button("回到原位置") { pdf.activateAnnotation(annotation.id) }
            Button("编辑标注…") { pdf.editTextAnnotation(annotation.id) }
            Divider()
            Button("删除标注", role: .destructive) { onDelete() }
        }
        .accessibilityLabel("\(number). 第 \(pageLabel) 页 \(annotation.style.title)，\(quoteText)")
        .accessibilityValue(active ? "当前选中" : "")
    }
}

struct MacPDFAnnotationEditorSheet: View {
    let request: MacPDFAnnotationEditorRequest
    let onSave: (StandalonePDFTextAnnotation) -> Void
    let onCancel: () -> Void
    let onDelete: (UUID) -> Void

    @State private var style: StandalonePDFAnnotationStyle
    @State private var color: String
    @State private var note: String
    @State private var confirmDelete = false

    private static let palette = MacPDFWorkspace.annotationPalette

    init(request: MacPDFAnnotationEditorRequest,
         onSave: @escaping (StandalonePDFTextAnnotation) -> Void,
         onCancel: @escaping () -> Void,
         onDelete: @escaping (UUID) -> Void) {
        self.request = request
        self.onSave = onSave
        self.onCancel = onCancel
        self.onDelete = onDelete
        _style = State(initialValue: request.annotation.style)
        _color = State(initialValue: request.annotation.color)
        _note = State(initialValue: request.annotation.note)
    }

    private var annotation: StandalonePDFTextAnnotation { request.annotation }
    private var pageLabel: String {
        let pages = Array(Set(annotation.segments.map(\.pageIndex))).sorted()
        guard let first = pages.first else { return "PDF" }
        if let last = pages.last, last != first { return "第 \(first + 1)–\(last + 1) 页" }
        return "第 \(first + 1) 页"
    }
    private var quotePreview: String {
        let compact = annotation.quote.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return compact.count > 240 ? String(compact.prefix(240)) + "…" : compact
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(request.isNew ? "添加标注" : "编辑标注")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(StudyAppearance.appInkStrong)
                Spacer(minLength: 4)
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(StudyAppearance.appMuted)
                        .frame(width: 24, height: 24)
                        .background(StudyAppearance.appChip, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("取消")
            }

            HStack(alignment: .top, spacing: 9) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color(hexString: color))
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(pageLabel)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(StudyAppearance.appAccent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(StudyAppearance.accentSurface, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        Spacer(minLength: 4)
                        Text("\(annotation.quote.trimmingCharacters(in: .whitespacesAndNewlines).count) 字")
                            .font(.system(size: 9.8))
                            .foregroundStyle(StudyAppearance.appMuted)
                    }
                    Text(quotePreview)
                        .font(.system(size: 12))
                        .lineSpacing(4)
                        .foregroundStyle(StudyAppearance.appInk)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(StudyAppearance.appSurface2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
            )

            VStack(alignment: .leading, spacing: 7) {
                Text("标注样式")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(StudyAppearance.appMuted)
                Picker("标注样式", selection: $style) {
                    ForEach(StandalonePDFAnnotationStyle.allCases, id: \.self) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                HStack(spacing: 9) {
                    ForEach(Self.palette, id: \.self) { hex in
                        Button {
                            color = hex
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(Color(hexString: hex))
                                    .frame(width: 21, height: 21)
                                if color.uppercased() == hex.uppercased() {
                                    Circle()
                                        .strokeBorder(StudyAppearance.appInkStrong, lineWidth: 1.5)
                                        .frame(width: 27, height: 27)
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(StudyAppearance.appInkStrong)
                                }
                            }
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("颜色 \(hex)")
                    }
                    Spacer(minLength: 0)
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("笔记")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(StudyAppearance.appMuted)
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $note)
                        .font(.system(size: 12))
                        .foregroundStyle(StudyAppearance.appInk)
                        .scrollContentBackground(.hidden)
                        .padding(5)
                    if note.isEmpty {
                        Text("写一点自己的理解、疑问或提醒…")
                            .font(.system(size: 12))
                            .foregroundStyle(StudyAppearance.appFaint)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 11)
                            .allowsHitTesting(false)
                    }
                }
                .frame(height: 104)
                .background(StudyAppearance.appSurface2, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
                )
            }

            HStack(spacing: 8) {
                if !request.isNew {
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "trash")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("删除标注")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(StudyAppearance.warningText)
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                Button("取消", action: onCancel)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(StudyAppearance.appInk)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(StudyAppearance.appSurface2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
                    )
                Button {
                    var updated = annotation
                    updated.style = style
                    updated.color = color
                    updated.note = note
                    onSave(updated)
                } label: {
                    Text("保存")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(StudyAppearance.primaryForeground)
                        .padding(.horizontal, 16)
                        .frame(height: 30)
                        .background(StudyAppearance.appAccentStrong, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 430)
        .background(StudyAppearance.macPaper)
        .onChange(of: style) { oldValue, newValue in
            if color.uppercased() == oldValue.defaultColor.uppercased() {
                color = newValue.defaultColor
            }
        }
        .confirmationDialog("删除这条标注？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) { onDelete(annotation.id) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将删除这处\(annotation.style.title)及其中的笔记，删除后可在阅读页提示条中撤销。")
        }
    }
}

private extension Color {
    init(hexString: String) {
        let cleaned = String(hexString.drop(while: { $0 == "#" }).prefix(6))
        let value = UInt32(cleaned, radix: 16) ?? 0xFFD166
        self.init(red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }
}

// MARK: - Outline tab

private struct MacPDFOutlineView: View {
    @ObservedObject var pdf: MacPDFWorkspace
    var onOpenAISettings: () -> Void = {}
    @State private var hoveringID: UUID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if pdf.outlineLoading {
                    loadingCard
                } else if let file = pdf.file, let outline = file.outline, !outline.items.isEmpty {
                    outlineList(file: file, outline: outline)
                } else {
                    emptyOutline
                }
                if let error = pdf.outlineError, !pdf.outlineLoading {
                    outlineErrorCard(error)
                        .padding(.top, 10)
                }
            }
            .padding(.horizontal, 13)
            .padding(.top, 13)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder private func outlineList(file: StandalonePDFFile, outline: StandalonePDFOutline) -> some View {
        let items = outline.items
        let activeID = pdf.activeOutlineItemID
        let counts = recordCounts(file: file)
        let lastIndexForPage = lastOutlineIndexByPage(items)

        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("文档大纲 · \(pdf.pageCount) 页")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(StudyAppearance.appMuted)
            Spacer(minLength: 0)
            Button("重新梳理") { pdf.generateOutline() }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(StudyAppearance.appAccent)
                .help("忽略本机缓存，让 AI 重新梳理大纲")
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 3)

        Text("由 \(outline.model.isEmpty ? "AI" : outline.model) · \(outline.generatedAt.formatted(.dateTime.month().day().hour().minute())) 生成")
            .font(.system(size: 9.8))
            .foregroundStyle(StudyAppearance.appMuted)
            .lineLimit(1)
            .padding(.horizontal, 2)
            .padding(.bottom, 6)

        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            let active = item.id == activeID
            let showCount = lastIndexForPage[item.pageIndex] == index
            let count = showCount ? (counts[item.pageIndex] ?? 0) : 0
            Button {
                pdf.goToPage(item.pageIndex)
            } label: {
                HStack(spacing: 7) {
                    Text(String(format: "%02d", index + 1))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(active ? StudyAppearance.appAccent : StudyAppearance.appMuted)
                        .frame(width: 28, alignment: .leading)
                    Text(item.title)
                        .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? StudyAppearance.appAccent : StudyAppearance.appInk)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .padding(.leading, CGFloat(max(0, item.level - 1)) * 10)
                    Spacer(minLength: 4)
                    if count > 0 {
                        Text("\(count) 问")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(StudyAppearance.appAccent)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(StudyAppearance.accentSurface, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    Text("\(item.pageIndex + 1)")
                        .font(.system(size: 9.8).monospacedDigit())
                        .foregroundStyle(active ? StudyAppearance.appAccent : StudyAppearance.appMuted)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(background(active: active, hovering: hoveringID == item.id),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(alignment: .leading) {
                    if active {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(StudyAppearance.appAccent)
                            .frame(width: 2.5)
                            .padding(.vertical, 6)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { inside in
                if inside { hoveringID = item.id } else if hoveringID == item.id { hoveringID = nil }
            }
            .help(item.summary ?? "跳到第 \(item.pageIndex + 1) 页")
            .accessibilityLabel("\(item.title)，第 \(item.pageIndex + 1) 页")
            .accessibilityValue(active ? "当前位置" : "")
        }
    }

    private func background(active: Bool, hovering: Bool) -> Color {
        if active { return StudyAppearance.appAccentSoft }
        if hovering { return StudyAppearance.appChip }
        return .clear
    }

    private func recordCounts(file: StandalonePDFFile) -> [Int: Int] {
        var counts: [Int: Int] = [:]
        for record in file.records { counts[record.pageIndex, default: 0] += 1 }
        return counts
    }

    private func lastOutlineIndexByPage(_ items: [StandalonePDFOutlineItem]) -> [Int: Int] {
        var result: [Int: Int] = [:]
        for (index, item) in items.enumerated() { result[item.pageIndex] = index }
        return result
    }

    private var loadingCard: some View {
        VStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text("正在梳理大纲…")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(StudyAppearance.appInkStrong)
            Text(pdf.outlineProgress ?? "正在读取 PDF 内容…")
                .font(.system(size: 11))
                .lineSpacing(3.5)
                .foregroundStyle(StudyAppearance.appMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("取消") { pdf.cancelOutline() }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(StudyAppearance.appAccent)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(StudyAppearance.appAccentSoft, in: Capsule())
                .help("取消本次大纲梳理")
        }
        .padding(.horizontal, 16)
        .padding(.top, 24)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity)
        .background(StudyAppearance.macPanelCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
        )
    }

    @ViewBuilder private var emptyOutline: some View {
        if pdf.file == nil {
            MacPDFEmptyCard(icon: "list.bullet.indent", title: "还没有可梳理的 PDF",
                            message: "打开一份 PDF 后，可以让 AI 一键提炼章节大纲与对应页码。",
                            buttonTitle: "打开 PDF…", buttonIcon: "folder", action: { pdf.choosePDF() })
        } else {
            MacPDFEmptyCard(icon: "list.bullet.indent", title: "一键梳理 PDF 大纲",
                            message: "让 AI 按页码提炼文档结构；生成后会缓存在本机，点击任意条目即可跳到对应页。",
                            buttonTitle: "AI 梳理大纲", buttonIcon: "sparkles",
                            action: { pdf.generateOutline() })
            if !pdf.hasTextProfile {
                setupHint("需要配置文字 AI 服务才能梳理大纲。")
            } else {
                Text("梳理会读取各页文字，只发送精简的页面摘录；扫描件无法提取文字。")
                    .font(.system(size: 10.2))
                    .lineSpacing(3.4)
                    .foregroundStyle(StudyAppearance.appMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
                    .padding(.top, 10)
            }
        }
    }

    private func outlineErrorCard(_ error: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(StudyAppearance.warningText)
                Text(error)
                    .font(.system(size: 10.8))
                    .foregroundStyle(StudyAppearance.warningText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button("重试") { pdf.generateOutline() }
                    .buttonStyle(.link)
                    .font(.system(size: 10.8, weight: .medium))
                if !pdf.hasTextProfile {
                    Button("配置 AI 服务") { onOpenAISettings() }
                        .buttonStyle(.link)
                        .font(.system(size: 10.8, weight: .medium))
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StudyAppearance.warningSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func setupHint(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(StudyAppearance.warningText)
            Text(text)
                .font(.system(size: 10.5))
                .foregroundStyle(StudyAppearance.warningText)
            Spacer(minLength: 4)
            Button("配置") { onOpenAISettings() }
                .buttonStyle(.link)
                .font(.system(size: 10.5, weight: .medium))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(StudyAppearance.warningSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .padding(.top, 10)
    }
}

// MARK: - Shared pieces

private struct MacPDFEmptyCard: View {
    let icon: String
    let title: String
    let message: String
    let buttonTitle: String?
    var buttonIcon: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(StudyAppearance.accentSurface)
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(StudyAppearance.appAccent)
            }
            .frame(width: 34, height: 34)
            .padding(.bottom, 9)
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(StudyAppearance.appInkStrong)
                .padding(.bottom, 5)
            Text(message)
                .font(.system(size: 11.3))
                .lineSpacing(4.2)
                .foregroundStyle(StudyAppearance.appMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, buttonTitle == nil ? 0 : 11)
                .frame(maxWidth: 240)
            if let buttonTitle {
                Button(action: action) {
                    HStack(spacing: 5) {
                        if let buttonIcon {
                            Image(systemName: buttonIcon)
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        Text(buttonTitle)
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(StudyAppearance.primaryForeground)
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .background(StudyAppearance.appAccentStrong.opacity(hovering ? 0.88 : 1),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 18)
        .padding(.bottom, 15)
        .frame(maxWidth: .infinity)
        .background(StudyAppearance.macPanelCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(StudyAppearance.appAccentLine, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        )
    }
}

private struct MacPDFSuggestionChip: View {
    let text: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 10.8))
                .lineSpacing(2.5)
                .foregroundStyle(StudyAppearance.appInk)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(hovering ? StudyAppearance.appAccentSoft : StudyAppearance.macPanelCard,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(hovering ? StudyAppearance.appAccentLine : StudyAppearance.macHair, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(text)
    }
}

private struct MacPDFThumbnail: View {
    let data: Data?
    let fallback: String
    var plain: Bool = false

    var body: some View {
        Group {
            if let data, let image = NSImage(data: data) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color(red: 1, green: 0.996, blue: 0.98))
                    Text(fallback)
                        .font(.system(size: 7.4, weight: .semibold))
                        .foregroundStyle(Color(red: 0.09, green: 0.23, blue: 0.2))
                        .lineLimit(1)
                        .padding(.horizontal, 3)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .strokeBorder(Color(red: 0.04, green: 0.52, blue: 0.41).opacity(0.72), lineWidth: 1)
                        .padding(3)
                )
            }
        }
        .frame(width: 42, height: 32)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(StudyAppearance.macHair, lineWidth: 0.8)
        )
        .shadow(color: Color.black.opacity(0.07), radius: 1.5, x: 0, y: 1)
        .accessibilityHidden(true)
    }
}

struct MacPDFFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxX: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(ProposedViewSize(width: maxWidth.isFinite ? maxWidth : nil, height: nil))
            let width = min(size.width, maxWidth)
            if x > 0, x + width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += width + spacing
            rowHeight = max(rowHeight, size.height)
            maxX = max(maxX, x - spacing)
        }
        return CGSize(width: min(maxWidth, maxX), height: subviews.isEmpty ? 0 : y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = bounds.width
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            let width = min(size.width, maxWidth)
            if x > 0, x + width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            sub.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y),
                      proposal: ProposedViewSize(width: width, height: size.height))
            x += width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
