import SwiftUI
import UIKit
import LearningCore

struct BetaConsentView: View {
    let accept: () -> Void
    @State private var declined = false
    @State private var hadPreviousAcceptance: Bool

    init(accept: @escaping () -> Void) {
        self.accept = accept
        _hadPreviousAcceptance = State(initialValue: BetaConsent.hasPreviousAcceptance())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 10) {
                        Image("AboutIcon")
                            .resizable().frame(width: 58, height: 58)
                            .clipShape(.rect(cornerRadius: StudyAppearance.radiusNested))
                            .accessibilityHidden(true)
                        Text("欢迎使用知序").font(.largeTitle.bold())
                        Text("开始前，请阅读测试服务条款和隐私政策。你可以在「设置 → 隐私与数据」中随时查看。")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if hadPreviousAcceptance {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "bell.badge")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(AppTheme.warningText)
                                .padding(.top, 1)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("条款与隐私政策已更新")
                                    .font(.subheadline.weight(.semibold))
                                Text(LegalDocuments.changeSummary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppTheme.warningSurface, in: .rect(cornerRadius: StudyAppearance.radiusNested))
                    }

                    VStack(spacing: 0) {
                        ForEach(Array(LegalDocumentKind.allCases.enumerated()), id: \.element.id) { index, kind in
                            NavigationLink {
                                PrivacyPolicyDocumentView(document: LegalDocuments.document(kind))
                            } label: {
                                PrivacyDocumentLinkLabel(document: LegalDocuments.document(kind))
                            }
                            .buttonStyle(.plain)
                            if index < LegalDocumentKind.allCases.count - 1 {
                                Divider().padding(.leading, 58)
                            }
                        }
                    }
                    .background(AppTheme.surface, in: .rect(cornerRadius: StudyAppearance.radiusNested))

                    PrivacyPromisesCard()

