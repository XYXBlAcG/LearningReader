import SwiftUI
import AICore

enum MacRelayPresentation {
    static func phaseTitle(_ progress: AssistantRelayProgress?, fallback: String = "等待 Mac 接收") -> String {
        guard let progress else { return fallback }
        switch progress.phase {
        case .queued: return "排队中"
        case .accepted: return "Mac 已接收"
        case .thinking: return "正在生成"
        case .running: return progress.steps?.last ?? "正在运行"
        case .completed: return "已完成"
        case .failed: return "失败"
        case .cancelled: return "已取消"
        }
    }

    static func statusColor(_ status: AssistantRelayResult.Status) -> Color {
        switch status {
        case .done: return AppTheme.accentText
        case .failed: return AppTheme.dangerText
        case .cancelled: return .secondary
        }
    }

    static func statusTitle(_ status: AssistantRelayResult.Status) -> String {
        switch status {
        case .done: return "已完成"
        case .failed: return "失败"
        case .cancelled: return "已取消"
        }
    }
}

struct MacRelayLinkSheet: View {
    @ObservedObject var relay: AssistantRelayClient
    let onChooseFolder: () -> Void
    let onDismiss: () -> Void

    private var macStatusText: String {
        if relay.folderIssue != nil, !relay.isConfigured { return "接力文件夹不可用" }
        guard relay.isConfigured else { return "尚未选择接力文件夹" }
        if relay.macOnline {
            return "Mac 在线"
        }
        if let presence = relay.macPresence {
            return "Mac 离线，最近在线 " + presence.updatedAt.formatted(date: .omitted, time: .shortened)
        }
        return "等待 Mac 上线"
    }

    private var canRelay: Bool { relay.isConfigured }

