import SwiftUI
import UIKit
import LearningCore
import AICore
import PracticeCore

private struct CitationReturn: Equatable {
    let courseID: String
    let title: String
}

@main
struct LearningReaderApp: App {
    @StateObject private var model = ZhixuStudyServices.model
    @StateObject private var ai = ZhixuStudyServices.ai
    @StateObject private var toast = ToastCenter()
    @StateObject private var personalSync = PersonalSyncCoordinator()
    @StateObject private var journal = ZhixuStudyServices.journal
    @StateObject private var classroom = ClassroomWorkspace()
    @StateObject private var focus = FocusStore()
    @StateObject private var todos = LearningTodoStore()
    @StateObject private var focusAmbience = FocusAmbience()
    @Environment(\.scenePhase) private var appPhase
    @AppStorage(FocusAmbienceSound.soundKey) private var focusSound = FocusAmbienceSound.none.rawValue
    @AppStorage(FocusAmbienceSound.volumeKey) private var focusVolume = 0.35
    @AppStorage("appearance") private var appearance = AppearancePreference.system
    @AppStorage(BetaConsent.storageKey) private var acceptedBetaRevision = ""
    @AppStorage(LearnerProfileSetup.completionKey) private var profileOnboarded = false

    init() {
        if BetaConsent.isAccepted() { _ = ZhixuStudyServices.ai }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-openCETLibrary") {
            try? DebugCETCourse.prepare()
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if acceptedBetaRevision != BetaConsent.revision {
                    BetaConsentView { acceptedBetaRevision = BetaConsent.revision }
                } else if !profileOnboarded && !ai.learningMemory.hasProfile {
                    LearnerProfileOnboardingView(isFirstRun: true) { profileOnboarded = true }
                        .environmentObject(ai)
                } else {
                    LearningView(model: model, journal: journal, classroom: classroom)
                        .environmentObject(ai)
                        .environmentObject(ai.study)
                        .environmentObject(ai.practice)
                        .environmentObject(ai.annotations)
                        .environmentObject(toast)
                        .environmentObject(personalSync)
                        .environmentObject(journal)
                        .environmentObject(focus)
                        .environmentObject(todos)
                }
            }
            .frame(minWidth: 320, minHeight: 420)
            .preferredColorScheme(appearance.scheme)
        }
        .onChange(of: appPhase) { _, phase in
            if phase == .background { focus.enterBackground() }
            updateFocusAmbience()
            updateFocusIdleTimer()
        }
        .onChange(of: focus.active?.runningSince, initial: true) {
            updateFocusAmbience()
            updateFocusIdleTimer()
        }
        .onChange(of: focusSound) { updateFocusAmbience() }
        .onChange(of: focusVolume) { _, volume in focusAmbience.volume = volume }
        .backgroundTask(.appRefresh(WeeklyPracticeWorkspace.refreshID)) {
            guard BetaConsent.isAccepted() else { return }
            await ai.weeklyPapers.background(model: model, ai: ai, journal: journal)
        }
        .backgroundTask(.appRefresh(PersonalSyncCoordinator.refreshID)) {
            guard BetaConsent.isAccepted() else { return }
            await personalSync.sync(model: model, ai: ai, journal: journal, classroom: classroom, automatic: true, background: true)
        }
    }

    private func updateFocusAmbience() {
        let sound = FocusAmbienceSound(rawValue: focusSound) ?? .none
        if !BetaConsent.isAccepted() || focus.active?.runningSince == nil || appPhase == .background || sound == .none {
            focusAmbience.stop()
        } else if appPhase == .active, focusAmbience.sound != sound {
            focusAmbience.start(sound, volume: focusVolume)
        }
    }

    private func updateFocusIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = appPhase == .active && focus.active?.runningSince != nil
    }
}

