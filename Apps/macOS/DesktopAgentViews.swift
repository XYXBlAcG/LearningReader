import SwiftUI
import LearningCore
import AICore

struct DesktopAgentTimeline: View {
    let item: DesktopAgentTask
    @ObservedObject var workspace: DesktopAgentWorkspace
    @ObservedObject var model: ReaderModel
    @Binding var showsInspector: Bool
    let onConfigure: () -> Void
    @State private var input = ""
    @State private var pendingSave: Task<Void, Never>?

    private var isRunning: Bool { workspace.runningID == item.id }
    private var canRun: Bool { workspace.runningID == nil && workspace.applyingID == nil }

    var body: some View {
        VStack(spacing: 0) {
            heading
            Rectangle().fill(DesktopAppearance.separator).frame(height: 1)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 19) {
                    ForEach(Array(item.previous.enumerated()), id: \.offset) { _, message in
                        entry(message.role == .user ? "你" : "知序", message.text)
                    }
                    if let context = item.context {
                        entry("你", context.command)
                        if !context.exchanges.isEmpty {
                            DisclosureGroup("执行详情 · \(context.exchanges.count) 步") {
                                ForEach(context.exchanges) { exchange in
                                    DisclosureGroup {
                                        Text(exchange.outcome.output)
                                            .font(.system(.caption, design: .monospaced))
                                            .textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.vertical, 6)
                                    } label: {
                                        Label(exchange.summary, systemImage: exchange.status == .ok ? "checkmark.circle" : "exclamationmark.circle")
                                            .lineLimit(2)
                                    }
                                }
                            }
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        }
                        if let result = item.result { entry("知序", result) }
                        if let issue = item.issue { Label(issue, systemImage: "info.circle").foregroundStyle(.secondary) }
                    } else {
                        Button("基于本章起草三道练习及参考答案") { input = "基于本章起草三道练习及参考答案，注明所依据的课程内容。" }
                            .buttonStyle(.bordered)
                    }
                }
                .padding(24)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            composer
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
        }
        .background(DesktopAppearance.canvas)
        .onAppear { input = item.input }
        .onChange(of: input) { value in
            pendingSave?.cancel()
            pendingSave = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                workspace.setInput(item.id, value)
            }
        }
        .onDisappear {
            pendingSave?.cancel()
            workspace.setInput(item.id, input)
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                DesktopIconTile(icon: "sparkles", tint: StudyAppearance.assistant)
                Text(item.courseName).font(.headline)
                Spacer()
                Button { showsInspector.toggle() } label: {
                    Image(systemName: "sidebar.right")
                        .foregroundStyle(showsInspector ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .help(showsInspector ? "隐藏任务详情" : "显示任务详情")
                .accessibilityLabel(showsInspector ? "隐藏任务详情" : "显示任务详情")
                Button(action: onConfigure) { Image(systemName: "gearshape") }
                    .buttonStyle(.plain)
                    .help("文字模型设置")
                    .accessibilityLabel("文字模型设置")
            }
            if let location = item.document {
                Label(location.path, systemImage: "doc.text").lineLimit(1).help(location.path)
            }
            if !item.selection.isEmpty {
                Label(item.selection, systemImage: "quote.opening").lineLimit(2).textSelection(.enabled)
            }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 17)
        .padding(.vertical, 11)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("让知序阅读、查找或起草练习", text: $input, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(2...7)
                .padding(.vertical, 4)
                .disabled(isRunning)
            HStack {
                if isRunning {
                    ProgressView().controlSize(.small)
                    Text(workspace.phase).foregroundStyle(.secondary).accessibilityAddTraits(.updatesFrequently)
                } else if workspace.profile.modelID.isEmpty {
                    Button("配置文字模型", action: onConfigure).buttonStyle(.link)
                }
                Spacer()
                if isRunning {
                    Button("停止", role: .cancel) { workspace.stop() }
                } else if item.context != nil, item.result == nil, input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("继续任务") { workspace.run(item.id, model: model, resume: true) }.disabled(!canRun)
                } else {
                    Button("发送") {
                        pendingSave?.cancel()
                        workspace.setInput(item.id, input)
                        workspace.run(item.id, model: model)
                        if workspace.runningID == item.id { input = "" }
                    }
                    .keyboardShortcut(.return, modifiers: [.command])
                    .buttonStyle(.borderedProminent)
                    .disabled(!canRun || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .font(.callout)
        }
        .padding(13)
        .background {
            RoundedRectangle(cornerRadius: 16)
                .fill(StudyAppearance.assistant.opacity(0.065))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(DesktopAppearance.separator)
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 16)
    }

    private func entry(_ speaker: String, _ text: String) -> some View {
        let user = speaker == "你"
        return VStack(alignment: .leading, spacing: 5) {
            Text(speaker).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(text).textSelection(.enabled)
                .padding(user ? 11 : 0)
                .background(StudyAppearance.accent.opacity(user ? 0.085 : 0), in: RoundedRectangle(cornerRadius: 12))
        }
        .frame(maxWidth: .infinity, alignment: user ? .trailing : .leading)
    }
}

struct DesktopAgentInspector: View {
    private enum Presentation: String, CaseIterable { case preview = "预览", changes = "差异" }

    let item: DesktopAgentTask
    @ObservedObject var workspace: DesktopAgentWorkspace
    @ObservedObject var model: ReaderModel
    let onOpen: (ReaderDocumentTarget) -> Void
    @State private var display = Presentation.preview
    @State private var bodyText: String?
    @State private var applyConfirmation = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("任务详情").font(.headline).padding(.horizontal, 12)
            if !item.references.isEmpty { sources }
            if item.draft == nil { executionPlan }
            Divider()
            if let draft = item.draft {
                review(draft)
            } else {
                Text("草稿将在这里等待审阅").foregroundStyle(.secondary).padding(.horizontal, 12)
                Spacer()
            }
        }
        .padding(.vertical, 12)
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: item.draft?.id) {
            do { bodyText = try item.draft.map { try workspace.staging.read($0.id).body } }
            catch {
                bodyText = nil
                workspace.issue = error.localizedDescription
            }
        }
    }

    private var executionPlan: some View {
        DisclosureGroup("任务步骤") {
            VStack(alignment: .leading, spacing: 5) {
                let read = item.context?.exchanges.contains { $0.status == .ok && ["search_course", "read_file"].contains($0.tool) } == true
                Label("查找并阅读课程出处", systemImage: read ? "checkmark.circle" : "circle")
                Label("起草习题与参考答案", systemImage: "circle")
                Label("审阅后应用", systemImage: "circle")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.vertical, 6)
        }
        .padding(.horizontal, 12)
    }

    private var sources: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                Text("引用资料").font(.subheadline.weight(.medium))
                ForEach(item.references) { reference in
                    Button { onOpen(reference.target) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Label(reference.label.isEmpty ? reference.target.path : reference.label, systemImage: "arrow.up.right.square")
                                .font(.callout).foregroundStyle(Color.accentColor).lineLimit(1)
                            if !reference.excerpt.isEmpty {
                                Text(reference.excerpt).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .help(reference.target.path)
                }
            }
            .padding(.horizontal, 12)
        }
        .frame(maxHeight: 155)
    }

    private func review(_ draft: DesktopAgentDraft) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(draft.title).font(.headline).lineLimit(2)
            Text(draft.targetPath).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
            Picker("草稿显示", selection: $display) {
                ForEach(Presentation.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            if let bodyText {
                switch display {
                case .preview:
                    DesktopAgentPreview(markdown: bodyText).id(draft.id)
                case .changes:
                    ScrollView([.horizontal, .vertical]) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("新增文件").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            Text(bodyText.components(separatedBy: .newlines).map { "+ " + $0 }.joined(separator: "\n"))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.green)
                                .textSelection(.enabled)
                        }.padding(10)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else {
                Spacer()
            }
            if let refreshIssue = draft.refreshIssue {
                Label("已保存到本机，目录刷新失败", systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .help(refreshIssue)
            }
            HStack {
                if draft.applied {
                    Label("已应用", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                    Spacer()
                    Button("打开练习") { onOpen(.init(kind: .exercise, path: draft.targetPath)) }
                } else {
                    Spacer()
                    if draft.refreshIssue == nil {
                        Button("丢弃", role: .destructive) { workspace.discard(item.id) }
                    }
                    Button(draft.refreshIssue == nil ? "应用草稿" : "重试刷新") { applyConfirmation = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(bodyText == nil || workspace.runningID != nil || workspace.applyingID != nil || model.syncing)
                }
            }
        }
        .padding(.horizontal, 12)
        .confirmationDialog("将草稿应用到课程？", isPresented: $applyConfirmation, titleVisibility: .visible) {
            Button("应用到本机课程") {
                Task { @MainActor in
                    if let target = await workspace.apply(item.id, model: model) { onOpen(target) }
                }
            }
            Button("取消", role: .cancel) {}
        } message: { Text(draft.targetPath) }
    }
}

struct DesktopAgentSettings: View {
    @ObservedObject var workspace: DesktopAgentWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var profile = AIProfile()
    @State private var key = ""
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("文字模型设置").font(.title2)
            Form {
                Picker("接口", selection: $profile.api) {
                    ForEach(AIProtocol.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                TextField("服务地址", text: $profile.baseURL)
                TextField("模型 ID", text: $profile.model)
                SecureField("API Key", text: $key)
            }
            if let issue { Text(issue).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    do {
                        try workspace.configure(profile: profile, key: key)
                        dismiss()
                    } catch {
                        issue = error.localizedDescription
                    }
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear {
            profile = workspace.profile
            do { key = try workspace.storedKey() }
            catch { issue = error.localizedDescription }
        }
        .onChange(of: profile.api) { _ in
            if AIProtocol.allCases.contains(where: { $0.defaultURL == profile.baseURL }) { profile.baseURL = profile.api.defaultURL }
        }
    }
}
