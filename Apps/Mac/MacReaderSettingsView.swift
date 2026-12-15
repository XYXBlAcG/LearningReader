import SwiftUI

struct MacReaderSettingsView: View {
    @AppStorage("readerFontScale") private var fontScale = 1.0
    @AppStorage("readerLineHeight") private var lineHeight = 1.8
    @AppStorage("readerWidth") private var width = 46.0

    var onChange: () -> Void = {}

    var body: some View {
        Form {
            HStack(spacing: 10) {
                Text("字号").frame(width: 64, alignment: .leading)
                Slider(value: $fontScale, in: 0.8...1.4, step: 0.05)
                    .onChange(of: fontScale) { onChange() }
                Text("\(Int((fontScale * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
            HStack(spacing: 10) {
                Text("行距").frame(width: 64, alignment: .leading)
                Slider(value: $lineHeight, in: 1.5...2.2, step: 0.05)
                    .onChange(of: lineHeight) { onChange() }
                Text(String(format: "%.2f", lineHeight))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
            HStack(spacing: 10) {
                Text("版心宽度").frame(width: 64, alignment: .leading)
                Slider(value: $width, in: 36...60, step: 1)
                    .onChange(of: width) { onChange() }
                Text("\(Int(width)) rem")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
            Button("恢复默认") {
                fontScale = 1
                lineHeight = 1.8
                width = 46
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 280)
    }
}
