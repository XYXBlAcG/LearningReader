import SwiftUI

struct BetaConsentView: View {
    let accept: () -> Void
    @State private var declined = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Image("AboutIcon")
                        .resizable().frame(width: 58, height: 58)
                        .clipShape(.rect(cornerRadius: 15))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("欢迎使用知序").font(.largeTitle.bold())
                        Text("开始前，请阅读测试服务条款和隐私政策。你可以在设置中随时查看。")
                            .foregroundStyle(.secondary)
                    }
                    VStack(spacing: 0) {
                        ForEach(BetaPolicy.allCases) { policy in
                            NavigationLink {
                                BetaPolicyView(policy: policy)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: policy == .terms ? "doc.text" : "hand.raised")
                                        .foregroundStyle(AppTheme.accent)
                                        .frame(width: 24)
                                    Text(policy.title).foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                                }
                                .padding(14)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if policy == .terms { Divider().padding(.leading, 48) }
                        }
                    }
                    .background(.background, in: .rect(cornerRadius: 18))
                    Label("AI 配置与学习数据只保存在本机，同步由你主动开启。", systemImage: "checkmark.shield")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if declined {
                        Text("你可以继续查阅条款，接受后再进入知序。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: 460, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity)
            }
            .background(AppTheme.pageBackground)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    Button(action: accept) { Text("同意并继续").frame(maxWidth: .infinity) }
                        .buttonStyle(.glassProminent)
                        .tint(AppTheme.accent)
                        .controlSize(.large)
                    Button("暂不同意") { declined = true }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                }
                .frame(maxWidth: 460)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(.bar)
            }
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct BetaPolicyView: View {
    let policy: BetaPolicy

    var body: some View {
        List {
            ForEach(policy.sections, id: \.title) { section in
                Section(section.title) { Text(section.body).foregroundStyle(.primary) }
            }
            Text("生效日期 \(BetaConsent.revision)")
                .font(.footnote).foregroundStyle(.secondary)
                .listRowBackground(Color.clear)
        }
        .navigationTitle(policy.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct BetaPrivacySettingsView: View {
    var body: some View {
        List {
            Section("条款") {
                ForEach(BetaPolicy.allCases) { policy in
                    NavigationLink(policy.title) { BetaPolicyView(policy: policy) }
                }
            }
        }
        .navigationTitle("隐私政策")
    }
}
