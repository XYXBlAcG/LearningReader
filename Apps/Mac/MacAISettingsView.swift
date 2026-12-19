import SwiftUI
import AICore

@MainActor
final class MacAISettingsDraft: ObservableObject {
    @Published var selectedID: UUID?
    @Published var profile = AIProfile()
    @Published var key = ""
    @Published var isNew = false
    @Published var error: String?

    var canSave: Bool {
        !profile.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func prepare(_ service: MacAIService) {
        guard selectedID == nil, let first = service.settings.profiles.first else { return }
        load(first)
    }

    func load(_ profile: AIProfile) {
        self.profile = profile
        key = ""
        isNew = false
        error = nil
        selectedID = profile.id
    }

    func startNew() {
        profile = AIProfile(name: "新服务")
        key = ""
        isNew = true
        selectedID = nil
        error = nil
    }

    func save(into service: MacAIService) {
        do {
            try service.save(profile: profile, key: key)
            isNew = false
            key = ""
            error = nil
            if selectedID == nil { selectedID = profile.id }
        } catch let failure { error = failure.localizedDescription }
    }

    func delete(from service: MacAIService) {
        guard let id = selectedID,
              let profile = service.settings.profiles.first(where: { $0.id == id }) else { return }
        do {
            try service.remove(profile)
            selectedID = nil
            if let first = service.settings.profiles.first { load(first) } else { startNew() }
        } catch let failure { error = failure.localizedDescription }
    }
}

struct MacAISettingsPane: View {
    @ObservedObject var service: MacAIService
    @StateObject private var draft: MacAISettingsDraft
    @State private var confirmsDelete = false
    var onSave: (() -> Void)?
    private let ownsDraft: Bool

    init(service: MacAIService, draft: MacAISettingsDraft? = nil, onSave: (() -> Void)? = nil) {
        self.service = service
        self.onSave = onSave
        ownsDraft = draft == nil
        _draft = StateObject(wrappedValue: draft ?? MacAISettingsDraft())
    }

    var body: some View {
        HStack(spacing: 0) {
            profileList
                .frame(width: 200)
            Divider()
            editor
                .frame(minWidth: 300, maxWidth: .infinity)
        }
        .background(StudyAppearance.macCanvas)
        .onAppear { draft.prepare(service) }
    }

    private var profileList: some View {
        VStack(spacing: 0) {
            List(selection: $draft.selectedID) {
                ForEach(service.settings.profiles) { profile in
                    Text(profile.name.isEmpty ? profile.model : profile.name)
                        .tag(profile.id)
                }
            }
            .scrollContentBackground(.hidden)
            .background(StudyAppearance.macCanvas)
            .onChange(of: draft.selectedID) { _, id in
                guard let id, let profile = service.settings.profiles.first(where: { $0.id == id }) else { return }
                draft.load(profile)
            }
            Divider()
            HStack(spacing: 6) {
                Button("新建", systemImage: "plus") { draft.startNew() }
                Button("删除", systemImage: "trash") { confirmsDelete = true }
                    .disabled(draft.selectedID == nil)
                Spacer()
                if ownsDraft {
                    Button("保存") { draft.save(into: service) }
                        .disabled(!draft.canSave)
                } else if let onSave {
                    Button("保存") { onSave() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!draft.canSave)
                }
            }
            .padding(6)
            .confirmationDialog("删除这个 AI 服务？", isPresented: $confirmsDelete, titleVisibility: .visible) {
                Button("删除服务及 API Key", role: .destructive) { draft.delete(from: service) }
            } message: {
                Text("会删除该服务的配置，并同时从钥匙串移除对应的 API Key。")
            }
        }
    }

