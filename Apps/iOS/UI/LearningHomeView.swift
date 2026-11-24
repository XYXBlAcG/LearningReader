import SwiftUI
import UIKit
import LearningCore
import PracticeCore

struct LearningHomeView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var reader: ReaderController
    @ObservedObject var journal: LearningJournal
    @EnvironmentObject private var practice: PracticeWorkspace
    @EnvironmentObject private var ai: AIWorkspace
    let onContinue: () -> Void
    let onReview: (UUID) -> Void
    let onOpen: (LearningLocation) -> Void
    let onSettings: () -> Void
    let onCourses: () -> Void
    let onClassroom: () -> Void
    let onSearch: () -> Void
    let onPractice: (Int) -> Void
    let onPDF: () -> Void
    var onAgent: () -> Void = {}
    var onGlossary: () -> Void = {}
    var hasGlossary = false
    let onAskAI: (HomeAIContext?) -> Void
    var onAssistantTask: (AssistantTaskDestination) -> Void = { _ in }
    var onOpenWeeklyPaper: (WeeklyPracticeRun) -> Void = { _ in }
    var onRetryWeeklyPaper: () -> Void = {}
    @State private var now = Date()
    @State private var chapter: ChapterReview?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                WeeklyPracticeCard(workspace:ai.weeklyPapers,onOpen:onOpenWeeklyPaper,onRetry:onRetryWeeklyPaper)
                HomeCockpitLayout(dashboard: dashboard, actions: actions, now: now, issue: journal.issue, onAssistantTask: onAssistantTask)
            }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 110)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(AppTheme.pageBackground)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar { ToolbarItem(placement: .primaryAction) { Button("设置", systemImage: "gearshape", action: onSettings) } }
        .onChange(of: scenePhase) { _, phase in if phase == .active { now = Date() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in now = Date() }
        .sheet(item: $chapter) { item in ChapterReviewEditor(source: item.source, existing: item, journal: journal, onRead: { onOpen(item.source) }) }
    }

    @MainActor private var dashboard: HomeDashboard {
        HomeDashboard(practice: practice, journal: journal, model: model, reader: reader, now: now)
    }

    @MainActor private var actions: HomeActions {
        HomeActions(
            onContinue: continueLearning,
            onReview: onReview,
            onOpen: onOpen,
            onCourses: onCourses,
            onClassroom: onClassroom,
            onSearch: onSearch,
            onPractice: onPractice,
            onPDF: onPDF,
            onAskAI: { openAI() },
            onAgent: onAgent,
            onGlossary: onGlossary,
            onChapter: { chapter = $0 },
            hasGlossary: hasGlossary
        )
    }

    @MainActor private func continueLearning() {
        if reader.state?.hasDocument == true {
            onContinue()
        } else if let recent = dashboard.recentLocation {
            onOpen(recent)
        } else {
            onContinue()
        }
    }

    private func openAI() {
        onAskAI(currentContext)
    }

    @MainActor private var currentContext: HomeAIContext? {
        HomeDashboard(practice: practice, journal: journal, model: model, reader: reader, now: now).context(model: model, reader: reader)
    }
}

struct ChapterReviewEditor: View {
    let source: LearningLocation
    var existing: ChapterReview?
    @ObservedObject var journal: LearningJournal
    let onRead: () -> Void
    @State private var date: Date
    @Environment(\.dismiss) private var dismiss

    init(source: LearningLocation, existing: ChapterReview? = nil, journal: LearningJournal, onRead: @escaping () -> Void) {
        self.source = source
        self.existing = existing
        self.journal = journal
        self.onRead = onRead
        _date = State(initialValue: existing?.due ?? Date())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(source.title)
                    DatePicker("回顾日期", selection: $date, displayedComponents: .date)
                }
                Section("回顾建议") {
                    Text("回忆核心定义与适用条件")
                    Text("梳理关键证明")
                    Text("独立完成一道代表题")
                    Button("打开原文") { dismiss(); onRead() }
                }
                if let existing {
                    Section {
                        Button("已完成章节回顾") {
                            journal.complete(existing.id)
                            if journal.issue == nil { dismiss() }
                        }
                    }
                }
                if let issue = journal.issue { Text(issue).foregroundStyle(.red) }
            }
            .navigationTitle("章节回顾")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存安排") {
                        journal.schedule(source, date: date)
                        if journal.issue == nil { dismiss() }
                    }
                }
            }
        }
    }
}