struct LearningView: View {
    @ObservedObject var model: ReaderModel
    @StateObject private var reader = ReaderController()
    @ObservedObject var journal: LearningJournal
    @ObservedObject var classroom: ClassroomWorkspace
    @StateObject private var catalogVisibility=CatalogVisibilityStore()
    @StateObject private var pins = CoursePinnedStore()
    @StateObject private var webWorkspace=WebWorkspaceModel()
    @StateObject private var pdfLibrary=LocalPDFLibrary()
    @StateObject private var handwrittenNotes=HandwrittenNoteStore()
    @StateObject private var agentNotes=AgentNoteStore.shared
    @EnvironmentObject private var toast:ToastCenter
    @State private var classrooms=false
    @State private var tab=LearningTab.home
    @State private var selectedNoteID:UUID?
    @State private var pendingAgentCommand=""
    @State private var pendingAgentNoteID:UUID?
    @State private var urlCreateDates:[Date]=[]
    @State private var urlDeleteDates:[Date]=[]
    @State private var reviewID:UUID?
    @State private var showsSyncFailure = false
    @State private var notifiedRelayResults: Set<UUID> = []
    @State private var chapterSource:LearningLocation?
    @AppStorage("readerFontScale") private var readerFontScale=1.0
    @AppStorage("readerLineHeight") private var readerLineHeight=1.8
    @AppStorage("readerWidth") private var readerWidth=46.0
    @AppStorage("showQuestionTools") private var showQuestionTools=false
    @AppStorage("glossaryMode") private var glossaryMode="once"
    @StateObject private var interaction = AIInteraction()
    @StateObject private var assistantTasks = AssistantBackgroundTasks.shared
    @StateObject private var agentSessions = AgentConversationStore.shared
    @EnvironmentObject private var focus: FocusStore
    @State private var showsFocus = false
    @EnvironmentObject private var ai: AIWorkspace
    @EnvironmentObject private var personalSync: PersonalSyncCoordinator
    @Environment(\.scenePhase) private var scenePhase
    @State private var courses = false
    @State private var englishCatalog: (snapshot: String, papers: [String: EnglishPaper], reviews: [String: EnglishQuizReview])?
    @AppStorage("selectedEnglishCourse") private var selectedEnglishCourse = ""
    @State private var englishPresentation: EnglishPaperPresentation?
    @State private var vocabularyPresentation: VocabularyPresentation?
    @State private var courseLibraryAfterVocabulary: EnglishPaperPresentation?
    private enum VocabularyPresentation: String, Identifiable {
        case home, session
        var id: Self { self }
    }
    @State private var seenSharedQuizzes: Set<UUID> = []
    @State private var settings = false
    @State private var debugTranslation: EnglishReadingTranslation.Material?
    @State private var debugListening: DebugEnglishListening?
    @State private var debugCETCourse: CourseSource? = nil
    private struct DebugEnglishListening: Identifiable {
        let id = UUID()
        let attemptID: UUID
    }
    @State private var weeklyPaperAfterSettings: WeeklyPracticeRun?
    @State private var pendingTodoLink: LearningTodoLink?
    @State private var personalAnnotation:CourseAnnotation?
    @State private var annotationLibrary=false
    @State private var markChoices:[String]=[]
    @State private var chooseMark=false
    @State private var toolbox=false
    @StateObject private var toolboxPresenter=ToolboxPresenter()
    @State private var glossaryPresentation:GlossaryPresentation?
    @State private var readerVocabularyPresentation:TermVocabularyPresentation?
    @State private var glossaryCatalog:CourseGlossaryCatalog?
    @State private var vocabularyCatalog:CourseVocabularyCatalog?
    @State private var practiceLibrary=false
    @State private var annotationRecord:StudyRecord?
    @State private var exportPaper=false
    @State private var reference:ReferenceStudy?
    @State private var assessment:QuestionAssessmentReference?
    @State private var integralVerification:IntegralQuestionContext?
    @State private var questionOperations: StudyQuestion?
    @State private var assistantResult: AssistantTaskDestination?
    @State private var weeklyPaper:WeeklyPracticeRun?
    @State private var assistantPanel=false
    @State private var assistantHub=false
    @State private var assistantTab:AssistantTab = .ask
    @State private var citationReturn: CitationReturn?
    @State private var homeAIContext:HomeAIContext?
    @State private var globalSearch=false
    @State private var localMaterials = false
    @State private var homeTools = false
    @State private var homeToolSelection: HomeDestination?
    @State private var syncAfterCourses = false
    @State private var openCourseAfterLibrary: String?
    @State private var toolboxSnapshot: String?
    @State private var showReadingHistory = false
    @State private var historyAfterRecords = false
    @State private var selectedPDF:LocalPDF?
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var studyPresented=false
    @State private var assistantAfterRecords = false
    @State private var choiceSourceAfterRecords: StudySource?
    @State private var choiceReviewRequest:ChoiceReviewRequest?
    @State private var embedFullscreen=false
    private var pageBackground:Color {AppTheme.pageBackground}
    var body:some View {
        AnyView(
            lifecycleContent
            .onChange(of: model.snapshot?.id, initial: true) { _, id in
                #if DEBUG
                guard id != nil, ProcessInfo.processInfo.arguments.contains("-openCETLibrary"),
                      debugCETCourse == nil else { return }
                debugCETCourse = try? DebugCETCourse.make()
                #endif
            }
            .fullScreenCover(item: $debugCETCourse) { source in
                CETPaperLibraryView(source: source)
                    .environmentObject(model)
                    .environmentObject(toast)
            }
            .onChange(of: assistantTasks.notificationDestination, initial: true) {
                guard let destination = assistantTasks.notificationDestination, !assistantTasks.hasResultHost else { return }
                openAssistantTask(destination)
                assistantTasks.notificationDestination = nil
            }
            .onOpenURL { handleURL($0) }
            .onReceive(NotificationCenter.default.publisher(for: ZhixuIntentBridge.commandNotification)) { notification in
                guard let command = notification.object as? String else { return }
                UserDefaults.standard.removeObject(forKey: ZhixuIntentBridge.commandKey)
                openAgent(command: command)
            }
            .onReceive(NotificationCenter.default.publisher(for: ZhixuIntentBridge.routeNotification)) { _ in
                handlePendingBridgeRoute()
            }
            .task {
                if let command = UserDefaults.standard.string(forKey: ZhixuIntentBridge.commandKey), !command.isEmpty {
                    UserDefaults.standard.removeObject(forKey: ZhixuIntentBridge.commandKey)
                    openAgent(command: command)
                }
                handlePendingBridgeRoute()
            }
            .fullScreenCover(isPresented: $showsFocus) { FocusSessionView() }
            .confirmationDialog("AI 复盘这套选择题？",
                                isPresented: Binding(get: { choiceReviewRequest != nil },
                                                     set: { if !$0 { choiceReviewRequest = nil } }),
                                titleVisibility: .visible) {
                Button("开始复盘") { startChoiceReview() }
                Button("稍后", role: .cancel) { choiceReviewRequest = nil }
            } message: {
                if let request = choiceReviewRequest {
                    Text("共 \(request.total) 题，错 \(request.wrong.count) 题。AI 会讲解考点、分析错题，并出两道变式题。")
                }
            }
        )
    }
    private var floatingAssistantShowsTasks: Bool {
        let preference = UserDefaults.standard.object(forKey: AssistantFloatingEntry.preference) as? Bool ?? true
        return preference && studyPresented && !assistantPanel && !assistantHub
            && reader.state?.immersive != true && !embedFullscreen
    }
    private var mainContent: AnyView {
        AnyView(
        ZStack {
            pageBackground.ignoresSafeArea()
            assistantHost
            QuestionToolboxHost(presenter:toolboxPresenter,snapshot:{model.snapshot},courseID:{model.selected?.id},onOpen:open,onDismiss:{reader.refreshViewport()})
        }
        .overlay {
            if studyPresented && !assistantPanel && !assistantHub && reader.state?.immersive != true && !embedFullscreen {
                AssistantFloatingEntry { openAssistant($0) }
            }
        }
        .environment(\.toolboxContext,model.snapshot.flatMap{snapshot in model.selected.map{source in ToolboxContext(snapshot:snapshot,courseID:source.id,open:{target in reference=nil;open(target)})}})
        .environmentObject(classroom)
        .environmentObject(model)
        .environmentObject(pins)
        .task(id:model.snapshot?.id){
            if let snapshot=model.snapshot {
                do {
                    let (papers, reviews) = try await BackgroundWork.run {
                        (try EnglishPaper.catalog(in: snapshot.course), try EnglishQuizReview.catalog(in: snapshot.course))
                    }
                    try Task.checkCancellation()
                    englishCatalog = (snapshot.id, papers, reviews)
                } catch is CancellationError {
                    return
                } catch { model.issue = error.localizedDescription }
                CatalogIndexCache.shared.prewarm(snapshot)
                if let source=model.selected {
                    do {
                        let file = try snapshot.resource(path: "/reader/document-paths.json")
                        let aliases = try JSONDecoder().decode([String: [String: String]].self, from: Data(contentsOf: file))
                        try pins.applyAliases(aliases, courseID: source.id)
                    } catch { toast.show("无法更新置顶文件路径：" + error.localizedDescription) }
                    await ai.practice.refreshToolbox(snapshot:snapshot,courseID:source.id)
                    if !Task.isCancelled, ToolboxCatalogCache.shared.value(for: snapshot)?.cards.isEmpty == false {
                        toolboxSnapshot = snapshot.id
                    }
                }
            }
        }
        .tint(AppTheme.primaryFill)
        .modifier(AIHost(interaction: interaction, onOpenSource: { source in openAISource(source) }))
        .onChange(of:showQuestionTools){_,_ in reader.applyAppearance()}
        .onChange(of:handwrittenNotes.issue){_,value in if let value{toast.show(value)}}
        .onChange(of:agentNotes.issue){_,value in if let value{toast.show(value)}}
        .onChange(of: personalSync.lastConflictReport) { _, report in
            guard let report, !report.conflicts.isEmpty else { return }
            toast.show("已同步，处理 \(report.conflicts.count) 项冲突；另一版本已备份", icon: "arrow.triangle.branch")
        }
        .modifier(WebWorkspaceHost(model: webWorkspace, enabled: !localMaterials))
        .onChange(of:currentLocation){_,_ in
            if let location=currentLocation {
                journal.record(location)
                if studyPresented && reviewID == nil {
                    UserDefaults.standard.set(HomeResumePreference.reading.rawValue, forKey: HomeVisibility.lastActivityKey)
                }
            }
        }
        )
    }
    private var englishPapers: [String: EnglishPaper] {
        guard let englishCatalog, englishCatalog.snapshot == model.snapshot?.id else { return [:] }
        return englishCatalog.papers
    }
    private var activeEnglishPaper: EnglishPaper? {
        guard reader.loadedSourceID == model.selected?.id, let path = reader.state?.path else { return nil }
        return englishPapers[path]
    }
    private var englishReviews: [String: EnglishQuizReview] {
        guard let englishCatalog, englishCatalog.snapshot == model.snapshot?.id else { return [:] }
        return englishCatalog.reviews
    }
    private var activeEnglishReview: EnglishQuizReview? {
        guard reader.loadedSourceID == model.selected?.id, let path = reader.state?.path else { return nil }
        return englishReviews[path]
    }
    private var classroomInboxContext: ClassroomInbox.Context? {
        guard scenePhase == .active else { return nil }
        return .init(courses: model.library.sources.map(ClassroomInboxCourse.init), selected: model.selected?.id)
    }

