import SwiftUI
import UIKit
import AICore

struct AISettingsView: View {
    @EnvironmentObject private var workspace: AIWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDeletion: IndexSet?
    private var memorySummary: String {
        let memory = workspace.learningMemory
        let notes = memory.activeNotes.count
        if notes > 0 { return "\(notes) 条观察" }
        if memory.hasProfile { return "已建立学习画像" }
        return memory.isEmpty ? "未建立" : "已保存偏好"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("服务") {
                    ForEach(workspace.settings.profiles) { profile in
                        NavigationLink { AIProfileEditor(profile: profile) } label: {
                            VStack(alignment: .leading) {
                                Text(profile.name.isEmpty ? profile.model : profile.name)
                                Text(profile.model).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.onDelete { indexes in
                        pendingDeletion = indexes
                    }
                    NavigationLink("添加 OpenCode Go") { OpenCodeProfileEditor() }
                    NavigationLink("添加其他服务") { AIProfileEditor(profile: AIProfile()) }
                    if workspace.settings.profiles.contains(where: { $0.providerKind == .openCodeGo }) {
                        NavigationLink("OpenCode Go 剩余额度") { OpenCodeQuotaView() }
                    }
                }
                Section("默认服务") {
                    if let profile=workspace.settings.profile(forImage:false) { Text("当前讲解："+(profile.name.isEmpty ? profile.model : profile.name)).font(.callout) }
                    Picker("文字", selection: Binding(get: { workspace.settings.textProfileID }, set: { value in
                        var settings = workspace.settings; settings.textProfileID = value; workspace.update(settings)
                    })) {
                        Text("未选择").tag(Optional<UUID>.none)
                        ForEach(workspace.settings.profiles) { profile in Text(profile.name.isEmpty ? profile.model : profile.name).tag(Optional(profile.id)) }
                    }
                    Picker("图片", selection: Binding(get: { workspace.settings.imageProfileID }, set: { value in
                        var settings = workspace.settings; settings.imageProfileID = value; workspace.update(settings)
                    })) {
                        Text("使用文字服务（须支持图片）").tag(Optional<UUID>.none)
                        ForEach(workspace.settings.profiles.filter(\.supportsImages)) { profile in Text(profile.name.isEmpty ? profile.model : profile.name).tag(Optional(profile.id)) }
                    }
                    Picker("下一步建议", selection: Binding(get: { workspace.settings.suggestionProfileID }, set: { value in
                        var settings = workspace.settings; settings.suggestionProfileID = value; workspace.update(settings)
                    })) {
                        Text("跟随文字服务").tag(Optional<UUID>.none)
                        ForEach(workspace.settings.profiles) { profile in Text(profile.name.isEmpty ? profile.model : profile.name).tag(Optional(profile.id)) }
                    }
                    Text("用于预测你接下来可能想问的问题。建议选一个支持低推理强度的快模型；会显式使用低推理强度，未指定时跟随文字服务。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section {
                    NavigationLink("长按菜单操作") { AIActionSettingsView() }
                    NavigationLink("讲解提示词") { AIPromptEditor() }
                    Toggle("AI 任务调试模式", isOn: Binding(
                        get: { UserDefaults.standard.bool(forKey: AITaskDebugStore.enableKey) },
                        set: { UserDefaults.standard.set($0, forKey: AITaskDebugStore.enableKey) }))
                } footer: {
                    Text("开启后记录每个任务的请求、思考与输出，仅保存在本机；在任务列表长按任务可查看调试日志。")
                }
                Section("讲解方式") {
                    NavigationLink {
                        LearningMemoryView()
                    } label: {
                        LabeledContent("学习档案与讲解偏好", value: memorySummary)
                    }
                    Toggle("先提示后答案",isOn:Binding(get:{workspace.settings.socraticExplanations},set:{value in var settings=workspace.settings;settings.socraticExplanations=value;workspace.update(settings)}))
                }
                Section("本地讲解") {
                    Toggle("自动保存讲解",isOn:Binding(get:{workspace.settings.autoSaveExplanations},set:{value in var settings=workspace.settings;settings.autoSaveExplanations=value;workspace.update(settings)}))
                }
                Section("文章上下文") {
                    Toggle("每次询问是否使用全文",isOn:Binding(get:{workspace.settings.askForContext},set:{value in var settings=workspace.settings;settings.askForContext=value;workspace.update(settings)}))
                    Toggle("默认使用整篇文章",isOn:Binding(get:{workspace.settings.includeDocumentByDefault},set:{value in var settings=workspace.settings;settings.includeDocumentByDefault=value;workspace.update(settings)}))
                }
            }
            .appSettingsChrome()
            .navigationTitle("AI 设置")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .alert("AI 设置", isPresented: Binding(get: { workspace.issue != nil }, set: { if !$0 { workspace.issue = nil } })) {
                Button("知道了") { workspace.issue = nil }
            } message: { Text(workspace.issue ?? "") }
            .confirmationDialog("删除 AI 服务？", isPresented: Binding(
                get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
            ), titleVisibility: .visible, presenting: pendingDeletion) { indexes in
                Button("删除服务", role: .destructive) {
                    let profiles = indexes.compactMap { workspace.settings.profiles.indices.contains($0) ? workspace.settings.profiles[$0] : nil }
                    profiles.forEach(workspace.remove)
                }
                Button("取消", role: .cancel) {}
            } message: { indexes in
                Text("将删除 \(indexes.count) 个服务配置和对应 API Key，无法撤销。")
            }
            .dismissKeyboardToolbar()
        }
    }
}

struct AIProfileEditor: View {
    @EnvironmentObject private var workspace: AIWorkspace
    @Environment(\.dismiss) private var dismiss
    @State var profile: AIProfile
    @State private var key = ""
    @State private var status: String?
    @State private var statusIsError = false
    @State private var lastTestImage: Bool?
    @State private var testing = false
    @State private var task: Task<Void, Never>?

    var body: some View {
        Form {
            Section {
                TextField("配置名称", text: $profile.name)
                Picker("接口", selection: $profile.api) {
                    ForEach(AIProtocol.allCases, id: \.self) { Text($0.title).tag($0) }
                }.onChange(of: profile.api) { old, new in
                    if profile.baseURL == old.defaultURL { profile.baseURL = new.defaultURL }
                    profile.reasoning=nil
                }
                TextField("API 基础地址", text: $profile.baseURL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("API Key", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("模型 ID", text: $profile.model).textInputAutocapitalization(.never).autocorrectionDisabled()
                Toggle("支持图片", isOn: $profile.supportsImages)
            }.disabled(testing)
            AIReasoningEditor(profile:$profile).disabled(testing)
            if let endpoint = try? profile.endpoint() {
                Section("请求地址") { Text(endpoint.absoluteString).font(.caption).textSelection(.enabled) }
            }
            Section {
                Button("保存并用于文字讲解") {
                    do { try workspace.save(profile,key:key,asTextDefault:true);dismiss() }
                    catch { status = error.localizedDescription; statusIsError = true }
                }.disabled(testing)
                Button("测试文字连接") { test(image: false) }.disabled(testing)
                Button("测试图片输入") { test(image: true) }.disabled(testing || !profile.supportsImages)
                if testing { Button("停止测试") { task?.cancel(); testing = false } }
                Text("测试会发送一个小请求，按服务商规则计费。").font(.caption).foregroundStyle(.secondary)
                if let status {
                    HStack(alignment:.top,spacing:10) {
                        Text(status)
                            .font(.callout)
                            .foregroundStyle(statusIsError ? AppTheme.dangerText : Color.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth:.infinity,alignment:.leading)
                        if statusIsError, let lastTestImage {
                            Button("重试"){test(image:lastTestImage)}
                                .disabled(testing)
                        }
                    }
                }
            }
        }
        .appSettingsChrome()
        .navigationTitle("AI 服务")
        .toolbar { ToolbarItem(placement: .confirmationAction) {
            Button("保存") {
                do { try workspace.save(profile, key: key); dismiss() }
                catch { status = error.localizedDescription; statusIsError = true }
            }.disabled(testing)
        } }
        .task {
            do { key = try workspace.key(for: profile) }
            catch AIError.missingKey { }
            catch { status = error.localizedDescription; statusIsError = true }
        }
        .onDisappear { task?.cancel() }
    }

    private func test(image: Bool) {
        testing = true; status = nil; statusIsError = false; lastTestImage = image
        let configuration = profile, secret = key
        task = Task {
            do {
                let picture: AIImage?
                if image {
                    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 160))
                    let data = renderer.jpegData(withCompressionQuality: 0.85) { context in
                        UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: 320, height: 160))
                        ("2 + 3 = ?" as NSString).draw(at: CGPoint(x: 30, y: 55), withAttributes: [.font: UIFont.systemFont(ofSize: 38), .foregroundColor: UIColor.black])
                    }
                    picture = AIImage(data: data, mimeType: "image/jpeg")
                } else { picture = nil }
                let request = AIRequest(profile: configuration, key: secret, system: "只简短回答用户问题。", messages: [.init(role: .user, text: image ? "请读图中的算式并给出结果。" : "请回复：连接成功。", image: picture)], sessionID: UUID().uuidString)
                try await AIClient().generate(request) { text in await MainActor.run { status = text } }
                status = (image ? "图片请求完成：\n" : "文字请求完成：\n") + (status ?? "")
                statusIsError = false
            } catch { if !Task.isCancelled { status = error.localizedDescription; statusIsError = true } }
            testing = false
        }
    }
}

