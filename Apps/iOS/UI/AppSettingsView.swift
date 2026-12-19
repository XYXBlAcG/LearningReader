import SwiftUI
import UserNotifications
import PracticeCore

struct AppSettingsView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var journal:LearningJournal
    @ObservedObject var classroom:ClassroomWorkspace
    var onOpenWeeklyPaper: (WeeklyPracticeRun) -> Void
    var onOpenLink: (LearningTodoLink) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var aiWorkspace: AIWorkspace
    @State private var github = false
    @State private var ai = false
    @State private var sync = false
    @State private var about = false
    @AppStorage(AssistantBackgroundTasks.notificationPreference) private var taskNotifications = false
    @AppStorage(AssistantFloatingEntry.preference) private var floatingAssistant = true
    @State private var notificationIssue = false
    @AppStorage("agentApprovalMode") private var approvalMode = ApprovalMode.ask.rawValue
    @AppStorage("showQuestionTools") private var showQuestionTools=false
    @AppStorage("glossaryMode") private var glossaryMode = "once"
    var body: some View {
        NavigationStack {
            Form {
                Section("学习") {
                    NavigationLink("今日清单") {
                        LearningTodoView(linkOptions: LearningTodoLink.options(model: model, weekly: aiWorkspace.weeklyPapers)) { link in
                            onOpenLink(link)
                        }
                    }
                    NavigationLink("学习计划") {
                        StudyPlanView(model: model, journal: journal, workspace: aiWorkspace.weeklyPapers, onOpen: onOpenWeeklyPaper)
                    }
                }
                Section("阅读") {
                    NavigationLink("阅读外观") { ReaderAppearanceSettingsView() }
                    Toggle("题目工具按钮", isOn: $showQuestionTools)
                    Picker("术语标注", selection: $glossaryMode) {
                        Text("每篇首次").tag("once")
                        Text("全部出现").tag("all")
                        Text("关闭").tag("off")
                    }
                }
                Section("AI") {
                    NavigationLink("AI 服务") { AISettingsView() }
                    Toggle("悬浮助手", isOn: $floatingAssistant)
                    Toggle("任务通知", isOn: $taskNotifications)
                        .onChange(of: taskNotifications) { _, enabled in
                            guard enabled else { return }
                            Task {
                                let allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
                                if !allowed { taskNotifications = false; notificationIssue = true }
                            }
                        }
                    if notificationIssue { Text("通知未开启").font(.caption).foregroundStyle(.secondary) }
                }
                Section("外观") {
                    AppearancePicker()
                }
                Section("同步") {
                    Button("GitHub 账号") { github = true }
                    Button("同步学习数据") { sync = true }
                }
                Section("高级") {
                    NavigationLink("数学键盘", destination: KeyboardLayoutView.init)
                    Picker("Agent 操作批准", selection: $approvalMode) {
                        ForEach(ApprovalMode.allCases) { mode in
                            Text(mode.title).tag(mode.rawValue)
                        }
                    }
                }
                Section {
                    NavigationLink("隐私与数据") {
                        BetaPrivacySettingsView(onOpenAI: { ai = true },
                                                onOpenGitHub: { github = true },
                                                onOpenSync: { sync = true })
                    }
                    Button("关于") { about = true }
                }
            }
            .appSettingsChrome()
            .navigationTitle("设置")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .sheet(isPresented: $github) { ConnectionView(model: model) }
            .sheet(isPresented: $ai) { AISettingsView() }
            .sheet(isPresented: $sync) { SyncSettingsView(model: model, journal: journal, classroom: classroom) }
            .sheet(isPresented: $about) { AboutView() }
            .dismissKeyboardToolbar()
        }
    }
}