    private var lifecycleContent: AnyView {
        AnyView(
        mainContent
        .background {
            ScheduledActionClock(date: scenePhase == .active ? ai.weeklyPapers.nextScheduled : nil, onDue: checkScheduledPaper)
            ScheduledActionClock(date: scenePhase == .active ? personalSync.nextScheduled : nil) {
                await personalSync.sync(model: model, ai: ai, journal: journal, classroom: classroom, automatic: true)
            }
        }
        .task(id: classroomInboxContext) {
            if let context = classroomInboxContext {
                await classroom.refreshInbox(courses: context.courses, selected: context.selected)
                await openSharedQuiz()
            }
        }
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else { return }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-openAssistantHub") {
                assistantTab = .ask
                assistantHub = true
            }
            if ProcessInfo.processInfo.arguments.contains("-openToolsPanel") {
                assistantPanel = true
            }
            if ProcessInfo.processInfo.arguments.contains("-openTranslation") {
                debugTranslation = .init(title: "Reading",
                    source: "The team also distinguished between tests performed during development and tests reserved for final evaluation.\n\nThis separation was intended to prevent repeated adjustments from gradually turning the evaluation into another optimisation target.")
            }
            if ProcessInfo.processInfo.arguments.contains("-openEnglishListening"),
               let markdown = try? EnglishPaperCETTemplate.text(.cet4),
               let paper = try? EnglishPaper.readForImport(markdown: markdown) {
                if let audio = DebugListeningAudio.make() {
                    for entry in paper.audioClips {
                        _ = try? EnglishAudioLibrary.shared.importAudio(from: audio, paperID: paper.id, clipID: entry.clip.id)
                    }
                    try? FileManager.default.removeItem(at: audio)
                }
                if let attemptID = try? EnglishPaperWorkspace.shared.open(paper, courseKey: "debug-listening", mode: .debug) {
                    debugListening = .init(attemptID: attemptID)
                }
            }
            #endif
            await AssistantRelayClient.shared.poll()
            let prepared = AssistantRelayClient.shared.unreadResults.filter { $0.artifacts?["paper"] != nil }
            if let result = prepared.first(where: { !notifiedRelayResults.contains($0.taskID) }) {
                notifiedRelayResults.formUnion(prepared.map(\.taskID))
                toast.show("Mac 已准备好\(result.title.map { "「\($0)」" } ?? "一份真题")，到真题库确认",
                           icon: "desktopcomputer")
            }
            await personalSync.sync(model: model, ai: ai, journal: journal, classroom: classroom, automatic: true)
            await ai.consolidateLearningMemory()
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                await AssistantRelayClient.shared.poll()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .background else { return }
            Task { await personalSync.syncICloudOnLeave(model: model, ai: ai, journal: journal, classroom: classroom) }
        }
        .onChange(of: model.selected.map { pins.keys(for: $0.id) }) { _, keys in
            if reader.loadedSourceID == model.selected?.id { reader.refreshPinnedKeys(keys ?? []) }
        }
        .onReceive(ai.assessments.$archive) { _ in reader.refreshAssessmentStates() }
        .onChange(of:assistantPanel){_,open in
            if !open {clearAssistantContext()}
        }
        .onChange(of:assistantHub){_,open in
            if !open {clearAssistantContext()}
            updateAssistantVisibility()
        }
        .onChange(of: assistantPanel, initial: true) { updateAssistantVisibility() }
        .onChange(of: assistantHub, initial: true) { updateAssistantVisibility() }
        .onChange(of: assistantTab) { updateAssistantVisibility() }
        .onChange(of: ai.homeConversation?.id) { updateAssistantVisibility() }
        .onChange(of: agentSessions.selectedID) { updateAssistantVisibility() }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                updateAssistantVisibility()
                AssistantBackgroundTasks.shared.resumeAfterForeground()
                checkScheduledPaper()
            }
            else { ai.flushHomeConversation(); ai.flushTaskConversations() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            if scenePhase == .active { checkScheduledPaper() }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name(WeeklyPracticeWorkspace.reminderID))) { notification in
            tab = .home
            checkScheduledPaper()
            if let id = notification.object as? UUID,
               let result = ai.weeklyPapers.runs.first(where: { $0.taskID == id }),
               result.state == .ready {
                openScheduledResult(result)
            }
        }
        )
    }
    private func checkScheduledPaper() {
        ai.weeklyPapers.check(model: model, ai: ai, journal: journal, automatic: true)
        ai.weeklyPapers.scheduleRefresh()
    }

    private func openScheduledResult(_ run: WeeklyPracticeRun) {
        if run.kind.isEnglish {
            do {
                let draft = try AssistantResultStore.shared.load(GeneratedEnglishPaper.self, id: run.id)
                englishPresentation = .init(paper: try EnglishPaperGeneration.validated(draft.markdown),
                                            courseID: run.courseID, courseKey: draft.courseKey)
            } catch { model.issue = "无法打开这次生成的英语内容：" + error.localizedDescription }
        } else {
            weeklyPaper = run
        }
    }
    private func openTodoLink(_ link: LearningTodoLink) {
        switch link.kind {
        case .document:
            if let location = link.location { openLocation(location) }
        case .paper:
            guard let id = link.runID,
                  let run = ai.weeklyPapers.runs.first(where: { $0.id == id && $0.state == .ready && !$0.visibleQuestions.isEmpty }) else {
                toast.show("关联的试卷已不存在，可在清单里取消关联", icon: "exclamationmark.triangle")
                return
            }
            openScheduledResult(run)
        }
    }
    private var hasInAppFocusDock: Bool {
        focus.active?.mode == .inApp || focus.latestResult?.mode == .inApp
    }
    private var showsHomeFocusDock: Bool {
        hasInAppFocusDock && tab == .home && !studyPresented && !assistantHub && !showsFocus
    }
    private var rootTabView: AnyView {
        AnyView(
            TabView(selection:$tab) {
                homeTab
                    .tag(LearningTab.home)
                    .tabItem { Label(LearningTab.home.title, systemImage: LearningTab.home.symbol) }
                catalogTab
                    .tag(LearningTab.catalog)
                    .tabItem { Label(LearningTab.catalog.title, systemImage: LearningTab.catalog.symbol) }
            }
            .modifier(FocusTabAccessory(isEnabled: showsHomeFocusDock, onOpen: { showsFocus = true }))
        )
    }
    private var rootView: AnyView {
        if sizeClass == .regular {
            return AnyView(
                NavigationSplitView {
                    courseSidebar
                } detail: {
                    iPadDetail
                }
            )
        } else {
            return AnyView(rootTabView)
        }
    }
    private var iPadDetail: AnyView {
        AnyView(
            Group {
                if let noteID=selectedNoteID {
                    NavigationStack {
                        HandwrittenNoteEditor(noteID:noteID,store:handwrittenNotes,onClose:{selectedNoteID=nil},onDelete:{selectedNoteID=nil})
                            .id(noteID)
                    }
                } else {
                    homeTab
                        .safeAreaInset(edge: .bottom, spacing: 8) {
                            if hasInAppFocusDock && !studyPresented && !assistantHub && !showsFocus {
                                FocusDock { showsFocus = true }
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 2)
                                    .zhixuGlassBar()
                                    .frame(maxWidth: 380)
                                    .padding(.horizontal, 16)
                                    .padding(.bottom, 4)
                                    .background(AppTheme.homeBackground.ignoresSafeArea())
                            }
                        }
                }
            }
        )
    }
    private var homeTab: AnyView {
        AnyView(
            NavigationStack {
                LearningHomeView(model: model, reader: reader, journal: journal, weeklyPapers: ai.weeklyPapers,
                                 classroomDraftCount: classroom.lessons.reduce(0) { $0 + $1.drafts.filter { !$0.confirmed }.count },
                                 onFocus: { showsFocus = true },

                                 onContinue: { openStudy() }, onReview: startReview, onOpen: openLocation,
                                 onSettings: { settings = true }, onCourses: { courses = true },
                                 onSearch: { globalSearch = true }, onDestination: openHomeDestination,
                                 onAssistantTask: openAssistantTask, onOpenWeeklyPaper: openScheduledResult,
                                 onRetryWeeklyPaper: { run in
                                     ai.weeklyPapers.check(model: model, ai: ai, journal: journal, automatic: false, retry: run)
                                 })
                    .navigationDestination(isPresented:homeStudyBinding) {
                        StudyScreenLazy(presented:homeStudyBinding,content:{AnyView(studyScreen)})
                    }
            }
        )
    }
    private var catalogTab: AnyView {
        AnyView(
            NavigationStack {
                courseSidebar
                    .navigationDestination(isPresented:catalogStudyBinding) {
                        StudyScreenLazy(presented:catalogStudyBinding,content:{AnyView(studyScreen)})
                    }
            }
        )
    }
    private var homeStudyBinding:Binding<Bool> {
        Binding(get:{tab == .home && studyPresented},set:{studyPresented=$0})
    }
    private var catalogStudyBinding:Binding<Bool> {
        Binding(get:{tab == .catalog && studyPresented},set:{studyPresented=$0})
    }
    private var studyScreen: AnyView {
        AnyView(
        ZStack {
            Color(uiColor:.systemBackground).ignoresSafeArea()
            readerContent.opacity(reviewID==nil ? 1:0).allowsHitTesting(reviewID==nil).accessibilityHidden(reviewID != nil)
            if let reviewID {
                PracticeDetailView(id:reviewID)
                    .toolbar { ToolbarItem(placement:.topBarLeading){Button("回到正文"){self.reviewID=nil}.foregroundStyle(.primary)} }
            }
        }
        .toolbar(.hidden, for:.tabBar)
        .toolbar(reader.state?.immersive == true || embedFullscreen ? .hidden : .visible, for: .navigationBar)
        .statusBarHidden(reader.state?.immersive == true)
        .persistentSystemOverlays(reader.state?.immersive == true ? .hidden : .automatic)
        .onDisappear { embedFullscreen = false }
        )
    }
    private var courseSidebar: AnyView {
        if let snapshot=model.snapshot {
            return AnyView(
                CourseCatalogView(snapshot: snapshot, courseID: model.selected?.id ?? "",
                                  courseKey: model.selected?.learningKey ?? "", reader: reader,
                                  classroom: classroom,
                                  visibility: catalogVisibility, notes: handwrittenNotes, onOpen: open,
                                  showsNotes: sizeClass == .regular, selectedNoteID: selectedNoteID,
                                  onCreateNote: createNote, onOpenNote: openNote, onDeleteNote: deleteNote,
                                  refreshing: model.syncing,
                                  onRefresh: { await model.refreshSelected() },
                                  onSettings: { settings = true },
                                  onOpenSource: { source in openAISource(source) },
                                  onOpenWeeklyPaper: openScheduledResult,
                                  onReview: startReview,
                                  onOpenClassroom: { classrooms = true },
                                  onOpenHomeChat: { id in
                                      do {
                                          try ai.selectHomeConversation(id)
                                          openAssistant(.ask)
                                      } catch {
                                          toast.show("无法打开这段 AI 讨论：" + error.localizedDescription)
                                      }
                                  }).id(snapshot.id)
            )
        } else {
            return AnyView(
                CourseCatalogEmptyView(notes: handwrittenNotes, onCourses: { courses = true }, showsNotes: sizeClass == .regular,
                                       selectedNoteID: selectedNoteID, onCreateNote: createNote, onOpenNote: openNote,
                                       onDeleteNote: deleteNote)
            )
        }
    }
    @ViewBuilder private var readerMenu:some View {
        Section("学习") {
            if let path = reader.state?.path, let paper = englishPapers[path] {
                Button("打开英语作答", systemImage: "pencil.line") { englishPresentation = .init(paper: paper, courseID: model.selected?.id) }
            }
            Button("加入章节回顾",systemImage:"calendar.badge.plus"){chapterSource=currentLocation}.disabled(currentLocation==nil)
            if let location = currentLocation, location.kind == "exercise" {
                Button("重做本节选择题", systemImage: "arrow.counterclockwise") {
                    reader.send("redoChoices", payload: ["path": location.path])
                    toast.show("已重新开始本节选择题，历史记录已保留")
                }
            }
            Button("课程术语库",systemImage:"text.book.closed"){openGlossary()}.disabled(glossaryCatalog == nil)
            Button("对应笔记或练习", systemImage: "arrow.left.arrow.right") { reader.send("counterpart") }.disabled(reader.state?.counterpart.isEmpty != false)
            Button("导出试卷 PDF",systemImage:"printer") {exportPaper=true}
                .disabled(reader.state?.documentKind != "exercise" || reader.state?.hasDocument != true || activeEnglishPaper != nil || activeEnglishReview != nil)
        }
        Section {
            if let course = model.selected, reader.loadedSourceID == course.id, let location = currentLocation {
                let key = location.kind + ":" + location.path
                Button(pins.keys(for: course.id).contains(key) ? "取消置顶" : "置顶本页", systemImage: "pin") {
                    togglePin(course.id, key: key)
                }
            }
            Button(reader.state?.previews == true ? "关闭三维预览" : "开启三维预览", systemImage: "cube") { reader.send("previews") }
        }
        Section("专注") {
            Button(reader.state?.immersive == true ? "退出专注阅读" : "专注阅读", systemImage: "moon.stars") { toggleReaderFocus() }
            if reader.state?.immersive == true {
                Button(reader.state?.focusParagraph == true ? "关闭段落聚焦" : "开启段落聚焦", systemImage: "text.alignleft") {
                    reader.send("focusParagraph")
                }
            }
        }
    }

    private func toggleReaderFocus() {
        if reader.state?.immersive != true, focus.active == nil {
            focus.start(kind: .reading, title: reader.state?.title ?? "阅读", plannedMinutes: 25, mode: .inApp)
        }
        reader.send("immersive")
    }

    private var readerContent:some View {
        Group {
            if let snapshot = model.snapshot, let source = model.selected {
                ReaderSurface(snapshot: snapshot, sourceID: source.id, legacy: model.legacyReadingState, legacyState: model.legacyState, controller: reader, onError: { model.issue = $0 }).ignoresSafeArea(edges: [.top, .bottom]).id(source.id + snapshot.id)
                    .opacity(activeEnglishPaper == nil && activeEnglishReview == nil ? 1 : 0)
                    .allowsHitTesting(activeEnglishPaper == nil && activeEnglishReview == nil)
                    .accessibilityHidden(activeEnglishPaper != nil || activeEnglishReview != nil)
                    .overlay {
                        if let paper = activeEnglishPaper {
                            ContentUnavailableView {
                                Label(paper.title, systemImage: "doc.text")
                            } actions: {
                                Button("打开英语作答") { englishPresentation = .init(paper: paper, courseID: model.selected?.id) }
                                    .buttonStyle(CompactPrimaryButtonStyle())
                            }
                        } else if let review = activeEnglishReview, let path = reader.state?.path {
                            ContentUnavailableView {
                                Label(review.title, systemImage: "text.book.closed")
                            } actions: {
                                Button("打开课文复习") { englishPresentation = .init(courseID: source.id, quizReviewPath: path) }
                                    .buttonStyle(CompactPrimaryButtonStyle())
                            }
                        } else if !reader.ready {
                            ReaderLoadingOverlay(title: source.title, onRetry: reader.reload)
                        }
                    }
            } else {
                VStack(spacing: 20) {
                    Image(systemName: "book.pages").font(.system(size: 48)).foregroundStyle(.tint)
                    Text(model.selected?.title ?? "知序").font(.title)
                    Text(model.status).font(.callout).foregroundStyle(.secondary)
                    Button("添加或切换课程") { courses = true }.buttonStyle(CompactPrimaryButtonStyle())
                    Button("设置") { settings = true }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(reader.state?.title ?? model.selected?.title ?? "知序")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if reviewID==nil {
                if reader.state?.canBack == true {
                    ToolbarItem(placement:.topBarLeading) {
                        Button { reader.send("back") } label: { Image(systemName:"arrow.uturn.backward") }
                            .foregroundStyle(.primary)
                            .accessibilityLabel("返回原文")
                    }
                }
                if citationReturn != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            citationReturn = nil
                            assistantTab = .ask
                            assistantHub = true
                        } label: {
                            Label("返回 AI 回答", systemImage: "text.bubble")
                        }
                        .accessibilityLabel("返回刚才的 AI 回答")
                    }
                }
                if model.lastSyncFailure != nil {
                    ToolbarItem(placement:.topBarTrailing) {
                        Button { showsSyncFailure = true } label: {
                            Image(systemName:"exclamationmark.icloud").foregroundStyle(AppTheme.warningText)
                        }
                        .accessibilityLabel("课程同步失败")
                    }
                }
                ToolbarItem(placement:.topBarTrailing) {
                    Button { openAssistant(.tools) } label: {
                        Image(systemName:"sidebar.right")
                            .foregroundStyle(.primary)
                            .overlay(alignment: .topTrailing) {
                                if assistantTasks.activities.contains(where: { !$0.seen && !$0.state.isActive && $0.state != .cancelled })
                                    || (!floatingAssistantShowsTasks && assistantTasks.activities.contains(where: { $0.state.isActive })) {
                                    Circle().fill(AppTheme.accentText).frame(width: 6, height: 6).offset(x: 3, y: -2)
                                }
                            }
                    }
                        .accessibilityLabel("右侧助手面板")
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu { readerMenu } label: {
                        Image(systemName: "ellipsis")
                            .appMenuIcon()
                            .foregroundStyle(.primary)
                    }.help("阅读与同步设置")
                        .accessibilityLabel("更多")
                }
            }
        }
        .alert("课程同步未完成", isPresented: $showsSyncFailure) {
            Button("重试") { model.sync(automatic: false, presentsProgress: true) }
            Button("稍后", role: .cancel) {}
        } message: {
            Text((model.lastSyncFailure ?? "") + (model.snapshot == nil ? "" : "\n\n你仍可以阅读已下载的内容。"))
        }
    }
    private var studyPresentations: AnyView {
        AnyView(
        rootView
            .fullScreenCover(item:$reference){ReferenceStudyView(study:$0).environment(\.courseGlossary,courseGlossary)}
            .fullScreenCover(item:$debugTranslation){EnglishReadingTranslation(material:$0)}
            #if DEBUG
            .fullScreenCover(item: $debugListening) { item in
                NavigationStack {
                    EnglishPaperView(workspace: .shared, attemptID: item.attemptID, initialQuestionID: nil)
                }
            }
            #endif
            .sheet(item:$integralVerification){IntegralVerificationView(context:$0)}
            .modifier(AssistantTaskPresentation(selection: $assistantResult))
            .fullScreenCover(item: $englishPresentation) { presentation in
                EnglishPaperLibraryView(presentation: presentation, onStartVocabulary: startVocabularyFromPaper)
            }
            .fullScreenCover(item: $vocabularyPresentation, onDismiss: {
                if let next = courseLibraryAfterVocabulary {
                    courseLibraryAfterVocabulary = nil
                    englishPresentation = next
                }
            }) { presentation in
                switch presentation {
                case .home:
                    EnglishVocabularyHome { courseID, data in
                        courseLibraryAfterVocabulary = .init(courseID: courseID, incomingQuiz: data.map { .init(data: $0) }, openReviews: true)
                        vocabularyPresentation = nil
                    }
                case .session:
                    EnglishVocabularySession()
                }
            }
            .confirmationDialog("题目操作", isPresented: Binding(
                get: { questionOperations != nil }, set: { if !$0 { questionOperations = nil } }
            ), presenting: questionOperations) { question in
                QuestionCopyAction(question: question.request)
                Button("核验不定积分", systemImage: QuestionActionIcon.verify.symbol) { integralVerification = IntegralQuestionContext(question) }
            }
            .sheet(item:$assessment){QuestionAssessmentView(reference:$0,workspace:ai.assessments)}
            .fullScreenCover(item:$weeklyPaper){ paper in
                WeeklyPracticePaperView(run:paper,assessments:ai.assessments,onOpenSource:{source in
                    weeklyPaper=nil
                    guard let course=model.library.sources.first(where:{$0.learningKey==source.courseKey || $0.id==source.courseID}),
                          let kind=DocumentKind(rawValue:source.kind) else {
                        model.issue="原课程已移除，试卷仍可离线阅读。"
                        return
                    }
                    Task {
                        if model.selected?.id != course.id { await model.select(course) }
                        guard model.selected?.id==course.id,
                              let document=model.snapshot?.course.documents.first(where:{$0.kind==kind && $0.path==source.path}) else {
                            model.issue="原题来源已移动，试卷仍可离线阅读。"
                            return
                        }
                        let unchanged = StudySource.hash(document.source) == source.fingerprint
                        openTarget(.init(kind:kind,path:source.path,anchor:unchanged && source.kind == "exercise" ? source.anchor : ""),courseID:course.id)
                        openStudy()
                        if !unchanged {toast.show("原文已更新，已打开来源文件")}
                    }
                })
            }
            .sheet(item:$glossaryPresentation){presentation in
                NativeGlossaryView(presentation:presentation,onOpen:open)
                    .presentationDetents([.medium,.large])
                    .presentationDragIndicator(.visible)
                    .presentationBackgroundInteraction(.enabled(upThrough:.medium))
            }
            .sheet(item:$readerVocabularyPresentation){presentation in
                NativeVocabularyView(presentation:presentation)
                    .presentationDetents([.medium,.large])
                    .presentationDragIndicator(.visible)
                    .presentationBackgroundInteraction(.enabled(upThrough:.medium))
            }
            .sheet(isPresented:$exportPaper){ExerciseExportView(reader:reader)}
            .sheet(item:$annotationRecord){record in NavigationStack{SavedStudyView(initial:record,onSource:{source in annotationRecord=nil;ai.study.onOpenSource?(source)})}}
            .sheet(isPresented: $practiceLibrary, onDismiss: {
                if assistantAfterRecords {
                    assistantAfterRecords = false
                    openAssistant(.ask)
                }
                if let source = choiceSourceAfterRecords {
                    choiceSourceAfterRecords = nil
                    ai.study.onOpenSource?(source)
                }
                if historyAfterRecords {
                    historyAfterRecords = false
                    openStudy()
                    showReadingHistory = true
                }
            }) {
                PracticeLibraryView(model: model, journal: journal, classroom: classroom, onReadingHistory: {
                    historyAfterRecords = true
                    practiceLibrary = false
                }, onChoiceBatch: startChoiceMistakeBatch, onChoiceSource: { source in
                    choiceSourceAfterRecords = source
                    practiceLibrary = false
                })
            }
            .sheet(isPresented: $showReadingHistory) {
                ReadingHistoryView(reader: reader, courseID: model.selected?.id)
            }
        )
    }
    private var personalPresentations: AnyView {
        AnyView(
        studyPresentations
            .sheet(item:$model.syncPresentation){progress in CourseSyncPopup(model:model,progress:progress,onRetry:{model.sync()})}
            .sheet(isPresented: $courses, onDismiss: {
                if syncAfterCourses {
                    syncAfterCourses = false
                    model.sync()
                }
                if let courseID = openCourseAfterLibrary {
                    openCourseAfterLibrary = nil
                    if model.selected?.id == courseID { openStudy() }
                }
            }) {
                CourseLibraryView(model: model,
                                  onOpenCourse: { source in openCourseAfterLibrary = source.id },
                                  onUpdate: { syncAfterCourses = true })
            }
            .sheet(isPresented:$toolbox){if let snapshot=model.snapshot,let source=model.selected{ToolboxView(snapshot:snapshot,courseID:source.id,onOpen:open)}}
            .sheet(item:$personalAnnotation){AnnotationEditor(item:$0)}
            .sheet(isPresented:$annotationLibrary){AnnotationLibraryView()}
            .confirmationDialog("选择笔记或讲解",isPresented:$chooseMark,titleVisibility:.visible){
                ForEach(markChoices,id:\.self){id in Button(ai.annotations.items.first(where:{$0.id.uuidString==id})?.quote ?? ai.study.records.first(where:{$0.id.uuidString==id})?.title ?? "查看记录"){openMark(id)}}
            }
        )
    }
    private var assistantHost: AnyView {
        AnyView(
        Group {
            if sizeClass == .regular {
                readerDetail.inspector(isPresented:$assistantPanel) {
                    assistantContents
                }
            } else {
                readerDetail.sheet(isPresented:$assistantPanel) {
                    assistantContents.presentationDetents([.large])
                }
            }
        }
        .fullScreenCover(isPresented:$assistantHub) {
            assistantHubContents
        }
        )
    }
    private var assistantContents: some View {
        ReaderToolsPanel(presented:$assistantPanel, snapshot:model.snapshot, reader:reader,
                         onOpen:open, onOpenHeading:openHeading)
    }
    private var assistantHubContents: some View {
        AssistantHubView(tab:$assistantTab, agentNotes:agentNotes,
                         aiContext: currentLocation.flatMap { HomeAIContext(snapshot: model.snapshot, location: $0) } ?? homeAIContext,
                         agentCommand:pendingAgentCommand, agentNoteID:pendingAgentNoteID,
                         onClose: { assistantHub=false },
                         onOpenCitation: { citation in openCitation(citation) })
    }
    private var readerDetail: AnyView {
        AnyView(
        personalPresentations
            .sheet(isPresented:$classrooms){ClassroomLibraryView(workspace:classroom,model:model,source:currentLocation)}
            .sheet(item:$chapterSource){source in ChapterReviewEditor(source:source,journal:journal,onRead:{openLocation(source)})}
            .sheet(isPresented: $settings, onDismiss: {
                if let todoLink = pendingTodoLink {
                    pendingTodoLink = nil
                    openTodoLink(todoLink)
                }
                if let paper = weeklyPaperAfterSettings {
                    weeklyPaperAfterSettings = nil
                    openScheduledResult(paper)
                }
            }) {
                AppSettingsView(model: model, journal: journal, classroom: classroom, onOpenWeeklyPaper: { paper in
                    weeklyPaperAfterSettings = paper
                    settings = false
                }, onOpenLink: { link in
                    pendingTodoLink = link
                    settings = false
                })
                .modifier(AssistantResultHost())
            }
            .sheet(isPresented: $localMaterials) { LocalMaterialsView(library: pdfLibrary, web: webWorkspace) }
            .sheet(isPresented: $homeTools, onDismiss: {
                if let selection = homeToolSelection {
                    homeToolSelection = nil
                    openHomeDestination(selection, context: nil)
                }
            }) {
                HomeToolsView(hasGlossary: glossaryCatalog != nil,
                              hasToolbox: model.snapshot.map { $0.course.manifest.toolboxRegistry != nil || toolboxSnapshot == $0.id } ?? false) {
                    homeToolSelection = $0
                    homeTools = false
                }
                .task(id: model.snapshot?.id) {
                    guard let snapshot = model.snapshot, toolboxSnapshot != snapshot.id else { return }
                    if let catalog = try? await ToolboxCatalogCache.shared.catalog(snapshot), !Task.isCancelled,
                       !catalog.cards.isEmpty {
                        toolboxSnapshot = snapshot.id
                    }
                }
            }
            .sheet(item:$selectedPDF) { file in PDFReaderView(title:file.name,url:pdfLibrary.fileURL(for:file),documentID:file.id) }
            .sheet(isPresented: $globalSearch) {
                GlobalSearchView(model:model,visibility:catalogVisibility,htmlDocuments:webWorkspace.documents,pdfFiles:pdfLibrary.files,onOpenDocument:{target in globalSearch=false;open(target)},onOpenStudy:{record in globalSearch=false;annotationRecord=ai.study.record(record.id)},onOpenAnnotation:{item in globalSearch=false;personalAnnotation=item},onOpenPractice:{id in globalSearch=false;startReview(id)},onOpenHTML:{document in globalSearch=false;webWorkspace.open(document)},onOpenPDF:{file in globalSearch=false;openPDF(file)})
            }
            .alert("知序", isPresented: Binding(get: { model.issue != nil }, set: { if !$0 { model.issue = nil } })) {
                Button("知道了") { model.issue = nil }
            } message: { Text(model.issue ?? "") }
            .task {
                reader.glossaryMode=glossaryMode
                AgentToolWorkspace.shared.connect(model:model,ai:ai,classroom:classroom,journal:journal,pdfs:pdfLibrary)
                ai.practice.onOpenQuestion=startReview
                ai.study.onOpenSource={source in
                    reference=nil;assistantPanel=false;assistantHub=false
                    Task {
                        guard let course=model.library.sources.first(where:{$0.id==source.courseID}),let kind=DocumentKind(rawValue:source.kind) else {model.issue="原课程已移除，保存的题目和讲解仍可离线阅读。";return}
                        if model.selected?.id != course.id {await model.select(course)}
                        var anchor=source.anchor
                        if let current=model.snapshot?.course.documents.first(where:{$0.kind==kind && $0.path==source.path}),!source.fingerprint.isEmpty,StudySource.hash(current.source) != source.fingerprint {
                            anchor="";model.issue="原文已更新，已打开当前文件；已保存的讲解保留原题快照。"
                        }
                        let target=ReaderDocumentTarget(kind:kind,path:source.path,anchor:anchor)
                        openTarget(target,courseID:course.id)
                        openStudy()
                    }
                }
                reader.onToolbox={path,number in toolboxPresenter.present(ToolboxQuestion(path:path,number:number))}
                reader.onLegacyPins = { courseID, keys in
                    guard model.selected?.id == courseID else { return }
                    do { try pins.importLegacy(keys, courseID: courseID) }
                    catch { toast.show("无法迁移置顶：" + error.localizedDescription) }
                    reader.refreshPinnedKeys(pins.keys(for: courseID))
                }
                reader.onPinToggle = { courseID, key in
                    guard model.selected?.id == courseID else { return }
                    togglePin(courseID, key: key)
                }
                reader.onAssessmentStates = { courseID, path, questions in
                    guard let course = model.selected, course.id == courseID else { return [:] }
                    return ai.assessments.states(courseID: courseID, courseKey: course.learningKey, path: path, questions: questions)
                }
                reader.onReference={items,document,selectedID,action in
                    guard let course=model.selected else {return}
                    var questions=items
                    for index in questions.indices {
                        questions[index].source?.courseID=course.id
                        questions[index].source?.courseKey=course.learningKey
                    }
                    if action == .comparison {
                        reference=ReferenceStudy(questions:questions,document:document,selectedID:selectedID)
                        return
                    }
                    guard var question=questions.first(where:{$0.id==selectedID}),let source=question.source else {return}
                    if let original=model.snapshot?.course.documents.first(where:{$0.path==source.path && $0.kind.rawValue==source.kind}) {
                        question.source?.fingerprint=StudySource.hash(original.source)
                    }
                    switch action {
                    case .assessment: assessment=question.assessmentReference
                    case .questionActions:
                        if IntegralQuestionContext(question).canVerify { questionOperations = question }
                        else {
                            UIPasteboard.general.string = question.request
                            toast.show("已复制题目", icon: QuestionActionIcon.copy.symbol)
                        }
                    case .comparison: break
                    }
                }
                ai.practice.onOpen={practiceLibrary=true}
                reader.onCheckpointMistake={ai.practice.captureCheckpoint($0,courseID:$1)}
                reader.onGlossary={ids in openGlossary(ids)}
                reader.onVocabulary={ids in openVocabulary(ids)}
                reader.onAnnotationStatus={ids in let next=Set(ids);if ai.annotations.unresolved != next {ai.annotations.unresolved=next}}
                reader.onAnnotation={ids in if ids.count>1 {markChoices=ids;chooseMark=true}else if let id=ids.first {openMark(id)}}
                reader.onMark={load,note in
                    Task {@MainActor in
                        do {
                            let material=try await load()
                            guard let source=material.source,["note","exercise"].contains(source.kind) else {throw AISelectionError.invalidPayload}
                            guard source.courseID==model.selected?.id else {throw AISelectionError.documentChanged}
                            var item=CourseAnnotation(source:source,quote:material.text,prefix:material.selectionPrefix,suffix:material.selectionSuffix)
                            item.highlighted = !note
                            if note {
                                personalAnnotation=item
                            } else if ai.annotations.save(item) {
                                toast.show("已高亮",icon:"highlighter")
                            }
                        }catch{model.issue=error.localizedDescription}
                    }
                }
                reader.onSelection = { interaction.begin($0, workspace: ai) }
                reader.onEmbedFullscreen = { active in embedFullscreen = active }
                reader.onChoiceRecords = { courseID, path, data in
                    guard let records = try? JSONDecoder().decode([ChoicePracticeRecord].self, from: data) else { return }
                    ai.practice.saveChoices(records, source: StudySource(courseID: courseID, kind: "exercise", path: path))
                }
                reader.onChoiceReview = { body in
                    guard let total = body["total"] as? Int, total > 0 else { return }
                    let wrong = (body["wrong"] as? [[String: Any]] ?? []).map { item in
                        ChoiceReviewItem(request: item["request"] as? String ?? "",
                                         selected: item["selected"] as? [String] ?? [],
                                         correct: item["correct"] as? [String] ?? [],
                                         attempts: item["attempts"] as? Int ?? 1,
                                         comparison: item["comparison"] as? String)
                    }
                    choiceReviewRequest = ChoiceReviewRequest(title: body["title"] as? String ?? "",
                                                              path: body["path"] as? String ?? "",
                                                              total: total, wrong: wrong)
                }
                reader.selectionActions=ai.settings.actions
                reader.annotationData={ai.study.annotations(courseID:model.selected?.id ?? "")+ai.annotations.marks(courseID:model.selected?.id ?? "")}
                await model.start()
                ai.restoreHomeConversation()
                let recovery = AssistantTaskRecovery(model: model, ai: ai, classroom: classroom, journal: journal)
                AssistantBackgroundTasks.shared.configureRecovery { activity, input in try recovery.resume(activity, input: input) }
                if scenePhase == .active { checkScheduledPaper() }
                loadGlossaryCatalog()
                loadVocabularyCatalog()
                reader.refreshAnnotations()
            }
            .onReceive(ai.annotations.$items){_ in Task{@MainActor in reader.refreshAnnotations()}}
            .onReceive(ai.study.$records){_ in Task{@MainActor in reader.refreshAnnotations()}}
            .onReceive(ai.study.$hiddenAnnotations){_ in Task{@MainActor in reader.refreshAnnotations()}}
            .onReceive(NotificationCenter.default.publisher(for:UIApplication.significantTimeChangeNotification)){_ in ai.practice.refresh()}
            .onReceive(ai.$settings) { reader.selectionActions=$0.actions }
            .onChange(of: model.library.selectedID) { _ in reader.state = nil;loadGlossaryCatalog();loadVocabularyCatalog() }
            .onChange(of: model.snapshot?.id) { _, _ in loadGlossaryCatalog();loadVocabularyCatalog() }
            .onChange(of: readerFontScale) { _, _ in reader.applyAppearance() }
            .onChange(of: readerLineHeight) { _, _ in reader.applyAppearance() }
            .onChange(of: readerWidth) { _, _ in reader.applyAppearance() }
            .onChange(of: glossaryMode) { _, mode in reader.glossaryMode=mode;if reader.webView != nil {reader.send("glossaryMode",payload:["mode":mode])} }
            .onChange(of: scenePhase) { value in
                if value == .active {
                    ai.practice.refresh()
                    model.sync(automatic: true)
                } else {
                    ai.study.flush()
                }
            }
            .onChange(of: reader.state?.path) { _, _ in
                embedFullscreen = false
            }
        )
    }
    private var currentLocation:LearningLocation? {
        guard let course=model.selected,reader.loadedSourceID == course.id,let state=reader.state,state.hasDocument,let kind=state.documentKind,kind=="note" || kind=="exercise" else{return nil}
        return LearningLocation(course:course,kind:kind,path:state.path,title:state.title)
    }
    private func togglePin(_ courseID: String, key: String) {
        do { try pins.toggle(key, courseID: courseID) }
        catch { toast.show("置顶保存失败：" + error.localizedDescription) }
    }
    private func openTarget(_ target:ReaderDocumentTarget,courseID:String,completion:((Bool)->Void)?=nil) {
        if model.selected?.id == courseID, englishReviews[target.path] != nil {
            englishPresentation = .init(courseID: courseID, quizReviewPath: target.path)
            completion?(true)
            return
        }
        if model.selected?.id == courseID, let paper = englishPapers[target.path] {
            englishPresentation = .init(paper: paper, courseID: model.selected?.id)
            completion?(true)
            return
        }
        reader.pendingOpen=(courseID,target)
        if reader.webView != nil,reader.loadedSourceID==courseID,reader.state?.hasDocument==true {
            if let completion { reader.open(target, completion: completion) } else { reader.open(target) }
            reader.pendingOpen=nil
        } else {
            completion?(true)
        }
    }
    private func openStudy(reviewID:UUID?=nil){
        selectedNoteID=nil
        self.reviewID=reviewID
        studyPresented=true
    }
    private func startReview(_ id: UUID) {
        if let item = ai.practice.items.first(where: { $0.id == id }), item.kind == "vocabulary" {
            if ai.practice.englishSession?.current == id { vocabularyPresentation = .session }
            else { vocabularyPresentation = .home }
        } else {
            UserDefaults.standard.set(HomeResumePreference.review.rawValue, forKey: HomeVisibility.lastActivityKey)
            openStudy(reviewID: id)
        }
    }
    private func openPDF(_ file:LocalPDF){
        pdfLibrary.markOpened(file)
        selectedPDF=pdfLibrary.files.first(where:{$0.id==file.id}) ?? file
    }
    private func openAISource(_ source: StudySource) {
        guard let course = model.library.sources.first(where: { $0.id == source.courseID }),
              let kind = DocumentKind(rawValue: source.kind) else {
            toast.show("原文来源缺少课程位置，可先复制后手动查找", icon: "exclamationmark.triangle")
            return
        }
        Task { @MainActor in
            if model.selected?.id != course.id { await model.select(course) }
            guard model.selected?.id == course.id,
                  model.snapshot?.course.documents.contains(where: { $0.kind == kind && $0.path == source.path }) == true else {
                model.issue = "引用的原文已移动或不在当前课程中。"
                return
            }
            openTarget(ReaderDocumentTarget(kind: kind, path: source.path, anchor: source.anchor), courseID: course.id)
        }
    }

    private func openCitation(_ citation: AICitationSource) {
        guard let courseID = citation.courseID, let kindRaw = citation.kind,
              let kind = DocumentKind(rawValue: kindRaw), !citation.path.isEmpty else {
            toast.show("这条引用缺少课程位置，可先复制后手动查找")
            return
        }
        guard let course = model.library.sources.first(where: { $0.id == courseID }) else {
            toast.show("引用所属课程已移除")
            return
        }
        Task { @MainActor in
            if model.selected?.id != course.id { await model.select(course) }
            guard model.selected?.id == course.id,
                  model.snapshot?.course.documents.contains(where: { $0.kind == kind && $0.path == citation.path }) == true else {
                model.issue = "引用的原文已移动或不在当前课程中。"
                return
            }
            assistantHub = false
            citationReturn = .init(courseID: course.id, title: citation.title)
            openTarget(ReaderDocumentTarget(kind: kind, path: citation.path, anchor: citation.anchor),
                       courseID: course.id)
        }
    }

    private func openLocation(_ source:LearningLocation){
        guard let course=model.library.sources.first(where:{$0.id==source.courseID || LearningLocation(course:$0,kind:source.kind,path:source.path,title:source.title).courseKey==source.courseKey}),let kind=DocumentKind(rawValue:source.kind) else{model.issue="原课程已移除，请重新添加对应课程。";return}
        Task{@MainActor in
            if model.selected?.id != course.id {await model.select(course)}
            guard model.selected?.id==course.id,model.snapshot?.course.documents.contains(where:{$0.kind==kind && $0.path==source.path})==true else{model.issue="原章节已移动或不在当前课程中，请从目录重新选择。";return}
            let target=ReaderDocumentTarget(kind:kind,path:source.path)
            openTarget(target,courseID:course.id)
            openStudy()
        }
    }
    private func openSharedQuiz() async {
        guard englishPresentation == nil, vocabularyPresentation == nil else { return }
        do {
            let seen = seenSharedQuizzes
            let next = try await BackgroundWork.run { () -> EnglishQuizIncoming? in
                let inbox = EnglishQuizShareInbox.appInbox
                guard let entry = try inbox.pending().first(where: { !seen.contains($0.id) }) else { return nil }
                return .init(data: try inbox.load(entry), sharedEntry: entry)
            }
            try Task.checkCancellation()
            guard let next, let entry = next.sharedEntry, englishPresentation == nil else { return }
            let course = try await model.vocabularyImportCourse(preferred: selectedEnglishCourse)
            guard englishPresentation == nil, vocabularyPresentation == nil else { return }
            seenSharedQuizzes.insert(entry.id)
            englishPresentation = .init(courseID: course.id, incomingQuiz: next, openReviews: true)
        } catch is CancellationError {
        } catch { model.issue = error.localizedDescription }
    }

    private func handleURL(_ url: URL) {
        if url.isFileURL, ["md", "markdown"].contains(url.pathExtension.lowercased()) {
            Task {
                do {
                    let data = try await BackgroundWork.run { try EnglishQuizImport.load(url) }
                    guard let markdown = String(data: data, encoding: .utf8),
                          try EnglishQuizReview.read(markdown: markdown) != nil else {
                        throw ReaderError.course("这份 Markdown 没有 quiz-review 复习包。")
                    }
                    let course = try await model.vocabularyImportCourse(preferred: selectedEnglishCourse)
                    let request = EnglishPaperPresentation(courseID: course.id, incomingQuiz: .init(data: data), openReviews: true)
                    if vocabularyPresentation != nil {
                        courseLibraryAfterVocabulary = request
                        vocabularyPresentation = nil
                    } else {
                        englishPresentation = request
                    }
                } catch { model.issue = error.localizedDescription }
            }
            return
        }
        guard let route=ZhixuURLRoute(url) else{return}
        switch route {
        case .createNote(let title,let body):
            createAgentNoteFromURL(title:title,body:body)
        case .appendNote(let key,let text):
            guard let note=agentNotes.find(key) else{return}
            Task { @MainActor in
                let approved=await ApprovalCenter.shared.request(.init(kind:.modify,title:"通过 URL 追加笔记",detail:"\(note.title)\n\(String(text.prefix(500)))",count:1))
                guard approved else{return}
                _=agentNotes.append(id:note.id,text:text)
                openAgent(noteID:note.id)
            }
        case .updateNote(let key,let title,let body):
            guard let note=agentNotes.find(key) else{return}
            Task { @MainActor in
                let detail="\(note.title)\n\(String((body ?? title ?? "").prefix(500)))"
                let approved=await ApprovalCenter.shared.request(.init(kind:.modify,title:"通过 URL 修改笔记",detail:detail,count:1))
                guard approved else{return}
                _=agentNotes.update(id:note.id,title:title,body:body)
                openAgent(noteID:note.id)
            }
        case .deleteNote(let key):
            guard let note=agentNotes.find(key) else{return}
            let now=Date()
            urlDeleteDates=urlDeleteDates.filter{now.timeIntervalSince($0)<60}
            let count=urlDeleteDates.count+1
            Task { @MainActor in
                let approved=await ApprovalCenter.shared.request(.init(kind:.delete,title:"通过 URL 删除笔记",detail:note.title,count:count))
                guard approved else{return}
                urlDeleteDates.append(now)
                agentNotes.delete(note)
            }
        case .openNote(let key):
            guard let note=agentNotes.find(key) else{return}
            openAgent(noteID:note.id)
        case .runAgent(let command):
            openAgent(command:command)
        case .refreshRepository:
            model.sync()
            toast.show("正在刷新课程…",icon:"arrow.clockwise")
        case .createHandwrittenNote:
            guard let note=handwrittenNotes.create() else{return}
            tab = .home
            studyPresented=false
            selectedNoteID=note.id
        }
    }
    private func updateAssistantVisibility() {
        assistantTasks.visibleKind = assistantHub ? (assistantTab == .ask ? .ask : assistantTab == .agent ? .agent : nil) : nil
        assistantTasks.visibleAgentID = assistantTasks.visibleKind == .agent ? agentSessions.selectedID : nil
        assistantTasks.visibleAskID = assistantTasks.visibleKind == .ask ? ai.homeConversation?.id : nil
        ApprovalCenter.shared.showPendingAgentApproval()
    }

    private func openAssistantTask(_ destination: AssistantTaskDestination) {
        assistantHub = false
        switch destination.kind {
        case .ask:
            ai.restoreHomeConversation()
            if ai.homeConversation?.id == destination.id, destination.resultID == ai.homeConversation?.record.versions.last?.id {
                openAssistant(.ask)
            } else { assistantResult = destination }
        case .agent:
            if assistantTasks.activities.contains(where: { $0.destination == destination && $0.state == .complete }) {
                assistantResult = destination
                break
            }
            guard let session = agentSessions.conversations.first(where: { $0.id == destination.id }), session.archivedAt == nil else { return }
            agentSessions.select(destination.id)
            openAgent()
        case .weeklyPaper:
            if let run = ai.weeklyPapers.runs.first(where: { $0.id == destination.id }),
               run.state == .ready || !run.visibleQuestions.isEmpty {
                openScheduledResult(run)
            } else { assistantResult = destination }
        case .integralOCR, .integralReview, .englishReview, .englishOCR, .englishGeneration, .explanation, .classroom, .classroomChat, .studyItems, .report, .learningMemory:
            assistantResult = destination
        }
        assistantTasks.acknowledge(destination)
    }

    private func openHomeDestination(_ destination: HomeDestination, context: HomeAIContext?) {
        switch destination {
        case .assistant:
            homeAIContext = context
            openAssistant(.ask)
        case .courses: courses = true
        case .records: practiceLibrary = true
        case .tools: homeTools = true
        case .english: englishPresentation = .init()
        case .englishReview:
            vocabularyPresentation = .home
        case .englishContinue:
            vocabularyPresentation = ai.practice.englishSession?.current == nil ? .home : .session
        case .classroom: classrooms = true
        case .materials: localMaterials = true
        case .glossary: openGlossary()
        case .toolbox: toolbox = true
        }
    }

    private func startVocabularyFromPaper(_ recalls: [RecallExercise]) {
        englishPresentation = nil
        ai.practice.beginVocabulary(recalls)
        guard ai.practice.issue == nil, ai.practice.englishSession?.current != nil else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            vocabularyPresentation = .session
        }
    }

    private func openAssistant(_ tab:AssistantTab) {
        if tab == .tools {
            assistantPanel=true
        } else {
            assistantTab=tab
            assistantHub=true
        }
    }

    private func clearAssistantContext() {
        pendingAgentCommand=""
        pendingAgentNoteID=nil
        homeAIContext=nil
    }

    private func startChoiceMistakeBatch(_ items: [PracticeItem]) {
        let items = Array(items.prefix(10))
        guard !items.isEmpty else { return }
        let courses = model.library.sources
        var lines = ["请按题复盘这 \(items.count) 道选择题。指出我所选的错误项为何容易混淆，解释正确选项和考点。最后出两道可在对话中直接作答的变式选择题。"]
        for (index, item) in items.enumerated() {
            guard let choice = item.choice, let wrong = choice.attempts.last(where: { !$0.correct }) else { continue }
            let course = courses.first { $0.id == item.source?.courseID }?.title ?? "问 AI"
            let file = item.source?.kind == "exercise" ? item.source?.path ?? "" : ""
            lines.append("""
            ### 第 \(index + 1) 道 \(course) \(file) \(item.title)

            \(item.question)

            我选了：\(wrong.selected.joined(separator: "、"))。正确选项：\(choice.correct.joined(separator: "、"))。
            参考解析：\(item.answer)
            """)
        }
        let courseIDs = Set(items.compactMap { $0.source?.courseID })
        let source = courseIDs.count == 1 ? StudySource(courseID: courseIDs.first ?? "", kind: "choiceReview") : nil
        let material = AIMaterial(title: "选择题错题复盘", text: lines.joined(separator: "\n\n"), document: "", source: source)
        do {
            try ai.beginHomeConversation(for: material, includeDocument: false)
            ai.practice.markChoicesDiscussed(Set(items.map(\.id)))
            assistantAfterRecords = true
            practiceLibrary = false
        } catch { toast.show("AI 复盘：" + error.localizedDescription) }
    }

    private func startChoiceReview() {
        guard let request = choiceReviewRequest else { return }
        choiceReviewRequest = nil
        embedChoiceReview(request)
    }

    private func embedChoiceReview(_ request: ChoiceReviewRequest) {
        let title = request.title.isEmpty ? (reader.state?.title ?? "练习") : request.title
        let document = model.snapshot?.course.documents.first { $0.kind == .exercise && $0.path == request.path }?.source ?? ""
        let source = StudySource(courseID: model.selected?.id ?? "", kind: "exercise", path: request.path,
                                 anchor: "", fingerprint: "", courseKey: "")
        let material = AIMaterial(title: "选择题复盘：\(title)",
                                  text: AIPracticePrompts.choiceReview(title: title, total: request.total, items: request.wrong),
                                  document: document, source: source)
        do {
            try ai.beginHomeConversation(for: material, includeDocument: !document.isEmpty)
            openAssistant(.ask)
        } catch {
            toast.show("AI 复盘：" + error.localizedDescription)
        }
    }
    private func handlePendingBridgeRoute() {
        guard let route = ZhixuIntentBridge.takePendingRoute() else { return }
        switch route {
        case .review: openTodayReview()
        case .classroomOrganize: organizeTodayClassroom()
        }
    }

    private func openTodayReview() {
        let now = Date()
        let general = ai.practice.items
            .filter { $0.subject == .general && $0.scheduled && $0.card.due <= now }
            .sorted { $0.card.due < $1.card.due }
        if let first = general.first {
            startReview(first.id)
            return
        }
        let englishDue = ai.practice.items.contains { item in
            item.subject == .english && item.scheduled && !item.reviews.isEmpty
                && EnglishReviewPolicy.eligibleDate(for: item) <= now
        }
        if englishDue {
            englishPresentation = .init(openReviews: true)
            return
        }
        toast.show("今天没有到期的复习内容", icon: "checkmark.circle")
    }

    private func organizeTodayClassroom() {
        classrooms = true
        let lesson = classroom.lessons
            .filter { Calendar.current.isDateInToday($0.date) }
            .max { $0.date < $1.date }
        guard let lesson, !lesson.attachments.isEmpty else {
            toast.show("今天还没有课堂资料，先收下手记或照片", icon: "exclamationmark.circle")
            return
        }
        _ = classroom.generate(lesson, selected: Set(lesson.attachments.map(\.id)), ai: ai)
    }

    private func openAgent(command:String="",noteID:UUID?=nil) {
        pendingAgentCommand=command
        pendingAgentNoteID=noteID
        openAssistant(.agent)
    }
    private func createAgentNoteFromURL(title:String,body:String) {
        let now=Date()
        urlCreateDates=urlCreateDates.filter{now.timeIntervalSince($0)<60}
        if urlCreateDates.count >= 5 {
            Task { @MainActor in
                let approved=await ApprovalCenter.shared.request(.init(kind:.bulkCreate,title:"批量创建笔记",detail:"一分钟内已通过 URL 创建 \(urlCreateDates.count) 条笔记，是否继续？",count:urlCreateDates.count+1))
                guard approved else{return}
                urlCreateDates=[]
                if let note=agentNotes.create(title:title,body:body){openAgent(noteID:note.id)}
            }
        } else {
            urlCreateDates.append(now)
            if let note=agentNotes.create(title:title,body:body){openAgent(noteID:note.id)}
        }
    }
    private func createNote() {
        guard let note=handwrittenNotes.create() else{return}
        tab = .home
        studyPresented=false
        selectedNoteID=note.id
    }
    private func openNote(_ note:HandwrittenNote) {
        tab = .home
        studyPresented=false
        selectedNoteID=note.id
    }
    private func deleteNote(_ note:HandwrittenNote) {
        handwrittenNotes.delete(note)
        if selectedNoteID==note.id {selectedNoteID=nil}
    }
    private func openMark(_ value:String){
        guard let id=UUID(uuidString:value) else {return}
        if let item=ai.annotations.items.first(where:{$0.id==id && $0.source.courseID==model.selected?.id}){personalAnnotation=item}
        else if let record=ai.study.record(id),record.source?.courseID==model.selected?.id {annotationRecord=record}
    }
    private func loadGlossaryCatalog() {
        guard let data=model.snapshot?.course.indices["glossary.json"] else { glossaryCatalog=nil;return }
        let catalog = try? CourseGlossary.decodeCatalog(data)
        glossaryCatalog = catalog?.terms.isEmpty == false ? catalog : nil
    }
    private func loadVocabularyCatalog() {
        guard let data=model.snapshot?.course.indices["vocabulary.json"],
              let catalog = try? JSONDecoder().decode(CourseVocabularyCatalog.self, from: data),
              !catalog.entries.isEmpty else { vocabularyCatalog=nil;return }
        vocabularyCatalog=catalog
    }
    private func openGlossary(_ selected:[String]=[]) {
        guard let catalog=glossaryCatalog else { model.issue="当前课程没有术语库。";return }
        glossaryPresentation=GlossaryPresentation(catalog:catalog,courseID:model.selected?.id ?? "",selected:selected)
    }
    private func openVocabulary(_ selected:[String]=[]) {
        guard let catalog=vocabularyCatalog,
              let first=selected.first(where:{id in catalog.entries.contains(where:{$0.id==id})}) else { return }
        readerVocabularyPresentation=TermVocabularyPresentation(catalog:catalog,courseID:model.selected?.id ?? "",selected:[first]+selected.filter{$0 != first})
    }
    private var courseGlossary: CourseGlossaryContext? {
        guard let data=model.snapshot?.course.indices["glossary.json"] else { return nil }
        return try? CourseGlossaryContext(data:data,courseID:model.selected?.id ?? "",mode:glossaryMode) { target in
            reference=nil
            open(target)
        }
    }
    private func open(_ target:ReaderDocumentTarget) {
        open(target, completion: nil)
    }
    private func open(_ target:ReaderDocumentTarget, completion:((Bool)->Void)?) {
        if englishReviews[target.path] != nil {
            englishPresentation = .init(courseID: model.selected?.id, quizReviewPath: target.path)
            completion?(true)
            return
        }
        if let paper = englishPapers[target.path] {
            englishPresentation = .init(paper: paper, courseID: model.selected?.id)
            completion?(true)
            return
        }
        if sizeClass == .regular { tab = .home }
        openStudy()
        if let course=model.selected {
            openTarget(target,courseID:course.id,completion:completion)
        } else {
            completion?(false)
        }
    }
    private func openHeading(_ target:ReaderDocumentTarget, completion:@escaping (Bool)->Void) {
        open(target) { success in
            if success, sizeClass != .regular { assistantPanel = false }
            completion(success)
        }
    }

}


