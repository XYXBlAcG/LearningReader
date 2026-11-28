import SwiftUI
import UserNotifications
import PracticeCore

struct AppSettingsView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var journal:LearningJournal
    @ObservedObject var classroom:ClassroomWorkspace
    var onOpenWeeklyPaper: (WeeklyPracticeRun) -> Void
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
                    NavigationLink("复习与提醒") { PracticeSettingsView() }
                    NavigationLink("定时任务") {
                        ScheduledStudySettingsView(model: model, journal: journal, workspace: aiWorkspace.weeklyPapers, onOpen: onOpenWeeklyPaper)
                    }
                    NavigationLink("数学键盘", destination: KeyboardLayoutView.init)
                }
                Section("阅读") {
                    Toggle("显示题目工具按钮",isOn:$showQuestionTools)
                    NavigationLink("阅读外观") { ReaderAppearanceSettingsView() }
                    Picker("术语自动标注",selection:$glossaryMode) {
                        Text("每篇首次出现").tag("once")
                        Text("全部出现位置").tag("all")
                        Text("关闭自动标注").tag("off")
                    }
                }
                Section("AI") {
                    Button("AI 服务与提示词") { ai = true }
                    Toggle("显示悬浮助手", isOn: $floatingAssistant)
                    Toggle("AI 任务通知", isOn: $taskNotifications)
                        .onChange(of: taskNotifications) { _, enabled in
                            guard enabled else { return }
                            Task {
                                let allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
                                if !allowed { taskNotifications = false; notificationIssue = true }
                            }
                        }
                    if notificationIssue { Text("可在系统设置中允许知序通知。").font(.caption).foregroundStyle(.secondary) }
                }
                Section("Agent 权限") {
                    Picker("操作批准方式", selection: $approvalMode) {
                        ForEach(ApprovalMode.allCases) { mode in
                            Text(mode.title).tag(mode.rawValue)
                        }
                    }
                    Text(ApprovalMode(rawValue: approvalMode)?.detail ?? "")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("同步") {
                    Button("GitHub 登录与设置") { github = true }
                    Button("同步笔记、讲解、课堂与学习记录") { sync = true }
                }
                Section("外观") {
                    AppearancePicker()
                }
                Section {
                    Button("关于") { about = true }
                }
            }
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
