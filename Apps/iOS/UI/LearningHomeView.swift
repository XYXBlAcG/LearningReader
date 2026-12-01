import SwiftUI
import UIKit
import LearningCore
import PracticeCore

struct LearningHomeView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var reader: ReaderController
    @ObservedObject var journal: LearningJournal
    @ObservedObject var weeklyPapers: WeeklyPracticeWorkspace
    var classroomDraftCount: Int = 0
    var onFocusReading: ((LearningLocation, Int) -> Void) = { _, _ in }
    @EnvironmentObject private var practice: PracticeWorkspace
    @EnvironmentObject private var focus: FocusStore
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
    @State private var focusPreset: FocusPreset?
    @State private var recommendationMinutes: Int?
    @State private var recommendationRotation = 0
    @State private var recommendationBored = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            let weekly = showWeeklyPaper && (!weeklyPapers.homeRuns.isEmpty || weeklyPapers.nextScheduled != nil)
                ? WeeklyPracticeRows(workspace: weeklyPapers, onOpen: onOpenWeeklyPaper, onRetry: onRetryWeeklyPaper)
                : nil
            HomeCockpitLayout(dashboard: dashboard, actions: actions, issue: journal.issue,
                              onAssistantTask: onAssistantTask, weekly: weekly, date: now,
                              focusSummary: focus.summary(now: now),
                              recommendations: recommendations,
                              recommendationMinutes: recommendationMinutes,
                              recommendationBored: recommendationBored,
                              onFocus: { focusPreset = FocusPreset(kind: .free, minutes: 25, title: nil, autoStart: false) },
                              onRecommendation: openRecommendation,
                              onRecommendationMinutes: { value in
                                  recommendationMinutes = value
                                  recommendationBored = false
                              },
                              onRefreshRecommendations: {
                                  recommendationRotation += 1
                                  recommendationBored = false
                              },
                              onBoredRecommendations: {
                                  recommendationRotation += 1
                                  recommendationBored = true
                              })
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
        .fullScreenCover(item: $focusPreset) { preset in
            FocusSessionView(initialKind: preset.kind, initialMinutes: preset.minutes,
                             initialTitle: preset.title, autoStart: preset.autoStart)
        }
    }

    private var recommendations: [StudyRecommendation] {
        let courseID = model.selected?.id ?? ""
        let documents = (model.snapshot?.course.documents ?? []).map { document in
            StudyDocumentRef(courseID: courseID, kind: document.kind.rawValue, path: document.path,
                             title: documentTitle(document.path))
        }
        let recent = Set(journal.archive.events.compactMap { event -> String? in
            guard event.date > Date().addingTimeInterval(-14 * 86_400) else { return nil }
            return [event.source.courseID, event.source.kind, event.source.path].joined(separator: ":")
        })
        let chapters = journal.archive.chapters.filter { $0.due <= now }.map {
            StudyDocumentRef(courseID: $0.source.courseID, kind: $0.source.kind, path: $0.source.path, title: $0.source.title)
        }
        let englishDue = practice.items.filter {
            !$0.isRemoved && $0.subject == .english && $0.scheduled && !$0.reviews.isEmpty
                && EnglishReviewPolicy.eligibleDate(for: $0) <= now
        }.count
        let day = Int(now.timeIntervalSince1970 / 86_400)
        let seed = UInt64(max(0, day * 97 + recommendationRotation * 31 + (recommendationBored ? 131 : 0)))
        return StudyRecommendationEngine.make(.init(items: practice.items, documents: documents,
                                                   recentDocumentKeys: recent, chaptersDue: chapters,
                                                   englishDue: englishDue, classroomDrafts: classroomDraftCount,
                                                   availableMinutes: recommendationMinutes,
                                                   bored: recommendationBored, seed: seed, now: now))
    }

    private func documentTitle(_ path: String) -> String {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        let stem = name.hasSuffix(".md") ? String(name.dropLast(3)) : name
        let stripped = stem.replacingOccurrences(of: #"^\d+(?:-\d+)*[-.]?"#, with: "", options: .regularExpression)
        return stripped.isEmpty ? stem : stripped
    }

    private func openRecommendation(_ recommendation: StudyRecommendation) {
        switch recommendation.action {
        case .review(let id):
            onReview(id)
        case .openDocument(let reference):
            guard let course = model.library.sources.first(where: { $0.id == reference.courseID }) else {
                onCourses()
                return
            }
            onOpen(LearningLocation(course: course, kind: reference.kind, path: reference.path, title: reference.title))
        case .englishReview:
            onDestination(.englishReview, nil)
        case .classroom:
            onDestination(.classroom, nil)
        case .focus(let reference, let minutes):
            guard let course = model.library.sources.first(where: { $0.id == reference.courseID }) else {
                onCourses()
                return
            }
            onFocusReading(LearningLocation(course: course, kind: reference.kind, path: reference.path, title: reference.title), minutes)
        case .browseCourses:
            onCourses()
        }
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

private struct FocusPreset: Identifiable {
    let id = UUID()
    let kind: FocusSession.Kind
    let minutes: Int
    let title: String?
    let autoStart: Bool
}