private struct StudyScreenLazy: View {
    @Binding var presented: Bool
    let content: () -> AnyView

    var body: some View {
        if presented { content() } else { EmptyView() }
    }
}

private struct ReaderLoadingOverlay: View {
    let title: String
    let onRetry: () -> Void
    @State private var stalled = false
    @State private var attempt = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "book.pages")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tint)
                .frame(width: 76, height: 76)
                .background(.tint.opacity(0.1), in: .rect(cornerRadius: StudyAppearance.radiusSecondaryCard))
            VStack(spacing: 7) {
                Text(title)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                Text(stalled ? "加载时间比预期更久。" : "正在排版正文与公式…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if stalled {
                Button("重新载入", systemImage: "arrow.clockwise") {
                    stalled = false
                    attempt += 1
                    onRetry()
                }
                .buttonStyle(.bordered)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                ProgressView()
                    .controlSize(.regular)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.pageBackground)
        .task(id: attempt) {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { stalled = true }
        }
    }
}

private struct ChoiceReviewRequest: Identifiable {
    let id = UUID()
    let title: String
    let path: String
    let total: Int
    let wrong: [ChoiceReviewItem]
}

#if DEBUG
private enum DebugListeningAudio {
    static func make(seconds: Double = 10) -> URL? {
        let sampleRate: UInt32 = 8_000
        let sampleCount = Int(Double(sampleRate) * seconds)
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + sampleCount * 2))
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(sampleRate)
        append(sampleRate * 2)
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: Array("data".utf8))
        append(UInt32(sampleCount * 2))
        for index in 0..<sampleCount {
            let value = Int16(sin(Double(index) * 2 * .pi * 440 / Double(sampleRate)) * 800)
            append(value)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("debug-listening.wav")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch { return nil }
    }
}