struct AIPromptEditor: View {
    @EnvironmentObject private var workspace: AIWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var section: SectionKind = .teaching
    @State private var image = ""
    @State private var teaching = ""
    @State private var formulas = ""

    private enum SectionKind: String, CaseIterable {
        case teaching = "教学", formulas = "公式", image = "图片"
    }

    private var draft: Binding<String> {
        switch section {
        case .teaching: $teaching
        case .formulas: $formulas
        case .image: $image
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            Picker("提示词", selection: $section) {
                ForEach(SectionKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            TextEditor(text: draft)
                .accessibilityLabel(section.rawValue + "提示词")
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(AppTheme.surface, in: .rect(cornerRadius: StudyAppearance.radiusNested))
        }
        .padding(16)
        .background(AppTheme.settingsBackground.ignoresSafeArea())
        .navigationTitle("编辑提示词")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("保存") {
                    var settings = workspace.settings
                    settings.teachingRules = teaching
                    settings.formulaRules = formulas
                    settings.imagePrompt = image
                    workspace.update(settings)
                    if workspace.issue == nil { dismiss() }
                }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button("填入系统模板", systemImage: "arrow.counterclockwise") {
                    switch section {
                    case .teaching: teaching = AIPrompts.teaching
                    case .formulas: formulas = AIPrompts.formulas
                    case .image: image = AIPrompts.image
                    }
                }
            }
        }
        .onAppear {
            image = workspace.settings.imagePrompt
            teaching = workspace.settings.teachingRules
            formulas = workspace.settings.formulaRules
        }
        .dismissKeyboardToolbar()
    }
}
