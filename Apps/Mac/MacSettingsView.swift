import SwiftUI
import AICore
import LearningCore

struct MacSettingsView: View {
    @ObservedObject var service: MacAIService
    @ObservedObject var model: ReaderModel
    @ObservedObject var relay: MacRelayService
    @ObservedObject var personalSync: MacPersonalSyncService
    @StateObject private var aiDraft = MacAISettingsDraft()
    @State private var editingProfile = false
    @AppStorage("appearance") private var appearance = AppearancePreference.system
    @AppStorage("settingsTab") private var settingsTab = "general"
    @AppStorage("courseSyncShowCommitFiles") private var showCommitFiles = true

    var body: some View {
        TabView(selection: $settingsTab) {
            general
                .tabItem { Label("通用", systemImage: "gearshape") }
                .tag("general")
            reader
                .tabItem { Label("阅读", systemImage: "textformat.size") }
                .tag("reading")
            ai
                .tabItem { Label("AI", systemImage: "sparkles") }
                .tag("ai")
            github
                .tabItem { Label("GitHub", systemImage: "person.crop.circle") }
                .tag("github")
            MacRelaySettingsView(relay: relay, ai: service)
                .tabItem { Label("接力", systemImage: "arrow.left.arrow.right") }
                .tag("relay")
            MacPersonalSyncSettingsView(sync: personalSync)
                .tabItem { Label("同步", systemImage: "arrow.triangle.2.circlepath") }
                .tag("sync")
            MacPrivacySettingsView(service: service, personalSync: personalSync) { tab in
                settingsTab = tab
            }
                .tabItem { Label("隐私", systemImage: "hand.raised") }
                .tag("privacy")
        }
        .navigationTitle("知序设置")
        .preferredColorScheme(appearance.scheme)
        .sheet(isPresented: $editingProfile) {
            MacLearnerProfileEditor(service: service)
                .frame(width: 680, height: 700)
        }
    }

