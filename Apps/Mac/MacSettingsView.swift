import SwiftUI
import LearningCore

struct MacSettingsView: View {
    @ObservedObject var service: MacAIService
    @ObservedObject var model: ReaderModel
    @ObservedObject var relay: MacRelayService
    @StateObject private var aiDraft = MacAISettingsDraft()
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
            MacRelaySettingsView(relay: relay)
                .tabItem { Label("接力", systemImage: "arrow.left.arrow.right") }
                .tag("relay")
        }
        .navigationTitle("知序设置")
        .preferredColorScheme(appearance.scheme)
    }

    private var general: some View {
        Form {
            Picker("外观", selection: $appearance) {
                ForEach(AppearancePreference.allCases) { preference in
                    Text(preference.title).tag(preference)
                }
            }
            Toggle("同步课程前显示待提交文件", isOn: $showCommitFiles)
            Text("关闭后，本地 Git 课程同步会直接提交并推送所有变更；仍可在同步窗口查看日志。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }

    private var reader: some View {
        MacReaderSettingsView()
            .formStyle(.grouped)
    }

    private var github: some View {
        ConnectionView(model: model)
    }

    private var ai: some View {
        VStack(spacing: 0) {
            MacAISettingsPane(service: service, draft: aiDraft)
            Divider()
            HStack(spacing: 10) {
                if let error = aiDraft.error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                Button("保存") { aiDraft.save(into: service) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!aiDraft.canSave)
            }
            .padding(12)
        }
    }
}