@MainActor
private enum DebugCETCourse {
    static func prepare() throws {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let libraryURL = support.appendingPathComponent("LearningReader/library.json")
        if FileManager.default.fileExists(atPath: libraryURL.path) {
            var library = try CourseLibrary.read(at: libraryURL)
            let stale = library.sources.filter { $0.localPath?.contains("/CETDebugCourse") == true }
            if !stale.isEmpty {
                library.sources.removeAll { $0.localPath?.contains("/CETDebugCourse") == true }
                if !library.sources.contains(where: { $0.id == library.selectedID }) {
                    library.selectedID = library.sources.first?.id
                }
                try library.save(at: libraryURL)
            }
        }
        try write(at: FileManager.default.temporaryDirectory.appendingPathComponent("CETDebugCourse", isDirectory: true))
    }

    static func make() throws -> CourseSource {
        let base = FileManager.default.temporaryDirectory
        // 旧测试运行可能把 CETDebugCourse 留作当前课程；刷新它，避免启动时
        // 因临时目录被清理而弹出“没有 course.json”并挡住真题库。
        try prepare()
        let root = base.appendingPathComponent("CETDebugCourse-\(UUID().uuidString)", isDirectory: true)
        try write(at: root)
        return CourseSource.local(root, configuration: .standard)
    }

    private static func write(at root: URL) throws {
        let exercises = root.appendingPathComponent("exercises", isDirectory: true)
        try FileManager.default.createDirectory(at: exercises, withIntermediateDirectories: true)
        let manifest = CourseManifest(
            schemaVersion: 1,
            title: "CET 真题测试",
            entry: "README.md",
            sections: [
                .init(kind: .note, path: ".", title: "课程"),
                .init(kind: .exercise, path: "exercises", title: "练习")
            ],
            assets: ["."]
        )
        try JSONEncoder().encode(manifest).write(to: root.appendingPathComponent("course.json"), options: .atomic)
        try "# CET 真题测试\n".write(to: root.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try "# 练习\n".write(to: exercises.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
    }
}
#endif