    private var folderButtonTitle: String {
        if canRelay { return "更换接力文件夹…" }
        if relay.folderIssue != nil { return "重新选择接力文件夹…" }
        return "选择接力文件夹…"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    statusCard
                    VStack(alignment: .leading, spacing: 10) {
                        Text("连接步骤")
                            .font(.headline)
                        step(1, "iPhone 与 Mac 必须选择同一个 iCloud 云盘 文件夹：先在「文件」App → iCloud 云盘 中新建或找到共用文件夹，再在本页选择；不要选择「我的 iPhone」里的本机文件夹。然后在 Mac 的「知序设置 → 接力」选择同一个位置。如果 iPhone 已启用个人 iCloud 同步，也可以直接选择那个同步文件夹。")
                        step(2, "Mac 保持知序运行。Ask AI 不需要在 Mac 选择工作文件夹，Mac 用自己配置的知序模型直接回答，并把回答送回原会话。")
                        step(3, "课程任务在「Agent → Mac」中提交，选择 Mac 课程库里的本地文件夹或 iCloud Drive 课程；Mac 用本机 CLI 运行并展示改动，不会自动提交或推送。")
                        step(4, "iPhone 锁屏或切到后台不会影响 Mac 继续执行。重新打开知序后会导入结果和进度；重复同步不会重复插入回答。")
                        step(5, "任务、进度与结果不包含 API Key，只传播问题、上下文、日志与结果文件。")
                    }
                    Button(folderButtonTitle) {
                        onChooseFolder()
                    }
                    .buttonStyle(CompactPrimaryButtonStyle())
                    .frame(maxWidth: .infinity)
                }
                .padding(20)
            }
            .navigationTitle("Mac 接力")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { onDismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "desktopcomputer")
                    .font(.title3)
                    .foregroundStyle(AppTheme.accentText)
                    .frame(width: 38, height: 38)
                    .background(AppTheme.accent.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mac 接力")
                        .font(.callout.weight(.semibold))
                    HStack(spacing: 5) {
                        Circle()
                            .fill(relay.isConfigured && relay.macOnline ? AppTheme.accentText :
                                    (relay.folderIssue != nil && !relay.isConfigured ? AppTheme.dangerText : AppTheme.warningText))
                            .frame(width: 7, height: 7)
                        Text(macStatusText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            Divider()
            LabeledContent("接力文件夹") {
                Text(relay.folderName ?? (relay.isConfigured ? "使用个人 iCloud 同步文件夹" : "未选择"))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if let location = relay.folderLocationText {
                LabeledContent("位置") {
                    Text(location)
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                }
            }
            if let issue = relay.folderIssue {
                Label(issue, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(relay.isConfigured ? AppTheme.warningText : AppTheme.dangerText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if relay.pendingCount > 0 {
                Label("\(relay.pendingCount) 个任务等待 Mac 处理", systemImage: "clock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if relay.folderIssue == nil {
                Text("选择文件夹后，iPhone 与 Mac 都会读取同一个共享目录。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .padding(14)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous))
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.primaryForeground)
                .frame(width: 20, height: 20)
                .background(AppTheme.primaryFill, in: Circle())
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct MacAnswerPendingCard: View {
    let task: AssistantRelayTask
    let progress: AssistantRelayProgress?
    let online: Bool
    let onCancel: () -> Void

    private var stateText: String {
        if let progress, progress.phase == .completed { return "已完成，正在导入回答" }
        return MacRelayPresentation.phaseTitle(progress, fallback: online ? "等待 Mac 接收" : "Mac 离线，已排队")
    }

    private var partial: String? {
        let value = (progress?.partialMarkdown ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "desktopcomputer")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accentText)
                Text("Mac 接力")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accentText)
                Spacer(minLength: 0)
                if progress?.phase != .completed {
                    ProgressView().controlSize(.mini)
                }
                Button("取消") { onCancel() }
                    .font(.caption)
                    .buttonStyle(.borderless)
                    .disabled(progress?.phase == .cancelled)
            }
            Text(task.prompt)
                .font(.callout)
                .lineLimit(3)
                .textSelection(.enabled)
            HStack(spacing: 6) {
                Text(stateText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let tier = task.hintTier.flatMap(AIHintTier.init(rawValue:)) {
                    Text("提示：\(tier.title)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            if let partial {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Mac 正在返回的内容")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(partial)
                        .font(.caption)
                        .lineLimit(8)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: StudyAppearance.radiusControl, style: .continuous))
            }
            if !online, progress == nil {
                Text("Mac 暂时离线，任务会保存在共享文件夹中；Mac 上线后自动处理。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous))
    }
}

struct MacAgentTaskSection: View {
    @ObservedObject var relay: AssistantRelayClient
    @State private var showsHistory = true

    var body: some View {
        Group {
            if !relay.pendingCourseTasks.isEmpty || !relay.courseTaskResults.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(relay.pendingCourseTasks) { task in
                        pendingCard(task)
                    }
                    if !relay.courseTaskResults.isEmpty {
                        DisclosureGroup(isExpanded: $showsHistory) {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(relay.courseTaskResults.prefix(8)) { result in
                                    resultCard(result)
                                }
                            }
                            .padding(.top, 8)
                        } label: {
                            HStack(spacing: 6) {
                                Label("Mac 课程任务记录", systemImage: "desktopcomputer")
                                    .font(.subheadline.weight(.semibold))
                                Text("\(relay.courseTaskResults.count)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 0)
                                if let latest = relay.courseTaskResults.first {
                                    Text(MacRelayPresentation.statusTitle(latest.status))
                                        .font(.caption2)
                                        .foregroundStyle(MacRelayPresentation.statusColor(latest.status))
                                }
                            }
                        }
                        .tint(.secondary)
                    }
                }
            }
        }
    }

    private func pendingCard(_ task: AssistantRelayTask) -> some View {
        let progress = relay.progress[task.id]
        let partial = (progress?.partialMarkdown ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "desktopcomputer")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accentText)
                Text(task.title ?? "Mac 课程任务")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accentText)
                    .lineLimit(1)
                Spacer(minLength: 0)
                ProgressView().controlSize(.mini)
                Button("取消") { relay.cancelTask(task.id) }
                    .font(.caption)
                    .buttonStyle(.borderless)
            }
            Text(task.prompt)
                .font(.callout)
                .lineLimit(3)
                .textSelection(.enabled)
            HStack(spacing: 6) {
                Text(relay.macOnline ? MacRelayPresentation.phaseTitle(progress) : "Mac 离线，已排队")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let course = task.courseTitle {
                    Text(course)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            if let step = progress?.steps?.last, !step.isEmpty {
                Text(step)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if !partial.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Mac 实时输出")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(partial)
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(8)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: StudyAppearance.radiusControl, style: .continuous))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous))
    }

    private func resultCard(_ result: AssistantRelayResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: icon(for: result.status))
                    .font(.caption)
                    .foregroundStyle(MacRelayPresentation.statusColor(result.status))
                Text(result.title ?? "Mac 课程任务")
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                Spacer(minLength: 6)
                Text(MacRelayPresentation.statusTitle(result.status))
                    .font(.caption)
                    .foregroundStyle(MacRelayPresentation.statusColor(result.status))
            }
            if let summary = result.summary, !summary.isEmpty {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = result.error, !error.isEmpty, result.status != .done {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(result.status == .failed ? AppTheme.dangerText : .secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let changed = result.changedFiles, !changed.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("改动文件（尚未提交）")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    ForEach(changed, id: \.self) { path in
                        Label(path, systemImage: "doc.text")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            if let markdown = result.markdown?.trimmingCharacters(in: .whitespacesAndNewlines), !markdown.isEmpty {
                DisclosureGroup("查看 CLI 输出") {
                    ScrollView {
                        Text(markdown)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                    }
                    .frame(maxHeight: 200)
                }
            }
            if let log = result.log, !log.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                DisclosureGroup("查看运行日志") {
                    ScrollView {
                        Text(log)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                    }
                    .frame(maxHeight: 160)
                }
            }
            HStack(spacing: 6) {
                if let cli = result.cli { Text(cli) }
                if let course = result.payload?["courseTitle"] { Text(course) }
                Spacer(minLength: 0)
                Text(result.completedAt, format: .dateTime.month().day().hour().minute())
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous))
    }

    private func icon(for status: AssistantRelayResult.Status) -> String {
        switch status {
        case .done: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .cancelled: return "stop.circle"
        }
    }
}