    private var general: some View {
        Form {
            Section("学习画像") {
                Button { editingProfile = true } label: {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(profileTitle)
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(StudyAppearance.appInk)
                            Text(profileSummary)
                                .font(.caption)
                                .foregroundStyle(StudyAppearance.appMuted)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 10)
                        Text(service.learningMemory.hasProfile ? "编辑…" : "填写…")
                            .font(.callout)
                            .foregroundStyle(StudyAppearance.appAccent)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Text("身份、学习目的和讲解详略会加入所有 AI 讲解的默认背景；具体课程或主题的偏好会优先于这里。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("通用") {
                Picker("界面外观", selection: $appearance) {
                    ForEach(AppearancePreference.allCases) { preference in
                        Text(preference.title).tag(preference)
                    }
                }
                Toggle("同步课程前显示待提交文件", isOn: $showCommitFiles)
                Text("关闭后，本地 Git 课程同步会直接提交并推送所有变更；仍可在同步窗口查看日志。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .macSettingsChrome()
    }

    private var profileTitle: String {
        guard let profile = service.learningMemory.profile, profile.hasContent else { return "尚未建立学习画像" }
        var parts: [String] = []
        if let identity = profile.identity { parts.append(identity.title) }
        if !profile.fieldOfStudy.isEmpty { parts.append(profile.fieldOfStudy) }
        return parts.isEmpty ? "已建立学习画像" : parts.joined(separator: " · ")
    }

    private var profileSummary: String {
        guard let profile = service.learningMemory.profile, profile.hasContent else {
            return "回答几道小问题，让 AI 更懂你的学习阶段、目的和讲解详略。"
        }
        var parts = profile.purposes.map(\.title)
        parts.append("讲解：" + profile.detail.title)
        return parts.joined(separator: " · ")
    }

    private var reader: some View {
        MacReaderSettingsView()
    }

    private var github: some View {
        GitHubConnectionContent(model: model, dismissOnSignIn: false)
    }

    private var ai: some View {
        MacAISettingsPane(service: service, draft: aiDraft) {
            aiDraft.save(into: service)
        }
    }
}

struct MacPrivacySettingsView: View {
    @ObservedObject var service: MacAIService
    @ObservedObject var personalSync: MacPersonalSyncService
    var onOpenTab: (String) -> Void = { _ in }

    @State private var document: LegalDocumentKind?
    @State private var confirmsClearMemory = false

    private var aiSummary: String {
        let count = service.settings.profiles.count
        return count == 0 ? "尚未配置" : "已配置 \(count) 个服务"
    }

    private var syncSummary: String {
        if personalSync.hasFolder {
            return "iCloud · " + personalSync.folderTitle
        }
        return "未开启"
    }

    private var memorySummary: String {
        let memory = service.learningMemory
        let notes = memory.activeNotes.count
        if notes > 0 { return "\(notes) 条观察与讲解偏好" }
        if memory.hasProfile { return "已建立学习画像" }
        return memory.isEmpty ? "未建立" : "已保存讲解偏好"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "hand.raised.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(StudyAppearance.appAccent)
                            .frame(width: 38, height: 38)
                            .background(StudyAppearance.appAccentSoft, in: Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            Text("数据默认保存在本机")
                                .font(.headline)
                                .foregroundStyle(StudyAppearance.appInk)
                            Text("知序只在你主动配置或开启后连接外部服务。")
                                .font(.callout)
                                .foregroundStyle(StudyAppearance.appMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Divider().overlay(StudyAppearance.macHair)
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(PrivacyGuide.promises) { promise in
                            MacPrivacyPromiseRow(promise: promise)
                        }
                    }
                }
                .macPrivacyCard()

                macPrivacySection("数据在哪里") {
                    VStack(spacing: 0) {
                        ForEach(Array(PrivacyGuide.flows.enumerated()), id: \.element.id) { index, flow in
                            MacPrivacyFlowRow(flow: flow)
                            if index < PrivacyGuide.flows.count - 1 {
                                Divider().overlay(StudyAppearance.macHair).padding(.leading, 44)
                            }
                        }
                    }
                    .macPrivacyCard(padding: 12)
                }

                macPrivacySection("AI 请求会发送什么") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(PrivacyGuide.aiRequestItems.enumerated()), id: \.offset) { _, item in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "circle.fill")
                                    .font(.system(size: 4.5))
                                    .foregroundStyle(StudyAppearance.appAccent)
                                    .padding(.top, 5)
                                Text(item)
                                    .font(.callout)
                                    .foregroundStyle(StudyAppearance.appInk)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Divider().overlay(StudyAppearance.macHair)
                        Text(PrivacyGuide.aiRequestNote)
                            .font(.caption)
                            .foregroundStyle(StudyAppearance.appMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .macPrivacyCard()
                }

                macPrivacySection("管理我的数据") {
                    VStack(spacing: 0) {
                        MacPrivacyActionRow(icon: "sparkles", title: "AI 服务", subtitle: aiSummary) {
                            onOpenTab("ai")
                        }
                        Divider().overlay(StudyAppearance.macHair).padding(.leading, 44)
                        MacPrivacyActionRow(icon: "person.crop.circle", title: "GitHub 账号",
                                            subtitle: "查看连接状态或退出登录") {
                            onOpenTab("github")
                        }
                        Divider().overlay(StudyAppearance.macHair).padding(.leading, 44)
                        MacPrivacyActionRow(icon: "arrow.left.arrow.right", title: "手机与 Mac 接力",
                                            subtitle: "查看接力配置与共享位置") {
                            onOpenTab("relay")
                        }
                        Divider().overlay(StudyAppearance.macHair).padding(.leading, 44)
                        MacPrivacyActionRow(icon: "arrow.triangle.2.circlepath", title: "个人数据同步",
                                            subtitle: syncSummary) {
                            onOpenTab("sync")
                        }
                        Divider().overlay(StudyAppearance.macHair).padding(.leading, 44)
                        if service.learningMemory.isEmpty {
                            MacPrivacyStaticRow(icon: "brain.head.profile", title: "学习档案", subtitle: memorySummary)
                        } else {
                            MacPrivacyActionRow(icon: "brain.head.profile", title: "学习档案",
                                                subtitle: memorySummary + " · 清空本机档案",
                                                destructive: true) {
                                confirmsClearMemory = true
                            }
                        }
                    }
                    .macPrivacyCard(padding: 12)
                }

                macPrivacySection("政策文档") {
                    VStack(spacing: 0) {
                        ForEach(Array(LegalDocumentKind.allCases.enumerated()), id: \.element.id) { index, kind in
                            let item = LegalDocuments.document(kind)
                            Button { document = kind } label: {
                                MacPrivacyDocumentRow(document: item)
                            }
                            .buttonStyle(.plain)
                            if index < LegalDocumentKind.allCases.count - 1 {
                                Divider().overlay(StudyAppearance.macHair).padding(.leading, 56)
                            }
                        }
                    }
                    .macPrivacyCard(padding: 0)
                }

                HStack(spacing: 10) {
                    Text("版本 \(LegalDocuments.revision) · 生效日期 \(LegalDocuments.effectiveDate)")
                    Spacer(minLength: 8)
                    Link("问题反馈", destination: URL(string: "https://github.com/XYXBlAcG/LearningReader/issues")!)
                        .foregroundStyle(StudyAppearance.appAccent)
                }
                .font(.caption)
                .foregroundStyle(StudyAppearance.appMuted)
                .padding(.horizontal, 4)
            }
            .padding(18)
        }
        .background(StudyAppearance.macCanvas)
        .sheet(item: $document) { kind in
            MacPrivacyPolicyDocumentView(document: LegalDocuments.document(kind))
                .frame(width: 560, height: 600)
        }
        .confirmationDialog("清空学习档案？", isPresented: $confirmsClearMemory, titleVisibility: .visible) {
            Button("清空学习档案", role: .destructive) { service.clearLearningMemory() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会删除本机保存的学习画像、讲解偏好与学习证据，不影响讲解记录和课程内容。")
        }
    }

    private func macPrivacySection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(StudyAppearance.appMuted)
                .padding(.horizontal, 4)
            content()
        }
    }
}

