import SwiftUI
import Foundation

struct ReaderAppearanceSettingsView: View {
    @AppStorage("readerFontScale") private var fontScale = 1.0
    @AppStorage("readerLineHeight") private var lineHeight = 1.8
    @AppStorage("readerWidth") private var width = 46.0

    var body: some View {
        Form {
            Section("正文") {
                settingRow("字号", value: "\(Int(fontScale * 100))%") {
                    Slider(value: $fontScale, in: 0.8...1.4, step: 0.05)
                }
                settingRow("行距", value: String(format: "%.1f", lineHeight)) {
                    Slider(value: $lineHeight, in: 1.5...2.2, step: 0.1)
                }
                settingRow("正文宽度", value: "\(Int(width)) rem") {
                    Slider(value: $width, in: 32...56, step: 1)
                }
            }
            Section("预览") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("样本章节").font(.headline)
                    Text("数学是研究数量、结构、变化与空间的一门学科。设 f(x)=x²+1，则 f(2)=5。")
                        .font(.system(size: 17 * fontScale))
                        .lineSpacing(max(0, (lineHeight - 1) * 17 * fontScale))
                        .frame(maxWidth: CGFloat(min(width * 16, 520)), alignment: .leading)
                    Text("公式与正文会按这里的字号、行距和宽度显示。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }
            Section {
                Button("恢复默认") {
                    fontScale = 1
                    lineHeight = 1.8
                    width = 46
                }
            }
        }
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
