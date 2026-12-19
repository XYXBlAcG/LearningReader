import SwiftUI
import AICore

struct MacTaskCenterView: View {
    @ObservedObject var relay: MacRelayService
    @ObservedObject var ai: MacAIService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    @AppStorage("settingsTab") private var settingsTab = "general"
    @AppStorage("macTaskSelectedCourse") private var selectedCourseID = ""
    @AppStorage("macTaskCLIChoice") private var cliChoice = "auto"
    @State private var selectedID: UUID?
    @State private var prompt = ""
    @State private var localIssue: String?

    private var profile: AIProfile? { ai.settings.profile(forImage: false) }

    private var usableDetections: [RelayCLIDetection] {
        relay.cliDetections.filter { $0.isReady(for: profile) }
    }

    private var cliReady: Bool {
        if cliChoice == "auto" { return !usableDetections.isEmpty }
        return usableDetections.contains { $0.kind.rawValue == cliChoice }
    }

    private var activeDetection: RelayCLIDetection? {
        if cliChoice == "auto" {
            for kind in [RelayCLIKind.codex, .claude] {
                if let match = usableDetections.first(where: { $0.kind == kind }) { return match }
            }
            return usableDetections.first
        }
        return usableDetections.first { $0.kind.rawValue == cliChoice }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                leftPane
                    .frame(width: 360)
                Divider()
                detailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 960, minHeight: 660)
        .preferredColorScheme(appearanceScheme)
        .task {
            await relay.refreshCLIDetections()
            syncSelection()
            ensureCourseSelection()
        }
        .onAppear {
            syncSelection()
            ensureCourseSelection()
        }
        .onChange(of: relay.sortedRecords.map(\.id)) { _, _ in syncSelection() }
        .onChange(of: relay.availableCourses.map(\.id)) { _, _ in ensureCourseSelection() }
        .onChange(of: usableDetections.map(\.id)) { _, ids in
            if cliChoice != "auto", !ids.contains(cliChoice) { cliChoice = "auto" }
        }
    }

    @AppStorage("appearance") private var appearance = AppearancePreference.system
    private var appearanceScheme: ColorScheme? { appearance.scheme }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("任务")
                    .font(.title3.weight(.semibold))
                Text("本机课程任务与来自 iPhone 的接力")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            HStack(spacing: 5) {
                Circle()
                    .fill(relay.onlineStatusText == "在线" ? StudyAppearance.accentText : StudyAppearance.warningText)
                    .frame(width: 7, height: 7)
                Text("Mac " + relay.onlineStatusText)
                    .font(.caption)
                    .lineLimit(1)
            }
            .help(relay.iphoneStatusText)
            Label(relay.iphoneStatusText, systemImage: "iphone")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Button {
                openRelaySettings()
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("接力设置")
            .accessibilityLabel("接力设置")
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("关闭")
            .accessibilityLabel("关闭任务")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var leftPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                localComposer
                if !relay.sortedRecords.isEmpty {
                    Divider()
                    HStack {
                        Text("任务记录")
                            .font(.headline)
                        Spacer()
                        if relay.activeCount > 0 {
                            Text("\(relay.activeCount) 进行中")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(relay.sortedRecords) { record in
                            taskRow(record)
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    private var localComposer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("本机课程任务")
                    .font(.headline)
                Spacer()
                Menu {
                    if relay.cliDetections.isEmpty {
                        Text("正在检测本机执行工具…")
                    } else {
                        ForEach(relay.cliDetections) { detection in
                            Section {
                                Text(relay.cliDetail(for: detection))
                            } header: {
                                Text(detection.kind.displayName + (detection.version.map { " \($0)" } ?? ""))
                            }
                        }
                    }
                    Divider()
                    Button("打开 AI 设置…", systemImage: "sparkles") { openAISettings() }
                } label: {
                    Image(systemName: "wrench.and.screwdriver")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("查看全部执行工具与不可用原因")
                .accessibilityLabel("执行工具检测")
                Button("重新检测", systemImage: "arrow.clockwise") {
                    Task { await relay.refreshCLIDetections() }
                }
                .labelStyle(.iconOnly)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .buttonStyle(.borderless)
                .help("重新检测 Codex 与 Claude Code")
                .accessibilityLabel("重新检测 CLI")
            }
            if relay.availableCourses.isEmpty {
                Text("Mac 课程库还没有本地文件夹或 iCloud Drive 课程。先在课程库添加课程，才能运行课程任务。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                    GridRow {
                        Text("课程")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(width: 32, alignment: .leading)
                        Picker("", selection: $selectedCourseID) {
                            ForEach(relay.availableCourses) { course in
                                Text(course.title).tag(course.id)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onChange(of: selectedCourseID) { _, value in
                            if !relay.availableCourses.contains(where: { $0.id == value }),
                               let first = relay.availableCourses.first {
                                selectedCourseID = first.id
                            }
                        }
                    }
                    GridRow {
                        Text("CLI")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(width: 32, alignment: .leading)
                        Picker("", selection: $cliChoice) {
                            Text("自动（推荐）").tag("auto")
                            ForEach(usableDetections) { detection in
                                Text(detection.kind.displayName + (detection.version.map { " \($0)" } ?? ""))
                                    .tag(detection.kind.rawValue)
                            }
                        }
                        .disabled(usableDetections.isEmpty)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                cliStatus
                MacMultilineInput(placeholder: "描述要让 CLI 在课程目录中完成的修改，例如：整理第 3 章笔记的公式与表格。",
                                  text: $prompt, minHeight: 140, maxHeight: 220, font: .callout,
                                  nsFont: .preferredFont(forTextStyle: .callout),
                                  accessibilityLabel: "任务内容")
                if let localIssue {
                    Text(localIssue)
                        .font(.caption)
                        .foregroundStyle(StudyAppearance.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(alignment: .center, spacing: 8) {
                    Text("只在课程目录内运行，不自动 commit / push")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("开始任务") { startLocalTask() }
                        .buttonStyle(MacCompactPrimaryButtonStyle())
                        .disabled(prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedCourseID.isEmpty || !cliReady)
                }

            }
        }
    }

    @ViewBuilder private var cliStatus: some View {
        if relay.cliDetections.isEmpty {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("正在检测本机执行工具…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if usableDetections.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(StudyAppearance.warningText)
                        .frame(width: 18)
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(cliUnavailableTitle)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(StudyAppearance.warningText)
                        Text(cliUnavailableDetail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if profile == nil {
                    Button("打开 AI 设置") { openAISettings() }
                        .controlSize(.small)
                }
            }
            .padding(10)
            .background(StudyAppearance.warningSurface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard))
        } else if let active = activeDetection {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(StudyAppearance.accentText)
                Text("当前使用：" + active.kind.displayName + (active.version.map { " \($0)" } ?? "") + "（知序 AI 配置）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var cliUnavailableTitle: String {
        if profile == nil { return "尚未配置知序 AI 服务" }
        if relay.cliDetections.allSatisfy({ !$0.installed }) { return "未检测到可用的执行工具" }
        return "当前 AI 服务与已安装的执行工具不兼容"
    }

    private var cliUnavailableDetail: String {
        if profile == nil {
            return "先在 AI 设置中配置文字服务，任务会使用知序的模型与凭据。"
        }
        if relay.cliDetections.allSatisfy({ !$0.installed }) {
            return "安装 Codex 或 Claude Code 后点重新检测；可用工具会显示在上面的选择框中。"
        }
        return relay.cliDetections.filter(\.installed)
            .map { "\($0.kind.displayName)：\(relay.cliDetail(for: $0))" }
            .joined(separator: " ")
    }

    private func taskRow(_ record: MacTaskRecord) -> some View {
        Button {
            selectedID = record.id
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: icon(for: record))
                        .font(.callout)
                        .foregroundStyle(statusColor(record.status))
                        .frame(width: 18)
                        .padding(.top, 1)
                    Text(record.title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if record.status == .running {
                        ProgressView().controlSize(.mini)
                    }
                }
                HStack(spacing: 5) {
                    Text(record.source.title)
                    Text(record.modeTitle)
                    if let cli = record.cli {
                            Text(cli)
                    }
                    Spacer(minLength: 0)
                    Text(record.updatedAt, format: .dateTime.month().day().hour().minute())
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                Text(record.statusTitle)
                    .font(.caption)
                    .foregroundStyle(statusColor(record.status))
                    .lineLimit(1)
            }
            .padding(8)
            .background(selectedID == record.id ? StudyAppearance.accentSurface : Color.clear,
                        in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var detailPane: some View {
        if let record = relay.records.first(where: { $0.id == selectedID }) {
            detail(record)
        } else if relay.sortedRecords.isEmpty {
            ContentUnavailableView {
                Label("开始一个任务", systemImage: "checklist")
            } description: {
                Text(emptyTasksDescription)
            } actions: {
                if !relay.hasFolder || relay.folderIssue != nil || !relay.isEnabled {
                    Button("打开接力设置") { openRelaySettings() }
                        .buttonStyle(MacCompactPrimaryButtonStyle())
                    if profile == nil {
                        Button("配置 AI 服务") { openAISettings() }
                    }
                } else if profile == nil {
                    Button("配置 AI 服务") { openAISettings() }
                        .buttonStyle(MacCompactPrimaryButtonStyle())
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label("选择一个任务", systemImage: "tray.full")
            } description: {
                Text("查看实时步骤、回答、课程改动与运行日志。")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var emptyTasksDescription: String {
        var lines = ["在左侧选择课程并填写任务后点「开始任务」。任务只修改本地课程文件，不会自动提交。"]
        if let issue = relay.folderIssue {
            lines.append("接力文件夹不可用：\(issue) 请在接力设置中重新选择。")
        } else if !relay.hasFolder {
            lines.append("手机交接尚未设置：在接力设置中与 iPhone 选择同一个 iCloud 文件夹。")
        } else if !relay.isEnabled {
            lines.append("Mac 接力已关闭：可在接力设置中启用。")
        }
        if usableDetections.isEmpty {
            lines.append("当前没有可用执行工具：按左侧提示配置 AI 服务或安装兼容工具。")
        }
        return lines.joined(separator: "\n\n")
    }

    private func detail(_ record: MacTaskRecord) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(record.title)
                            .font(.title3.weight(.semibold))
                            .textSelection(.enabled)
                        HStack(spacing: 6) {
                            Text(record.source.title)
                                    Text(record.modeTitle)
                                    Text(record.statusTitle)
                                .foregroundStyle(statusColor(record.status))
                            if let cli = record.cli {
                                            Text(cli)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if record.status.isActive {
                        Button("取消任务", role: .destructive) {
                            relay.cancelTask(record)
                        }
                        .disabled(record.phaseText == "正在取消…")
                    }
                }
                if record.status.isActive {
                    HStack(spacing: 8) {
                        if record.status == .running { ProgressView().controlSize(.small) }
                        Text(record.phaseText.isEmpty ? record.status.title : record.phaseText)
                            .font(.callout)
                        Spacer()
                        Text(record.updatedAt, format: .dateTime.hour().minute().second())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .background(StudyAppearance.accentSurface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard))
                }
                VStack(alignment: .leading, spacing: 5) {
                    if let course = record.courseTitle {
                        infoRow("课程", course)
                    }
                    if let hint = record.hintTier.flatMap(AIHintTier.init(rawValue:)) {
                        infoRow("提示层级", hint.title)
                    }
                    infoRow("创建时间", record.createdAt.formatted(date: .abbreviated, time: .shortened))
                    if let completed = record.completedAt {
                        infoRow("完成时间", completed.formatted(date: .abbreviated, time: .shortened))
                    }
                }
                if let error = record.error, !error.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(StudyAppearance.warningText)
                            .font(.caption)
                            .frame(width: 18)
                            .padding(.top, 2)
                        Text(error)
                            .font(.callout)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(StudyAppearance.warningSurface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard))
                }
                if !record.summary.isEmpty {
                    infoRow("概要", record.summary)
                }
                if !record.changedFiles.isEmpty {
                    GroupBox("改动文件（尚未提交）") {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(record.changedFiles, id: \.self) { path in
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "doc.text")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .frame(width: 18)
                                        .padding(.top, 1)
                                    Text(path)
                                        .font(.callout)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                    }
                }
                if !record.steps.isEmpty {
                    GroupBox("执行步骤") {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(record.steps.enumerated()), id: \.offset) { _, step in
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "checkmark.circle")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .frame(width: 18)
                                        .padding(.top, 1)
                                    Text(step)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                    }
                }
                GroupBox(record.mode == "answer" ? "回答" : "结果") {
                    if record.partialMarkdown.isEmpty {
                        Text(record.status.isActive ? "等待内容…" : "没有可显示的内容。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(6)
                    } else {
                        ScrollView {
                            Text(record.partialMarkdown)
                                .font(.body)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(minHeight: 120, maxHeight: record.mode == "answer" ? 340 : 260)
                        .padding(6)
                    }
                }
                if !record.log.isEmpty {
                    DisclosureGroup("运行日志") {
                        ScrollView {
                            Text(record.log)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 180)
                        .padding(.top, 4)
                    }
                }
                DisclosureGroup("原始任务") {
                    Text(record.prompt)
                        .font(.callout)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                }
            }
            .padding(18)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)
            Text(value)
                .font(.callout)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func statusColor(_ status: MacTaskRecord.Status) -> Color {
        switch status {
        case .queued: return .secondary
        case .running, .completed: return StudyAppearance.accentText
        case .failed: return StudyAppearance.warningText
        case .cancelled: return .secondary
        }
    }

    private func icon(for record: MacTaskRecord) -> String {
        switch record.status {
        case .queued: return "clock"
        case .running: return "arrow.triangle.2.circlepath"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .cancelled: return "stop.circle"
        }
    }

    private func startLocalTask() {
        guard !selectedCourseID.isEmpty else {
            localIssue = "请选择课程。"
            return
        }
        let cli = cliChoice == "auto" ? nil : cliChoice
        if let id = relay.startLocalCourseTask(courseID: selectedCourseID, cli: cli, prompt: prompt) {
            selectedID = id
            prompt = ""
            localIssue = nil
        } else {
            localIssue = relay.lastError ?? "无法开始课程任务。"
        }
    }

    private func openRelaySettings() {
        settingsTab = "relay"
        dismiss()
        DispatchQueue.main.async { openSettings() }
    }

    private func openAISettings() {
        settingsTab = "ai"
        dismiss()
        DispatchQueue.main.async { openSettings() }
    }

    private func syncSelection() {
        if let selectedID, relay.records.contains(where: { $0.id == selectedID }) { return }
        selectedID = relay.sortedRecords.first?.id
    }

    private func ensureCourseSelection() {
        let ids = relay.availableCourses.map(\.id)
        if ids.contains(selectedCourseID) { return }
        if let saved = ids.first(where: { $0 == selectedCourseID }) {
            selectedCourseID = saved
        } else if let first = ids.first {
            selectedCourseID = first
        } else if !selectedCourseID.isEmpty {
            selectedCourseID = ""
        }
    }
}