struct MacPrivacyPolicyDocumentView: View {
    @Environment(\.dismiss) private var dismiss
    let document: LegalDocument

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(document.title)
                        .font(.title2.bold())
                        .foregroundStyle(StudyAppearance.appInkStrong)
                    Text(document.subtitle)
                        .font(.callout)
                        .foregroundStyle(StudyAppearance.appMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button("完成") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(20)
            Divider().overlay(StudyAppearance.macHair)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("生效日期 \(document.effectiveDate)")
                        .font(.caption)
                        .foregroundStyle(StudyAppearance.appMuted)
                        .padding(.horizontal, 4)
                    ForEach(document.sections) { section in
                        VStack(alignment: .leading, spacing: 9) {
                            Text(section.title)
                                .font(.headline)
                                .foregroundStyle(StudyAppearance.appInkStrong)
                            ForEach(Array(section.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                                Text(paragraph)
                                    .font(.callout)
                                    .foregroundStyle(StudyAppearance.appInk)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if !section.bullets.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(Array(section.bullets.enumerated()), id: \.offset) { _, bullet in
                                        HStack(alignment: .top, spacing: 8) {
                                            Image(systemName: "circle.fill")
                                                .font(.system(size: 4.5))
                                                .foregroundStyle(StudyAppearance.appAccent)
                                                .padding(.top, 5)
                                            Text(bullet)
                                                .font(.callout)
                                                .foregroundStyle(StudyAppearance.appInk)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }
                                .padding(.top, 1)
                            }
                        }
                        .macPrivacyCard()
                    }
                    Text("版本 \(LegalDocuments.revision)")
                        .font(.caption)
                        .foregroundStyle(StudyAppearance.appMuted)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 2)
                }
                .padding(20)
            }
        }
        .background(StudyAppearance.macCanvas)
    }
}