                    Text("生效日期 \(LegalDocuments.effectiveDate)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: 460, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity)
            }
            .background(AppTheme.settingsBackground)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    if declined {
                        Text("你可以继续查阅条款，接受后再进入知序。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Button(action: accept) { Text("同意并继续").frame(maxWidth: .infinity) }
                        .buttonStyle(PrimaryFillButtonStyle())
                    Button("暂不同意") { declined = true }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                }
                .frame(maxWidth: 460)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(AppTheme.settingsBackground)
            }
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct BetaPrivacySettingsView: View {
    var onOpenAI: () -> Void = {}
    var onOpenGitHub: () -> Void = {}
    var onOpenSync: () -> Void = {}

    @EnvironmentObject private var workspace: AIWorkspace
    @EnvironmentObject private var sync: PersonalSyncCoordinator

    private var aiSummary: String {
        let count = workspace.settings.profiles.count
        return count == 0 ? "尚未配置" : "已配置 \(count) 个服务"
    }

    private var syncSummary: String {
        switch sync.transport {
        case .iCloud:
            guard let configuration = sync.iCloudConfiguration else { return "未开启" }
            return "iCloud · " + configuration.folderName
        case .github:
            guard let configuration = sync.configuration else { return "未开启" }
            return "GitHub · " + configuration.repository.fullName
        }
    }

    private var memorySummary: String {
        let memory = workspace.learningMemory
        let notes = memory.activeNotes.count
        if notes > 0 { return "\(notes) 条观察与讲解偏好" }
        if memory.hasProfile { return "已建立学习画像" }
        return memory.isEmpty ? "未建立" : "已保存讲解偏好"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 13) {
                        Image(systemName: "hand.raised.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(AppTheme.accentText)
                            .frame(width: 42, height: 42)
                            .background(AppTheme.accentSurface, in: Circle())
                        VStack(alignment: .leading, spacing: 4) {
                            Text("数据默认保存在本机")
                                .font(.headline)
                            Text("知序只在你主动配置或开启后连接外部服务。")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(PrivacyGuide.promises) { promise in
                            PrivacyPromiseRow(promise: promise)
                        }
                    }
                }
                .privacyCard()

                privacySection("数据在哪里") {
                    VStack(spacing: 0) {
                        ForEach(Array(PrivacyGuide.flows.enumerated()), id: \.element.id) { index, flow in
                            PrivacyFlowRow(flow: flow)
                            if index < PrivacyGuide.flows.count - 1 {
                                Divider().padding(.leading, 46)
                            }
                        }
                    }
                    .privacyCard(padding: 14)
                }

                privacySection("AI 请求会发送什么") {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(PrivacyGuide.aiRequestItems.enumerated()), id: \.offset) { _, item in
                            HStack(alignment: .top, spacing: 9) {
                                Image(systemName: "circle.fill")
                                    .font(.system(size: 5))
                                    .foregroundStyle(AppTheme.accent)
                                    .padding(.top, 6)
                                Text(item)
                                    .font(.callout)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Divider()
                        Text(PrivacyGuide.aiRequestNote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .privacyCard()
                }

                privacySection("管理我的数据") {
                    VStack(spacing: 0) {
                        PrivacyActionRow(icon: "sparkles", title: "AI 服务", subtitle: aiSummary, action: onOpenAI)
                        Divider().padding(.leading, 46)
                        PrivacyActionRow(icon: "arrow.triangle.2.circlepath", title: "个人数据同步",
                                         subtitle: syncSummary, action: onOpenSync)
                        Divider().padding(.leading, 46)
                        PrivacyActionRow(icon: "person.crop.circle", title: "GitHub 账号",
                                         subtitle: "查看连接状态或退出登录", action: onOpenGitHub)
                        Divider().padding(.leading, 46)
                        NavigationLink {
                            LearningMemoryView()
                        } label: {
                            PrivacyLinkLabel(icon: "brain.head.profile", title: "学习档案", subtitle: memorySummary)
                        }
                        .buttonStyle(.plain)
                        Divider().padding(.leading, 46)
                        PrivacyActionRow(icon: "gearshape", title: "系统权限",
                                         subtitle: "在系统设置中管理相机、通知等权限", action: openSystemSettings)
                    }
                    .privacyCard(padding: 14)
                }

                privacySection("政策文档") {
                    VStack(spacing: 0) {
                        ForEach(Array(LegalDocumentKind.allCases.enumerated()), id: \.element.id) { index, kind in
                            let document = LegalDocuments.document(kind)
                            NavigationLink {
                                PrivacyPolicyDocumentView(document: document)
                            } label: {
                                PrivacyDocumentLinkLabel(document: document)
                            }
                            .buttonStyle(.plain)
                            if index < LegalDocumentKind.allCases.count - 1 {
                                Divider().padding(.leading, 58)
                            }
                        }
                    }
                    .privacyCard(padding: 0)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("版本 \(LegalDocuments.revision) · 生效日期 \(LegalDocuments.effectiveDate)")
                    Link("问题反馈", destination: URL(string: "https://github.com/XYXBlAcG/LearningReader/issues")!)
                        .foregroundStyle(AppTheme.accentText)
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 4)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
        }
        .background(AppTheme.settingsBackground)
        .navigationTitle("隐私与数据")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func privacySection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            content()
        }
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

struct PrivacyPolicyDocumentView: View {
    let document: LegalDocument

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(document.title)
                        .font(.title.bold())
                    Text(document.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("生效日期 \(document.effectiveDate)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 2)

                ForEach(document.sections) { section in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(section.title)
                            .font(.headline)
                        ForEach(Array(section.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                            Text(paragraph)
                                .font(.callout)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !section.bullets.isEmpty {
                            VStack(alignment: .leading, spacing: 9) {
                                ForEach(Array(section.bullets.enumerated()), id: \.offset) { _, bullet in
                                    HStack(alignment: .top, spacing: 9) {
                                        Image(systemName: "circle.fill")
                                            .font(.system(size: 5))
                                            .foregroundStyle(AppTheme.accent)
                                            .padding(.top, 6)
                                        Text(bullet)
                                            .font(.callout)
                                            .foregroundStyle(.primary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                            .padding(.top, 2)
                        }
                    }
                    .privacyCard()
                }

                Text("版本 \(LegalDocuments.revision)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
        }
        .background(AppTheme.settingsBackground)
        .navigationTitle(document.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PrivacyPromisesCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "hand.raised.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(AppTheme.accentText)
                Text("隐私速览")
                    .font(.subheadline.weight(.semibold))
            }
            ForEach(PrivacyGuide.promises) { promise in
                PrivacyPromiseRow(promise: promise)
            }
        }
        .privacyCard()
    }
}

private struct PrivacyPromiseRow: View {
    let promise: PrivacyPromise

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: promise.symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.accentText)
                .frame(width: 28, height: 28)
                .background(AppTheme.accentSurface, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(promise.title)
                    .font(.subheadline.weight(.semibold))
                Text(promise.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct PrivacyFlowRow: View {
    let flow: PrivacyFlow

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: flow.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.accentText)
                .frame(width: 32, height: 32)
                .background(AppTheme.accentSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(flow.title)
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 4)
                    Text(flow.tag)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(AppTheme.accentText)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(AppTheme.accentSurface, in: Capsule())
                }
                Text(flow.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 2)
    }
}

private struct PrivacyDocumentLinkLabel: View {
    let document: LegalDocument

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: document.kind == .terms ? "doc.text" : "hand.raised")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AppTheme.accentText)
                .frame(width: 34, height: 34)
                .background(AppTheme.accentSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(document.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(document.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .contentShape(Rectangle())
    }
}

private struct PrivacyActionRow: View {
    let icon: String
    let title: String
    let subtitle: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            PrivacyLinkLabel(icon: icon, title: title, subtitle: subtitle)
        }
        .buttonStyle(.plain)
    }
}

private struct PrivacyLinkLabel: View {
    let icon: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.accentText)
                .frame(width: 32, height: 32)
                .background(AppTheme.accentSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 2)
        .contentShape(Rectangle())
    }
}

private struct PrivacyCardModifier: ViewModifier {
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous)
                    .strokeBorder(StudyAppearance.separator, lineWidth: 1)
            }
    }
}

private extension View {
    func privacyCard(padding: CGFloat = 16) -> some View {
        modifier(PrivacyCardModifier(padding: padding))
    }
}