    private var editor: some View {
        Form {
            Section("默认服务") {
                Picker("文字服务", selection: Binding<UUID?>(
                    get: { service.settings.textProfileID },
                    set: { service.setDefaultProfile($0, image: false) }
                )) {
                    Text("无").tag(nil as UUID?)
                    ForEach(service.settings.profiles) { profile in
                        Text(profile.name.isEmpty ? profile.model : profile.name).tag(Optional(profile.id))
                    }
                }
                Picker("图片服务", selection: Binding<UUID?>(
                    get: { service.settings.imageProfileID },
                    set: { service.setDefaultProfile($0, image: true) }
                )) {
                    Text("无").tag(nil as UUID?)
                    ForEach(service.settings.profiles.filter(\.supportsImages)) { profile in
                        Text(profile.name.isEmpty ? profile.model : profile.name).tag(Optional(profile.id))
                    }
                }
                Picker("下一步建议", selection: Binding<UUID?>(
                    get: { service.settings.suggestionProfileID },
                    set: { service.setSuggestionProfile($0) }
                )) {
                    Text("跟随文字服务").tag(nil as UUID?)
                    ForEach(service.settings.profiles) { profile in
                        Text(profile.name.isEmpty ? profile.model : profile.name).tag(Optional(profile.id))
                    }
                }
                Text("用于预测你接下来可能想问的问题。建议选一个支持低推理强度的快模型；会显式使用低推理强度，未指定时跟随文字服务。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("服务") {
                TextField("名称", text: $draft.profile.name, prompt: Text("例如 OpenAI"))
                Picker("接口协议", selection: $draft.profile.api) {
                    ForEach(AIProtocol.allCases, id: \.self) { protocolType in
                        Text(protocolType.title).tag(protocolType)
                    }
                }
                .onChange(of: draft.profile.api) { _, api in
                    if draft.profile.baseURL.isEmpty || draft.profile.baseURL == AIProtocol.chatCompletions.defaultURL
                        || draft.profile.baseURL == AIProtocol.responses.defaultURL
                        || draft.profile.baseURL == AIProtocol.anthropic.defaultURL
                        || draft.profile.baseURL == AIProtocol.gemini.defaultURL {
                        draft.profile.baseURL = api.defaultURL
                    }
                }
                TextField("API 地址", text: $draft.profile.baseURL, prompt: Text("https://api.openai.com/v1"))
                TextField("模型 ID", text: $draft.profile.model, prompt: Text("例如 gpt-5.2"))
                SecureField("API Key", text: $draft.key, prompt: Text(draft.isNew || draft.key.isEmpty ? "输入 API Key" : "已保存，留空则不修改"))
                Toggle("支持图片", isOn: $draft.profile.supportsImages)
            }
            if let error = draft.error {
                Text(error).foregroundStyle(StudyAppearance.dangerText).font(.caption)
            }
            Section("讲解方式") {
                Toggle("先提示后答案", isOn: Binding(
                    get: { service.settings.socraticExplanations },
                    set: { service.updateBehavior(socratic: $0) }
                ))
            }
            Section("本地讲解") {
                Toggle("自动保存讲解", isOn: Binding(
                    get: { service.settings.autoSaveExplanations },
                    set: { service.updateBehavior(autoSave: $0) }
                ))
            }
            Section("文章上下文") {
                Toggle("默认使用整篇文章", isOn: Binding(
                    get: { service.settings.includeDocumentByDefault },
                    set: { service.updateBehavior(includeDocument: $0) }
                ))
            }
        }
        .formStyle(.grouped)
        .macSettingsChrome()
    }
}

struct MacAISettingsView: View {
    @ObservedObject var service: MacAIService
    @Environment(\.dismiss) private var dismiss
    @StateObject private var draft = MacAISettingsDraft()

    var body: some View {
        VStack(spacing: 0) {
            MacAISettingsPane(service: service, draft: draft)
            Divider()
            HStack {
                Button("关闭") { dismiss() }
                Spacer()
                if let error = draft.error {
                    Text(error).font(.caption).foregroundStyle(StudyAppearance.dangerText).lineLimit(2)
                }
                Button("保存") { draft.save(into: service) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!draft.canSave)
            }
            .padding(12)
        }
        .background(StudyAppearance.macCanvas)
    }
}
