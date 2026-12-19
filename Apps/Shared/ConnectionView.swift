import SwiftUI
import LearningCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

struct ConnectionView: View {
    @ObservedObject var model: ReaderModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            GitHubConnectionContent(model: model)
                .navigationTitle("GitHub 设置")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .frame(minWidth: 320, minHeight: 420)
    }
}

struct GitHubConnectionContent: View {
    @ObservedObject var model: ReaderModel
    var dismissOnSignIn = true
    @Environment(\.dismiss) private var dismiss
    @AppStorage("githubClientID") private var clientID = ""
    @State private var challenge: DeviceChallenge?
    @State private var loginTask: Task<Void, Never>?

    private var manualSignIn: some View {
        Group {
            TextField("GitHub App Client ID", text: $clientID).autocorrectionDisabled().disabled(model.authenticating)
            Button(model.authorized ? "重新登录 GitHub（设备码）" : "使用设备码登录") { start(web: false) }
                .disabled(clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.authenticating || model.syncing)
        }
    }

    private func start(web: Bool) {
        let manual = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = web ? GitHubOAuthConfig.clientID : (manual.isEmpty ? GitHubOAuthConfig.clientID : manual)
        loginTask = Task {
            do {
                try await model.signIn(clientID: id, web: web) { challenge = $0 }
                challenge = nil
                if dismissOnSignIn { dismiss() }
                model.sync()
            } catch is CancellationError {
                challenge = nil
            } catch {
                challenge = nil
                model.issue = error.localizedDescription
            }
        }
    }

    var body: some View {
        Form {
            Section("GitHub") {
                LabeledContent("账号", value: model.authorized ? model.account : "尚未登录")
                if GitHubOAuthConfig.webConfigured {
                    Button(model.authorized ? "重新登录 GitHub" : "使用 GitHub 登录") { start(web: true) }
                        .disabled(model.authenticating || model.syncing)
                    Text("登录在应用内完成，无需复制链接或验证码。")
                        .font(.caption).foregroundStyle(.secondary)
                    DisclosureGroup("高级：使用自建 GitHub App") { manualSignIn }
                } else if GitHubOAuthConfig.hasBuiltInClient {
                    Button(model.authorized ? "重新登录 GitHub" : "使用 GitHub 登录") { start(web: false) }
                        .disabled(model.authenticating || model.syncing)
                    Text("在应用内确认验证码即可登录，无需复制链接或填写 Client ID。")
                        .font(.caption).foregroundStyle(.secondary)
                    DisclosureGroup("高级：使用自建 GitHub App") { manualSignIn }
                } else {
                    manualSignIn
                }
                if model.authorized { Button("退出登录，保留离线课程", role: .destructive) { model.signOut() }.disabled(model.authenticating) }
            }
            if let challenge {
                Section("在 GitHub 确认登录") {
                    HStack {
                        Text(challenge.user_code).font(.title2.monospaced()).textSelection(.enabled)
                        Spacer()
                        Button("复制验证码") {
                            #if os(iOS)
                            UIPasteboard.general.string = challenge.user_code
                            #else
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(challenge.user_code, forType: .string)
                            #endif
                        }
                    }
                    Button("在应用内打开 GitHub 验证页") { model.openVerificationPage(challenge) }
                    Text("验证页会在应用内打开：输入上方验证码并确认，然后回到知序，登录会自动完成。")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("取消登录") { loginTask?.cancel() }
                }
            }
            Section {
                Link("注册 GitHub App", destination: URL(string: "https://github.com/settings/apps/new")!)
                Link("管理 GitHub App 仓库授权", destination: URL(string: "https://github.com/settings/installations")!)
                #if os(iOS)
                Text("启用 Device Flow；只阅读课程时 Contents 设为 Read-only；需要手动提交课程文件或个人数据同步时改为 Read and write。授权需要访问的仓库；修改权限后需在安装设置中批准新增权限，再重新登录。填写 Client ID；无需 Client Secret 或私钥。").font(.caption).foregroundStyle(.secondary)
                #else
                Text("启用 Device Flow；只阅读课程时 Contents 设为 Read-only；需要个人数据同步时改为 Read and write。授权需要学习的私有仓库。填写 Client ID；无需 Client Secret 或私钥。").font(.caption).foregroundStyle(.secondary)
                #endif
                if let revision = model.snapshot?.revision { LabeledContent("离线版本", value: String(revision.prefix(10))) }
            }
        }
        .formStyle(.grouped)
        #if os(iOS)
        .scrollContentBackground(.hidden)
        .background(StudyAppearance.settingsCanvas.ignoresSafeArea())
        #else
        .macSettingsChrome()
        #endif
        .alert("GitHub 登录", isPresented: Binding(get: { model.issue != nil }, set: { if !$0 { model.issue = nil } })) { Button("知道了") { model.issue = nil } } message: { Text(model.issue ?? "") }
        .onDisappear { loginTask?.cancel() }
    }
}
