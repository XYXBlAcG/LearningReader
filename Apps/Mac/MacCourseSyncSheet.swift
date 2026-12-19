import SwiftUI
import LearningCore

struct MacCourseSyncSheet: View {
    @ObservedObject var service: MacCourseSyncService
    let source: CourseSource
    let onFinished: () -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage("courseSyncShowCommitFiles") private var showCommitFiles = true
    @AppStorage("macCourseScriptConfirmed") private var scriptConfirmed = false
    @State private var didAutoStart = false
    @State private var reportedFinished = false
    @State private var showScriptConfirmation = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(minWidth: 680, minHeight: 520)
        .task {
            await service.prepare(source: source)
            autoStartIfNeeded()
        }
        .onChange(of: service.phase) { _, phase in
            if phase == .ready { autoStartIfNeeded() }
            if phase == .finished, !reportedFinished {
                reportedFinished = true
                onFinished()
            }
        }
        .onDisappear {
            if service.phase == .preparing || service.running { service.stop() }
        }
        .alert("运行 结束学习.py？", isPresented: $showScriptConfirmation) {
            Button("运行") {
                scriptConfirmed = true
                begin()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将运行课程目录中的 结束学习.py，执行校验、提交、合并远端并推送到 GitHub。")
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("同步课程：\(source.title)")
                    .font(.headline)
                HStack(spacing: 6) {
                    Text(service.phase.title)
                        .font(.caption)
                        .foregroundStyle(service.phase == .failed ? StudyAppearance.dangerText : Color.secondary)
                    if let proposal = service.proposal {
                        Text("分支 \(proposal.info.branch)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(service.usesScript ? "结束学习.py" : "内置 Git 流程")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            if service.running || service.phase == .preparing {
                ProgressView()
                    .controlSize(.small)
            }
            Button {
                closeSheet()
            } label: {
                Image(systemName: "xmark")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(service.running || service.phase == .preparing)
            .help(service.running || service.phase == .preparing ? "运行中请使用下方「停止并关闭」" : "关闭")
            .accessibilityLabel("关闭")
        }
        .padding(16)
    }

    @ViewBuilder private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let error = service.error, !error.isEmpty {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(StudyAppearance.dangerText)
                        .textSelection(.enabled)
                }

                if service.phase == .ready, showCommitFiles, !service.changes.isEmpty {
                    commitPreview
                } else if service.phase == .ready {
                    Text(service.changes.isEmpty ? "没有待提交的改动，将直接检查远端并推送。" : "已按设置跳过文件列表确认。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                logView
            }
            .padding(16)
        }
    }

    private var commitPreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("待提交文件")
                    .font(.subheadline.weight(.semibold))
                Text("\(service.changes.count) 个")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if service.usesScript {
                Text("结束学习.py 会按自己的同步范围重新暂存；下面是当前 git 状态预览。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                ForEach(service.changes) { change in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(change.badge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(color(for: change.kind))
                            .frame(width: 44, alignment: .leading)
                        Text(change.path)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .lineLimit(2)
                        if let old = change.oldPath {
                            Text("← \(old)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    if change.id != (service.changes.last?.id ?? "") {
                        Divider()
                    }
                }
            }
            .macInputSurface()
        }
    }

    private var logView: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("同步日志")
                .font(.subheadline.weight(.semibold))
            ScrollViewReader { proxy in
                ScrollView {
                    Text(service.log.isEmpty ? "等待开始…" : service.log)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .id("sync-log-bottom")
                }
                .frame(minHeight: 180)
                .macInputSurface()
                .onChange(of: service.log) { _, _ in
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo("sync-log-bottom", anchor: .bottom)
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if service.phase == .failed {
                Button("重试") {
                    didAutoStart = false
                    Task {
                        await service.prepare(source: source)
                        autoStartIfNeeded()
                    }
                }
            }
            Spacer(minLength: 0)
            if service.running || service.phase == .preparing {
                Button("停止并关闭", role: .destructive) { closeSheet() }
            } else if service.phase == .ready, showCommitFiles, !service.changes.isEmpty {
                Button("取消") { dismiss() }
                Button("确认并提交") {
                    begin()
                }
                .buttonStyle(MacCompactPrimaryButtonStyle())
            } else if service.phase == .ready {
                Button("取消") { dismiss() }
                Button("开始同步") {
                    begin()
                }
                .buttonStyle(MacCompactPrimaryButtonStyle())
            } else {
                Button("关闭") { closeSheet() }
            }
        }
        .padding(16)
    }

    private func closeSheet() {
        if service.phase == .preparing || service.running { service.stop() }
        dismiss()
    }

    private func autoStartIfNeeded() {
        guard service.phase == .ready, !didAutoStart else { return }
        guard !showCommitFiles || service.changes.isEmpty else { return }
        didAutoStart = true
        begin()
    }

    private func begin() {
        if service.usesScript, !scriptConfirmed {
            showScriptConfirmation = true
        } else {
            service.start()
        }
    }

    private func color(for kind: MacCourseChange.Kind) -> Color {
        switch kind {
        case .added, .untracked: return StudyAppearance.accentText
        case .modified: return .secondary
        case .deleted, .conflict: return StudyAppearance.dangerText
        case .renamed, .copied: return StudyAppearance.warningText
        case .other: return .secondary
        }
    }
}