private struct MacPrivacyPromiseRow: View {
    let promise: PrivacyPromise

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: promise.symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(StudyAppearance.appAccent)
                .frame(width: 26, height: 26)
                .background(StudyAppearance.appAccentSoft, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(promise.title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(StudyAppearance.appInk)
                Text(promise.detail)
                    .font(.caption)
                    .foregroundStyle(StudyAppearance.appMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct MacPrivacyFlowRow: View {
    let flow: PrivacyFlow

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: flow.symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(StudyAppearance.appAccent)
                .frame(width: 30, height: 30)
                .background(StudyAppearance.appAccentSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(flow.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(StudyAppearance.appInk)
                    Spacer(minLength: 4)
                    Text(flow.tag)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(StudyAppearance.appAccent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(StudyAppearance.appAccentSoft, in: Capsule())
                }
                Text(flow.detail)
                    .font(.caption)
                    .foregroundStyle(StudyAppearance.appMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 2)
    }
}

private struct MacPrivacyDocumentRow: View {
    let document: LegalDocument

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: document.kind == .terms ? "doc.text" : "hand.raised")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(StudyAppearance.appAccent)
                .frame(width: 32, height: 32)
                .background(StudyAppearance.appAccentSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(document.title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(StudyAppearance.appInk)
                Text(document.subtitle)
                    .font(.caption)
                    .foregroundStyle(StudyAppearance.appMuted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(StudyAppearance.appFaint)
        }
        .padding(13)
        .contentShape(Rectangle())
    }
}

private struct MacPrivacyActionRow: View {
    let icon: String
    let title: String
    let subtitle: String
    var destructive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            MacPrivacyRowLabel(icon: icon, title: title, subtitle: subtitle, destructive: destructive, showsChevron: true)
        }
        .buttonStyle(.plain)
    }
}

private struct MacPrivacyStaticRow: View {
    let icon: String
    let title: String
    let subtitle: String

    var body: some View {
        MacPrivacyRowLabel(icon: icon, title: title, subtitle: subtitle, destructive: false, showsChevron: false)
    }
}

private struct MacPrivacyRowLabel: View {
    let icon: String
    let title: String
    let subtitle: String
    let destructive: Bool
    let showsChevron: Bool

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(destructive ? StudyAppearance.dangerText : StudyAppearance.appAccent)
                .frame(width: 30, height: 30)
                .background(destructive ? StudyAppearance.dangerSurface : StudyAppearance.appAccentSoft,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(destructive ? StudyAppearance.dangerText : StudyAppearance.appInk)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(StudyAppearance.appMuted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StudyAppearance.appFaint)
            }
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 2)
        .contentShape(Rectangle())
    }
}

private struct MacPrivacyCardModifier: ViewModifier {
    var padding: CGFloat = 15

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(StudyAppearance.macPaper, in: RoundedRectangle(cornerRadius: StudyAppearance.macRadiusCard, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: StudyAppearance.macRadiusCard, style: .continuous)
                    .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
            }
    }
}

private extension View {
    func macPrivacyCard(padding: CGFloat = 15) -> some View {
        modifier(MacPrivacyCardModifier(padding: padding))
    }
}


struct MacLearnerProfileOnboardingView: View {
    @ObservedObject var service: MacAIService
    var onFinish: () -> Void
    @AppStorage("appearance") private var appearance = AppearancePreference.system

    var body: some View {
        MacLearnerProfileEditor(service: service, isFirstRun: true, onDone: onFinish)
            .preferredColorScheme(appearance.scheme)
    }
}

struct MacLearnerProfileEditor: View {
    @ObservedObject var service: MacAIService
    var isFirstRun = false
    var onDone: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appearance") private var appearance = AppearancePreference.system
    @State private var identity: LearnerIdentity?
    @State private var fieldOfStudy: String
    @State private var purposes: Set<ExplanationGoal>
    @State private var focus: String
    @State private var detail: LearnerDetail
    @State private var note: String
    @State private var confirmsRemove = false
    @State private var issue: String?
    @FocusState private var focusedField: ProfileField?

    private enum ProfileField: Hashable {
        case fieldOfStudy, focus, note
    }

    init(service: MacAIService, isFirstRun: Bool = false, onDone: (() -> Void)? = nil) {
        self.service = service
        self.isFirstRun = isFirstRun
        self.onDone = onDone
        let profile = service.learningMemory.profile ?? LearnerProfile()
        _identity = State(initialValue: profile.identity)
        _fieldOfStudy = State(initialValue: profile.fieldOfStudy)
        _purposes = State(initialValue: Set(profile.purposes))
        _focus = State(initialValue: profile.focus)
        _detail = State(initialValue: profile.detail)
        _note = State(initialValue: profile.note)
    }

