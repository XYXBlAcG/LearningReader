import SwiftUI
import Foundation
import LearningCore

struct ReaderAppearanceSettingsView: View {
    @AppStorage("readerFontScale") private var fontScale = ReaderTypography.defaults.scale
    @AppStorage("readerLineHeight") private var lineHeight = ReaderTypography.defaults.lineHeight
    @AppStorage("readerWidth") private var width = ReaderTypography.defaults.width

    var body: some View {
        Form {
            Section("正文") {
                settingRow("字号", value: "\(Int(fontScale * 100))%") {
                    Slider(value: $fontScale, in: ReaderTypography.fontScaleRange, step: 0.05)
                }
                settingRow("行距", value: String(format: "%.1f", lineHeight)) {
                    Slider(value: $lineHeight, in: ReaderTypography.lineHeightRange, step: 0.05)
                }
                settingRow("正文宽度", value: ReaderTypography.widthTitle(width)) {
                    Slider(value: $width, in: ReaderTypography.widthRange, step: 1)
                }
            }
            Section("预览") {
                ReaderAppearancePreview(typography: .init(scale: fontScale, lineHeight: lineHeight, width: width))
                    .frame(height: 350)
                    .listRowInsets(EdgeInsets())
            }
            Section {
                Button("恢复默认") {
                    fontScale = ReaderTypography.defaults.scale
                    lineHeight = ReaderTypography.defaults.lineHeight
                    width = ReaderTypography.defaults.width
                }
            }
        }
        .appSettingsChrome()
        .navigationTitle("阅读外观")
    }

    private func settingRow<Content: View>(_ title: String, value: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                Spacer()
                Text(value).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            content()
        }
    }
}
