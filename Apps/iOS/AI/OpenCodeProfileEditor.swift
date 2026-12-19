import SwiftUI
import AICore

struct OpenCodeProfileEditor: View {
    @EnvironmentObject private var workspace: AIWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var models: [OpenCodeModel] = []
    @State private var selected: String?
    @State private var loading = false
    @State private var status: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        Form {
            Section("API") {
                SecureField("OpenCode API Key", text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(loading ? "正在读取模型目录…" : "读取模型目录") { load() }
                    .disabled(loading || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
            }
            if !models.isEmpty {
                Section("模型") {
                    ForEach(models) { model in
                        Button { selected = model.id } label: {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(model.name).foregroundStyle(.primary)
                                    Text(model.id).font(.caption).foregroundStyle(.secondary)
                                    HStack(spacing: 8) {
                                        if model.supportsImages { Label("图片", systemImage: "photo") }
                                        if let context = model.limit?.context { Text("上下文 \(context)") }
                                        if let input = model.inputPrice { Text("输入 $\(input)/M") }
                                        if let output = model.outputPrice { Text("输出 $\(output)/M") }
                                    }.font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if selected == model.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
                            }
                        }.buttonStyle(.plain)
                    }
                }
            }
            Section {
                Button("保存并用于文字讲解") { save() }
                    .disabled(selected == nil || loading || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Text("只保存 API Key；模型地址、协议、上下文和价格从 OpenCode 目录读取。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .appSettingsChrome()
        .navigationTitle("OpenCode Go")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { task?.cancel(); dismiss() } } }
        .onDisappear { task?.cancel() }
    }

    private func load() {
        task?.cancel()
        loading = true
        status = nil
        let token = key.trimmingCharacters(in: .whitespacesAndNewlines)
        task = Task {
            do {
                let loaded = try await OpenCodeCatalogClient().load(token: token)
                await MainActor.run {
                    models = loaded
                    selected = loaded.first(where: { $0.supportsImages })?.id ?? loaded.first?.id
                    status = loaded.isEmpty ? "目录没有可用模型。" : "已读取 \(loaded.count) 个模型。"
                    loading = false
                }
            } catch {
                await MainActor.run { status = error.localizedDescription; loading = false }
            }
        }
    }

    private func save() {
        guard let selected, let model = models.first(where: { $0.id == selected }), let profile = model.profile() else {
            status = "请选择一个模型。"
            return
        }
        do {
            try workspace.save(profile, key: key, asTextDefault: true)
            dismiss()
        } catch {
            status = error.localizedDescription
        }
    }
}