    private var draft: LearnerProfile {
        LearnerProfile(identity: identity, fieldOfStudy: fieldOfStudy,
                       purposes: ExplanationGoal.allCases.filter(purposes.contains),
                       focus: focus, detail: detail, note: note)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    card("学习阶段", detail: "AI 会据此决定从哪里讲起，以及默认举什么样的例子。") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: 8)], spacing: 8) {
                            ForEach(LearnerIdentity.allCases, id: \.self) { value in
                                choiceTile(title: value.title, selected: identity == value) {
                                    identity = identity == value ? nil : value
                                }
                            }
                        }
                    }
                    card("专业、方向或常学内容", detail: "可留空。例如：计算机科学、准备考研数学、英语阅读。") {
                        inputField("例如：计算机科学 / 大学物理", text: $fieldOfStudy,
                                   limit: LearnerProfile.fieldLimit, field: .fieldOfStudy)
                    }
                    card("学习目的", detail: "可多选；之后还能为不同课程单独设置讲解方式。") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8)], spacing: 8) {
                            ForEach(ExplanationGoal.allCases, id: \.self) { goal in
                                choiceTile(title: goal.title, symbol: goal.symbol, selected: purposes.contains(goal)) {
                                    if purposes.contains(goal) { purposes.remove(goal) } else { purposes.insert(goal) }
                                }
                            }
                        }
                    }
                    card("最近在学的课程或主题", detail: "可留空。AI 会用它把讲解和当前进度联系起来。") {
                        inputField("例如：数据结构、概率论、英语六级阅读", text: $focus,
                                   limit: LearnerProfile.focusLimit, field: .focus)
                    }
                    card("讲解详略", detail: "这是所有课程的默认方式；具体课程或主题的偏好会覆盖它。") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 8)], spacing: 8) {
                            ForEach(LearnerDetail.allCases, id: \.self) { value in
                                choiceTile(title: value.title, subtitle: value.summary, selected: detail == value) {
                                    detail = value
                                }
                            }
                        }
                    }
                    card("补充说明", detail: "可留空。例如：希望多举反例，或者遇到公式时解释每一步的依据。") {
                        inputField("还有什么希望 AI 知道的？", text: $note,
                                   limit: LearnerProfile.noteLimit, axis: .vertical, field: .note)
                    }
                    previewCard
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
            footer
        }
        .background(StudyAppearance.macCanvas.ignoresSafeArea())
        .preferredColorScheme(appearance.scheme)
        .alert("学习画像", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("好") { issue = nil }
        } message: {
            Text(issue ?? "")
        }
        .confirmationDialog("移除学习画像？", isPresented: $confirmsRemove, titleVisibility: .visible) {
            Button("移除学习画像", role: .destructive) { removeProfile() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只会删除这里填写的身份、目的与偏好，不影响其他学习档案。")
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StudyAppearance.appAccent)
                    Text("学习画像")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(StudyAppearance.appMuted)
                }
                Text(isFirstRun ? "先认识一下你" : "更新学习画像")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(StudyAppearance.appInkStrong)
                Text(isFirstRun
                     ? "回答几道小问题，让 AI 更懂你的学习阶段与目标；内容只保存在这台 Mac，之后可以随时修改或跳过。"
                     : "修改后会用于之后的 AI 讲解；具体课程或主题的偏好会优先于这里。")
                    .font(.callout)
                    .foregroundStyle(StudyAppearance.appMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button(isFirstRun ? "跳过" : "取消") { leave() }
                .buttonStyle(.plain)
                .font(.callout.weight(.medium))
                .foregroundStyle(StudyAppearance.appMuted)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack(alignment: .topTrailing) {
                LinearGradient(colors: [StudyAppearance.appAccent.opacity(0.22), StudyAppearance.macPaper.opacity(0.92)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle()
                    .fill(RadialGradient(colors: [StudyAppearance.assistant.opacity(0.28), .clear],
                                         center: .center, startRadius: 4, endRadius: 140))
                    .frame(width: 260, height: 260)
                    .offset(x: 90, y: -80)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
        }
    }

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("会加入提示词的内容")
                    .font(.headline)
                    .foregroundStyle(StudyAppearance.appInk)
                Spacer(minLength: 8)
                Text("仅开启「讲解时参考学习档案」时生效")
                    .font(.caption2)
                    .foregroundStyle(StudyAppearance.appFaint)
            }
            Text(draft.instruction ?? "还没有填写内容。至少选择学习阶段、学习目的，或填写一项内容后即可保存。")
                .font(.callout)
                .foregroundStyle(draft.instruction == nil ? StudyAppearance.appMuted : StudyAppearance.appInk)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(StudyAppearance.macField, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
                }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StudyAppearance.macPaper, in: RoundedRectangle(cornerRadius: StudyAppearance.macRadiusCard, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: StudyAppearance.macRadiusCard, style: .continuous)
                .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if !isFirstRun, service.learningMemory.profile?.hasContent == true {
                Button("移除画像", role: .destructive) { confirmsRemove = true }
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(StudyAppearance.dangerText)
            }
            if isFirstRun {
                Text("之后可在「设置 → 通用 → 学习画像」中修改")
                    .font(.caption)
                    .foregroundStyle(StudyAppearance.appMuted)
            }
            Spacer(minLength: 12)
            if !isFirstRun {
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            Button { save() } label: {
                Text(isFirstRun ? "保存并开始" : "保存").frame(minWidth: 92)
            }
            .buttonStyle(MacCompactPrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
            .disabled(!draft.hasContent)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 13)
        .background(StudyAppearance.macPaper)
        .overlay(alignment: .top) {
            Divider().overlay(StudyAppearance.macHair)
        }
    }

    private func card<Content: View>(_ title: String, detail: String? = nil,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(StudyAppearance.appInk)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(StudyAppearance.appMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StudyAppearance.macPaper, in: RoundedRectangle(cornerRadius: StudyAppearance.macRadiusCard, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: StudyAppearance.macRadiusCard, style: .continuous)
                .strokeBorder(StudyAppearance.macHair, lineWidth: 1)
        }
    }

    private func choiceTile(title: String, symbol: String? = nil, subtitle: String? = nil,
                            selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    if let symbol {
                        Image(systemName: symbol)
                            .font(.caption.weight(.semibold))
                            .frame(width: 17)
                    }
                    Text(title)
                        .font(.callout.weight(.semibold))
                    Spacer(minLength: 6)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.callout)
                    }
                }
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(selected ? StudyAppearance.appInk.opacity(0.8) : StudyAppearance.appMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
            }
            .foregroundStyle(selected ? StudyAppearance.appAccent : StudyAppearance.appInk)
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? StudyAppearance.appAccentSoftStrong : StudyAppearance.macField,
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(selected ? StudyAppearance.appAccentLine : StudyAppearance.macHair, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func inputField(_ placeholder: String, text: Binding<String>, limit: Int,
                            axis: Axis = .horizontal, field: ProfileField) -> some View {
        let active = focusedField == field
        return TextField(placeholder, text: text, axis: axis)
            .textFieldStyle(.plain)
            .font(.body)
            .foregroundStyle(StudyAppearance.appInk)
            .lineLimit(axis == .vertical ? 2...4 : 1...1)
            .focused($focusedField, equals: field)
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(StudyAppearance.macField, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(active ? StudyAppearance.appAccentLine : StudyAppearance.macHair,
                                  lineWidth: active ? 1.2 : 1)
            }
            .onChange(of: text.wrappedValue) { _, value in
                if value.count > limit { text.wrappedValue = String(value.prefix(limit)) }
            }
    }

    private func leave() {
        if isFirstRun { onDone?() } else { dismiss() }
    }

    private func save() {
        var profile = draft
        guard profile.hasContent else { return }
        profile.updatedAt = Date()
        guard service.saveLearnerProfile(profile) else {
            issue = service.issue ?? "无法保存学习画像。"
            return
        }
        if isFirstRun { onDone?() } else { dismiss() }
    }

    private func removeProfile() {
        guard service.saveLearnerProfile(nil) else {
            issue = service.issue ?? "无法移除学习画像。"
            return
        }
        dismiss()
    }
}
