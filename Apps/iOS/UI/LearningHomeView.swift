import SwiftUI
import UIKit
import LearningCore
import PracticeCore
import AICore

struct LearningHomeView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var reader: ReaderController
    @ObservedObject var journal: LearningJournal
    @ObservedObject var weeklyPapers: WeeklyPracticeWorkspace
    var classroomDraftCount: Int = 0
    var onFocus: () -> Void = {}
    @EnvironmentObject private var practice: PracticeWorkspace
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var todos: LearningTodoStore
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
    @State private var todoEditor = false
    @State private var todoFocusOnAppear = false
    @State private var pendingTodoLink: LearningTodoLink?
    @State private var recommendationMinutes: Int?
    @State private var recommendationRotation = 0
    @State private var assessmentRevision = 0
    @EnvironmentObject private var toast: ToastCenter
    @EnvironmentObject private var ai: AIWorkspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var visibility = HomeVisibility()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            let weekly = WeeklyPracticeRows(workspace: weeklyPapers, hidden: Set(visibility.hidden.keys),
                                            onHide: hide, onOpen: onOpenWeeklyPaper, onRetry: onRetryWeeklyPaper)
            let todoActive = todos.active(on: now)
            let todoDone = todos.completed(on: now).count
            HomeCockpitLayout(dashboard: dashboard, actions: actions, issue: journal.issue,
                              onAssistantTask: onAssistantTask, weekly: showWeeklyPaper && weekly.hasRows ? weekly : nil, date: now,
                              focusSummary: focus.summary(now: now), visibility: visibility,
                              todoActive: todoActive, todoDone: todoDone, todoReadOnly: todos.isReadOnly,
                              onTodoToggle: toggleTodo, onTodoOpen: { task in
                                  if let link = task.link { openTodoLink(link) }
                              }, onTodoAdd: {
                                  todoFocusOnAppear = true
                                  todoEditor = true
                              }, onTodoEditor: {
                                  todoFocusOnAppear = false
                                  todoEditor = true
                              },
                              onHide: hide, canResumeVocabulary: practice.englishSession?.current != nil,
                              recommendations: recommendations,
                              recommendationMinutes: recommendationMinutes,
                              onFocus: onFocus,
                              onStartFocus: { minutes in
                                  let title = dashboard.currentDocumentTitle ?? dashboard.recentLocation?.title ?? "学习"
                                  _ = focus.start(kind: .free, title: title, plannedMinutes: minutes, mode: .inApp)
                              },
                              onRecommendation: openRecommendation,
                              onRecommendationMinutes: { value in
                                  recommendationMinutes = value
                              },
                              onRefreshRecommendations: {
                                  recommendationRotation += 1
                              })
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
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
        .onReceive(ai.assessments.$archive) { _ in assessmentRevision += 1 }
        .onChange(of: model.selected?.id) { _, _ in updateReading(journal.archive) }
        .onChange(of: now) { _, _ in
            updateReviews(practice.items)
            updateReading(journal.archive)
        }
        .onDisappear { reviewWork?.cancel(); readingWork?.cancel() }
        .sheet(item: $chapter) { item in ChapterReviewEditor(source: item.source, existing: item, journal: journal, onRead: { onOpen(item.source) }) }
        .sheet(isPresented: $todoEditor, onDismiss: {
            todoFocusOnAppear = false
            if let link = pendingTodoLink {
                pendingTodoLink = nil
                openTodoLink(link)
            }
        }) {
            NavigationStack {
                LearningTodoView(linkOptions: todoLinkOptions, focusDraftOnAppear: todoFocusOnAppear) { link in
                    pendingTodoLink = link
                    todoEditor = false
                }
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { todoEditor = false }
                        }
                    }
            }
        }
    }

    private var todoLinkOptions: [LearningTodoLink] {
        LearningTodoLink.options(model: model, weekly: weeklyPapers)
    }

    private func openTodoLink(_ link: LearningTodoLink) {
        switch link.kind {
        case .document:
            if let location = link.location { onOpen(location) }
        case .paper:
            guard let id = link.runID,
                  let run = weeklyPapers.runs.first(where: { $0.id == id && $0.state == .ready && !$0.visibleQuestions.isEmpty }) else {
                toast.show("关联的试卷已不存在，可在清单里取消关联", icon: "exclamationmark.triangle")
                return
            }
            onOpenWeeklyPaper(run)
        }
    }

    private var recommendations: [StudyRecommendation] {
        let courseID = model.selected?.id ?? ""
        let documents = (model.snapshot?.course.documents ?? []).map { document in
            StudyDocumentRef(courseID: courseID, kind: document.kind.rawValue, path: document.path,
                             title: documentTitle(document.path),
                             minutes: readingMinutes(document.source))
        }
        let recent = Set(journal.archive.events.compactMap { event -> String? in
            guard event.date > now.addingTimeInterval(-14 * 86_400) else { return nil }
            return [event.source.courseID, event.source.kind, event.source.path].joined(separator: ":")
        })
        let minutesByKey = Dictionary(documents.map { ($0.key, $0.minutes ?? 20) },
                                      uniquingKeysWith: { first, _ in first })
        let chapters = dashboard.chapters.map { chapter in
            let key = [chapter.source.courseID, chapter.source.kind, chapter.source.path].joined(separator: ":")
            return StudyDocumentRef(courseID: chapter.source.courseID, kind: chapter.source.kind,
                                    path: chapter.source.path, title: chapter.source.title,
                                    minutes: minutesByKey[key] ?? 20)
        }
        var excluded = Set(visibility.hidden.keys)
        for chapter in dashboard.chapters where !visibility.shows(chapter.legacyHomeHideKey) {
            excluded.insert(chapter.homeHideKey)
        }
        let day = Int(now.timeIntervalSince1970 / 86_400)
        let seed = UInt64(max(0, day * 97 + recommendationRotation * 31))
        let currentKey: String? = {
            if let state = reader.state, state.hasDocument, let kind = state.documentKind,
               reader.loadedSourceID == courseID {
                return [courseID, kind, state.path].joined(separator: ":")
            }
            if let latest = dashboard.recentLocation, latest.courseID == courseID {
                return [latest.courseID, latest.kind, latest.path].joined(separator: ":")
            }
            return nil
        }()
        let courseTitles = Dictionary(uniqueKeysWithValues: model.library.sources.map { ($0.id, $0.title) })
        let documentTitles = Dictionary((model.snapshot?.course.documents ?? []).map { document in
            ([courseID, document.kind.rawValue, document.path].joined(separator: ":"), documentTitle(document.path))
        }, uniquingKeysWith: { first, _ in first })
        return StudyRecommendationEngine.make(.init(items: practice.items, documents: documents,
                                                   courseTitles: courseTitles, documentTitles: documentTitles,
                                                   recentDocumentKeys: recent, chaptersDue: chapters,
                                                   englishDue: dashboard.review.englishDue,
                                                   classroomDrafts: classroomDraftCount,
                                                   availableMinutes: recommendationMinutes,
                                                   seed: seed, now: now,
                                                   rotation: recommendationRotation,
                                                   currentDocumentKey: currentKey,
                                                   followUp: followUpCandidate.map {
                                                       StudyFollowUpPrompt(id: $0.id, title: $0.title, reason: $0.reason)
                                                   }), excluding: excluded)
    }

    private func documentTitle(_ path: String) -> String {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        let stem = name.hasSuffix(".md") ? String(name.dropLast(3)) : name
        let stripped = stem.replacingOccurrences(of: #"^\d+(?:-\d+)*[-.]?"#, with: "", options: .regularExpression)
        return stripped.isEmpty ? stem : stripped
    }

    private func readingMinutes(_ text: String) -> Int {
        let cjk = text.unicodeScalars.reduce(0) { count, scalar in
            (0x4E00...0x9FFF).contains(scalar.value) ? count + 1 : count
        }
        let other = max(0, text.count - cjk)
        let minutes = Double(cjk) / 320 + Double(other) / 900
        return min(45, max(2, Int(minutes.rounded(.up))))
    }

    private func hide(_ id: String, title: String) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            visibility.hide(id, title: title)
        }
        toast.show("已从首页隐藏", icon: "eye.slash")
    }

    private func toggleTodo(_ id: UUID) {
        let date = Date()
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.28, extraBounce: 0.05)) {
            todos.toggle(id, now: date)
            now = date
        }
    }

    private func openRecommendation(_ recommendation: StudyRecommendation) {
        switch recommendation.action {
        case .review(let id):
            visibility.lastActivity = .review
            onReview(id)
        case .openDocument(let reference):
            guard let course = model.library.sources.first(where: { $0.id == reference.courseID }) else {
                onCourses()
                return
            }
            onOpen(LearningLocation(course: course, kind: reference.kind, path: reference.path, title: reference.title))
        case .englishReview:
            visibility.lastActivity = .vocabulary
            onDestination(.englishContinue, nil)
        case .classroom:
            onDestination(.classroom, nil)
        case .browseCourses:
            onCourses()
        case .followUp(let id):
            guard let candidate = followUpCandidate, candidate.id == id else { return }
            if weeklyPapers.startFollowUp(candidate, model: model, ai: ai, journal: journal) {
                toast.show("开始生成卡点练习")
            } else if let issue = weeklyPapers.issue {
                toast.show(issue, icon: "exclamationmark.triangle")
            }
        }
    }

    private var followUpCandidate: PracticeFollowUpCandidate? {
        _ = assessmentRevision
        return weeklyPapers.followUpCandidate(assessments: ai.assessments.archive, now: now)
    }

    @MainActor private var dashboard: HomeDashboard {
        HomeDashboard(review: reviewSummary, reading: readingSummary, sessionCurrent: practice.session?.current, model: model, reader: reader)
    }

    @MainActor private var actions: HomeActions {
        HomeActions(
            onContinue: continueLearning,
            onReview: { id in
                visibility.lastActivity = .review
                onReview(id)
            },
            onCourses: onCourses,
            onDestination: { destination in
                if destination == .englishContinue { visibility.lastActivity = .vocabulary }
                onDestination(destination, destination == .assistant ? dashboard.context(model: model, reader: reader) : nil)
            },
            onChapter: { chapter = $0 }
        )
    }

    @MainActor private func continueLearning() {
        visibility.lastActivity = .reading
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
                if let issue = journal.issue { Text(issue).foregroundStyle(AppTheme.dangerText) }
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
