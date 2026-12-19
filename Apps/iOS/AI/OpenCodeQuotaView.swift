import SwiftUI
import AICore

struct OpenCodeQuotaView: View {
    @EnvironmentObject private var workspace: AIWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var quota: OpenCodeQuota?
    @State private var status: String?
    @State private var loading = false
    @State private var task: Task<Void, Never>?

    var body: some View {
        Form {
            if let profile = openCodeProfile {
                Section("服务") {
                    Text(profile.name.isEmpty ? profile.model : profile.name)
                    Text(profile.model).font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Section { Text("请先添加 OpenCode Go 服务。").foregroundStyle(.secondary) }
            }
            if let quota {
                Section("剩余额度") {
                    quotaRow("5 小时", quota.rolling)
                    quotaRow("本周", quota.weekly)
                    quotaRow("本月", quota.monthly)
                }
            }
            Section {
                Button(loading ? "正在读取额度…" : "刷新额度") { load() }
                    .disabled(loading || openCodeProfile == nil)
                if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .appSettingsChrome()
        .navigationTitle("OpenCode Go 额度")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { task?.cancel(); dismiss() } } }
        .task { load() }
        .onDisappear { task?.cancel() }
    }

    private var openCodeProfile: AIProfile? {
        workspace.settings.profiles.first { $0.providerKind == .openCodeGo }
    }

    private func quotaRow(_ title: String, _ window: OpenCodeQuota.Window) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text("剩余 \(Int(max(0, 100-window.percent).rounded()))%").monospacedDigit()
            }
            ProgressView(value: min(100, max(0, 100-window.percent)), total: 100)
            if let resetsAt = window.resetsAt {
                Text("重置：\(resetsAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func load() {
        guard let profile = openCodeProfile else { return }
        task?.cancel()
        loading = true
        status = nil
        task = Task {
            do {
                let value = try await OpenCodeQuotaClient().load(token: try workspace.key(for: profile))
                await MainActor.run { quota = value; status = "已更新"; loading = false }
            } catch {
                await MainActor.run { status = error.localizedDescription; loading = false }
            }
        }
    }
}
