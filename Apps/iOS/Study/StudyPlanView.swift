import SwiftUI
import AICore
import PracticeCore

struct StudyPlanView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var journal: LearningJournal
    @ObservedObject var workspace: WeeklyPracticeWorkspace
    let onOpen: (WeeklyPracticeRun) -> Void
    @State private var reminder = false

    var body: some View {
        List {
            Section {
                NavigationLink("复习与提醒") { PracticeSettingsView() }
                NavigationLink("定时任务") {
                    ScheduledStudySettingsView(model: model, journal: journal, workspace: workspace, onOpen: onOpen)
                }
            } footer: {
                Text("复习决定每天先看哪些题；定时任务按设定时间生成练习或试卷。两者共用同一份学习记录。")
            }
            Section("今日") {
                let next = workspace.nextScheduled
                if let next {
                    LabeledContent("下次定时任务", value: next.formatted(date: .abbreviated, time: .shortened))
                } else {
                    Text("还没有启用的定时任务").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(workspace.homeRuns.prefix(3)) { run in
                    Button {
                        onOpen(run)
                    } label: {
                        LabeledContent(run.kind.title, value: run.day)
                    }
                }
            }
        }
        .appSettingsChrome()
        .navigationTitle("学习计划")
        .navigationBarTitleDisplayMode(.inline)
    }
}
