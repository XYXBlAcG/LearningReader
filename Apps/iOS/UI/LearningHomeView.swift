import SwiftUI
import UIKit
import LearningCore
import PracticeCore

struct LearningHomeView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var reader: ReaderController
    @ObservedObject var journal: LearningJournal
    @ObservedObject var weeklyPapers: WeeklyPracticeWorkspace
    @EnvironmentObject private var practice: PracticeWorkspace
    @AppStorage(WeeklyPracticeWorkspace.homeVisibilityKey) private var showWeeklyPaper = true
    let onContinue: () -> Void
    let onReview: (UUID) -> Void
    let onOpen: (LearningLocation) -> Void
    let onSettings: () -> Void
    let onCourses: () -> Void
    let onSearch: () -> Void
    let onDestination: (HomeDestination, HomeAIContext?) -> Void
    var onAssistantTask: (AssistantTaskDestination) -> Void = { _ in }
    var onOpenWeeklyPaper: (WeeklyPracticeRun) -> Void = { _ in }
    var onRetryWeeklyPaper: (WeeklyPracticeRun) -> Void = { _ in }
    @State private var now = Date()
    @State private var reviewSummary = HomeReviewSummary.empty
    @State private var readingSummary = HomeReadingSummary.empty
    @State private var reviewWork: Task<Void, Never>?
    @State private var readingWork: Task<Void, Never>?
    @State private var chapter: ChapterReview?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            let weekly = showWeeklyPaper && (!weeklyPapers.homeRuns.isEmpty || weeklyPapers.nextScheduled != nil)
                ? WeeklyPracticeRows(workspace: weeklyPapers, onOpen: onOpenWeeklyPaper, onRetry: onRetryWeeklyPaper)
                : nil
            HomeCockpitLayout(dashboard: dashboard, actions: actions, issue: journal.issue,
                              onAssistantTask: onAssistantTask, weekly: weekly, date: now)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 110)
                .frame(maxWidth: 920)
                .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(AppTheme.homeBackground.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("搜索", systemImage: "magnifyingglass", action: onSearch)
                Button("设置", systemImage: "gearshape", action: onSettings)
            }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { now = Date() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in now = Date() }
        .onReceive(practice.$items) { updateReviews($0) }
        .onReceive(journal.$archive) { updateReading($0) }
        .onChange(of: model.selected?.id) { _, _ in updateReading(journal.archive) }
        .onChange(of: now) { _, _ in
            updateReviews(practice.items)
            updateReading(journal.archive)
        }
        .onDisappear { reviewWork?.cancel(); readingWork?.cancel() }
        .sheet(item: $chapter) { item in ChapterReviewEditor(source: item.source, existing: item, journal: journal, onRead: { onOpen(item.source) }) }
    }

    @MainActor private var dashboard: HomeDashboard {
        HomeDashboard(review: reviewSummary, reading: readingSummary, sessionCurrent: practice.session?.current, model: model, reader: reader)
    }

    @MainActor private var actions: HomeActions {
        HomeActions(
            onContinue: continueLearning,
            onReview: onReview,
            onCourses: onCourses,
            onDestination: { onDestination($0, $0 == .assistant ? dashboard.context(model: model, reader: reader) : nil) },
            onChapter: { chapter = $0 }
        )
    }

    @MainActor private func continueLearning() {
        if reader.state?.hasDocument == true, reader.loadedSourceID == model.selected?.id {
            onContinue()
        } else if let recent = dashboard.recentLocation {
            onOpen(recent)
        } else {
            onContinue()
        }
    }

    private func updateReviews(_ items: [PracticeItem]) {
        reviewWork?.cancel()
        let date = now
        reviewWork = Task {
            guard let value = try? await BackgroundWork.run({ HomeReviewSummary(items: items, now: date) }),
                  !Task.isCancelled else { return }
            reviewSummary = value
        }
    }

    private func updateReading(_ archive: LearningArchive) {
        readingWork?.cancel()
        let date = now
        let course = model.selected?.id
        readingWork = Task {
            guard let value = try? await BackgroundWork.run({ HomeReadingSummary(archive: archive, courseID: course, now: date) }),
                  !Task.isCancelled else { return }
            readingSummary = value
        }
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
