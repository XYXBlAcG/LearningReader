import SwiftUI

struct MacRelaySettingsView: View {
    @ObservedObject var relay: MacRelayService

    var body: some View {
        Form {
            Section("iPhone → Mac 接力") {
                HStack(spacing: 10) {
                    Text("文件夹")
                    Text(relay.folderTitle)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Button(relay.hasFolder ? "更换" : "选择") { relay.chooseFolder() }
                    if relay.hasFolder {
                        Button("移除", role: .destructive) { relay.clearFolder() }
                    }
                }
                Toggle("接收 iPhone 任务", isOn: $relay.isEnabled)
                if let status = relay.statusText {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(relay.lastError == nil ? Color.secondary : Color.orange)
                }
                Text("iPhone 与 Mac 选择同一个 iCloud Drive 文件夹。Mac 需要保持运行；任务只传问题和文档，不包含 API Key。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
