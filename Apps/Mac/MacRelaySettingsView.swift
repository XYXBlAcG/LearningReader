import SwiftUI
import AICore

struct MacRelaySettingsView: View {
    @ObservedObject var relay: MacRelayService
    @ObservedObject var ai: MacAIService

    private var profile: AIProfile? { ai.settings.profile(forImage: false) }

    var body: some View {
        Form {
            Section("配对与状态") {
                LabeledContent("接力文件夹") {
                    HStack(spacing: 8) {
                        Text(relay.folderTitle)
                            .foregroundStyle(relay.hasFolder ? .primary : .secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button(relay.hasFolder ? "更换" : "选择") { relay.chooseFolder() }
                        if relay.hasFolder {
                            Button("移除", role: .destructive) { relay.clearFolder() }
                        }
                    }
                }
                if let location = relay.folderLocationText {
                    LabeledContent("位置") {
                        Text(location)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.trailing)
                    }
                }
                Toggle("接收 iPhone 任务", isOn: $relay.isEnabled)
                LabeledContent("Mac 状态") {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(relay.onlineStatusText == "在线" ? StudyAppearance.accentText : StudyAppearance.warningText)
                            .frame(width: 7, height: 7)
                        Text(relay.onlineStatusText)
                    }
                }
                LabeledContent("iPhone 状态") {
                    Text(relay.iphoneStatusText)
                        .foregroundStyle(.secondary)
                }
                if let issue = relay.folderIssue {
                    Label(issue, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(relay.hasFolder && relay.folderLocationText == nil ? StudyAppearance.dangerText : StudyAppearance.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let status = relay.statusText {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(relay.lastError == nil ? Color.secondary : StudyAppearance.warningText)
                }
                if relay.hasFolder, relay.iphonePresence == nil, let location = relay.folderLocationText {
                    Text("iPhone 还没有连接到这个文件夹。请在 iPhone 的「问 AI → Mac 接力」中选择同一位置：\(location)。iPhone 选到「我的 iPhone」本机文件夹时，Mac 无法读取。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section("使用方式") {
                Text("在 iPhone 的「问 AI → Mac 接力」选择同一个 iCloud 文件夹后，交给 Mac 的任务会显示在任务中心，完成后结果会自动回到原会话。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                DisclosureGroup("详细说明") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("1. iPhone 与 Mac 必须选择同一个 iCloud 云盘文件夹，不要选择「我的 iPhone」里的本机文件夹。")
                        Text("2. Mac 保持运行；iPhone 锁屏或切到后台后，Mac 会继续完成任务。")
                        Text("3. 「问 AI」直接使用 Mac 的知序 AI 回答，不需要选择工作文件夹。")
                        Text("4. 课程任务由本机已安装的 CLI 在课程目录内修改文件，不会自动提交或推送，改动需由你确认后同步。")
                        Text("任务、进度与结果只包含问题、上下文、日志和答案，不包含 API Key。")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
                }
            }

            Section("对 iPhone 可见的本地课程") {
                if relay.availableCourses.isEmpty {
                    Text("暂无可用的 Mac 本地课程。请在课程库添加本地文件夹或 iCloud Drive 课程。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(relay.availableCourses) { course in
                        Label(course.title, systemImage: "book.closed")
                    }
                }
            }

            Section("本机 CLI") {
                if relay.cliDetections.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在检测 Codex 与 Claude Code…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(relay.cliDetections) { detection in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: detection.isReady(for: profile) ? "checkmark.circle.fill" : "xmark.circle")
                                .foregroundStyle(detection.isReady(for: profile) ? StudyAppearance.accentText : Color.secondary)
                                .frame(width: 18)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(detection.kind.displayName + (detection.version.map { " \($0)" } ?? ""))
                                    .font(.callout)
                                Text(relay.cliDetail(for: detection))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Text(detection.isReady(for: profile) ? "可用" : "不可用")
                                .font(.caption)
                                .foregroundStyle(detection.isReady(for: profile) ? StudyAppearance.accentText : Color.secondary)
                        }
                    }
                }
                HStack(spacing: 8) {
                    Text("CLI 只使用知序当前默认文字服务的地址、模型与 Key，并运行在临时隔离目录中，不读取 CLI 自己的登录或模型配置。Codex 需要 Responses 兼容服务，Claude Code 需要 Anthropic Messages 兼容服务。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("重新检测") {
                        Task { await relay.refreshCLIDetections() }
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
        .macSettingsChrome()
        .task { await relay.refreshCLIDetections() }
    }
}
