import SwiftUI
import UIKit
import LearningCore
import AICore
import PracticeCore

@main
struct LearningReaderApp: App {
    @StateObject private var model = ReaderModel()
    @StateObject private var ai = AIWorkspace()
    @StateObject private var toast = ToastCenter()
    @AppStorage("appearance") private var appearance = AppearancePreference.system
    var body: some Scene {
        WindowGroup {
            LearningView(model: model)
                .environmentObject(ai)
                .environmentObject(ai.study)
                .environmentObject(ai.practice)
                .environmentObject(ai.annotations)
                .environmentObject(toast)
                .frame(minWidth: 320, minHeight: 420)
                .preferredColorScheme(appearance.scheme)
        }
    }
}

struct LearningView: View {
    @ObservedObject var model: ReaderModel
    @StateObject private var reader = ReaderController()
    @StateObject private var journal=LearningJournal()
    @StateObject private var classroom=ClassroomWorkspace()
    @StateObject private var catalogVisibility=CatalogVisibilityStore()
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
    @State private var chapterSource:LearningLocation?
    @AppStorage("readerFontScale") private var readerFontScale=1.0
    @AppStorage("readerLineHeight") private var readerLineHeight=1.8
    @AppStorage("readerWidth") private var readerWidth=46.0
    @AppStorage("showQuestionTools") private var showQuestionTools=false
    @AppStorage("glossaryMode") private var glossaryMode="once"
    @StateObject private var interaction = AIInteraction()
    @StateObject private var assistantTasks = AssistantBackgroundTasks.shared
    @StateObject private var agentSessions = AgentConversationStore.shared
    @EnvironmentObject private var ai: AIWorkspace
    @Environment(\.scenePhase) private var scenePhase
    @State private var localCourseFiles=false
    @State private var courses = false
    @State private var settings = false
    @State private var personalAnnotation:CourseAnnotation?
    @State private var annotationLibrary=false
    @State private var markChoices:[String]=[]
    @State private var chooseMark=false
    @State private var toolbox=false
    @State private var questionTools:ToolboxQuestion?
    @State private var glossaryPresentation:GlossaryPresentation?
    @State private var glossaryCatalog:CourseGlossaryCatalog?
    @State private var history = false
    @State private var localStudies=false
    @State private var practiceLibrary=false
    @State private var annotationRecord:StudyRecord?
    @State private var exportPaper=false
    @State private var report=false
    @State private var reference:ReferenceStudy?
    @State private var assessment:QuestionAssessmentReference?
    @State private var integralVerification:IntegralQuestionContext?
    @State private var weeklyPaper:WeeklyPracticeRun?
    @State private var assistantPanel=false
    @State private var assistantTab:AssistantTab = .tools
    @State private var homeAIContext:HomeAIContext?
    @State private var globalSearch=false
    @State private var practiceFilter=0
    @State private var pdfReader=false
    @State private var selectedPDF:LocalPDF?
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var studyPresented=false
    @State private var manualSync=false
    private var pageBackground:Color {AppTheme.pageBackground}
    var body:some View {
        ZStack {
            pageBackground.ignoresSafeArea()
            assistantHost
        }
        .environment(\.toolboxContext,model.snapshot.flatMap{snapshot in model.selected.map{source in ToolboxContext(snapshot:snapshot,courseID:source.id,open:{target in reference=nil;open(target)})}})
        .task(id:model.snapshot?.id){
            if let snapshot=model.snapshot {
                CatalogIndexCache.shared.prewarm(snapshot)
                if let source=model.selected {await ai.practice.refreshToolbox(snapshot:snapshot,courseID:source.id)}
            }
        }
        .tint(AppTheme.accent)
        .modifier(AIHost(interaction:interaction))
        .onChange(of:showQuestionTools){_,_ in reader.applyAppearance()}
        .onChange(of:handwrittenNotes.issue){_,value in if let value{toast.show(value)}}
        .onChange(of:agentNotes.issue){_,value in if let value{toast.show(value)}}
        .modifier(WebWorkspaceHost(model:webWorkspace))
        .onChange(of:currentLocation){_,_ in
            if let location=currentLocation {journal.record(location)}
        }
        .onChange(of:assistantPanel){_,open in
            if !open {pendingAgentCommand="";pendingAgentNoteID=nil}
        }
        .onChange(of: assistantPanel, initial: true) { updateAssistantVisibility() }
        .onChange(of: assistantTab) { updateAssistantVisibility() }
        .onChange(of: agentSessions.selectedID) { updateAssistantVisibility() }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                updateAssistantVisibility()
                ai.weeklyPapers.check(model:model,ai:ai,journal:journal,automatic:true)
            }
            else { ai.flushHomeConversation() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            if scenePhase == .active { ai.weeklyPapers.check(model:model,ai:ai,journal:journal,automatic:true) }
        }
        .onChange(of: assistantTasks.notificationDestination, initial: true) {
            guard let destination = assistantTasks.notificationDestination else { return }
            openAssistantTask(destination)
            assistantTasks.notificationDestination = nil
        }
        .onOpenURL{handleURL($0)}
        .onReceive(NotificationCenter.default.publisher(for:ZhixuIntentBridge.commandNotification)){notification in
            guard let command=notification.object as? String else{return}
            UserDefaults.standard.removeObject(forKey:ZhixuIntentBridge.commandKey)
            openAgent(command:command)
        }
        .task {
            if let command=UserDefaults.standard.string(forKey:ZhixuIntentBridge.commandKey),!command.isEmpty {
                UserDefaults.standard.removeObject(forKey:ZhixuIntentBridge.commandKey)
                openAgent(command:command)
            }
        }
        .onChange(of:model.syncing){old,new in
            guard manualSync,old,!new else{return}
            manualSync=false
            if model.status.hasPrefix("已同步") || model.status.hasPrefix("已是最新") {toast.show("已同步完成",icon:"checkmark.circle.fill")}
            else {toast.show("同步未完成，离线内容保留",icon:"exclamationmark.triangle")}
        }
        .overlay(alignment:.top){
            if manualSync && model.syncing {
                HStack(spacing:8){
                    ProgressView().controlSize(.small)
                    Text("正在同步最新内容…").font(.caption.weight(.medium))
                }
                .padding(.horizontal,14).padding(.vertical,9)
                .background(.regularMaterial,in:Capsule())
                .overlay{Capsule().strokeBorder(Color.primary.opacity(0.06))}
                .shadow(color:.black.opacity(0.08),radius:12,y:4)
                .padding(.top,8)
                .transition(.move(edge:.top).combined(with:.opacity))
            }
        }
        .animation(.snappy(duration:0.24),value:manualSync && model.syncing)
    }
    private var rootTabView:some View {
        TabView(selection:$tab) {
            homeTab
                .tag(LearningTab.home)
                .tabItem { Label(LearningTab.home.title, systemImage: LearningTab.home.symbol) }
            catalogTab
                .tag(LearningTab.catalog)
                .tabItem { Label(LearningTab.catalog.title, systemImage: LearningTab.catalog.symbol) }
        }
    }
    @ViewBuilder private var rootView:some View {
        if sizeClass == .regular {
            NavigationSplitView {
                courseSidebar
                    .toolbar { ToolbarItem(placement:.topBarLeading){syncButton} }
            } detail: {
                iPadDetail
            }
        } else {
            rootTabView
        }
    }
    @ViewBuilder private var iPadDetail:some View {
        if let noteID=selectedNoteID {
            NavigationStack {
                HandwrittenNoteEditor(noteID:noteID,store:handwrittenNotes,onClose:{selectedNoteID=nil},onDelete:{selectedNoteID=nil})
                    .id(noteID)
            }
        } else {
            homeTab
        }
    }
    private var homeTab:some View {
        NavigationStack {
            LearningHomeView(model:model,reader:reader,journal:journal,onContinue:{openStudy()},onReview:startReview,onOpen:openLocation,onSettings:{settings=true},onCourses:{courses=true},onClassroom:{classrooms=true},onSearch:{globalSearch=true},onPractice:{practiceFilter=$0;practiceLibrary=true},onPDF:{pdfReader=true},onAgent:{openAgent()},onGlossary:{openGlossary()},hasGlossary:glossaryCatalog != nil,onAskAI:{context in homeAIContext=context;openAssistant(.ask)},onAssistantTask:openAssistantTask,onOpenWeeklyPaper:{weeklyPaper=$0},onRetryWeeklyPaper:{ai.weeklyPapers.check(model:model,ai:ai,journal:journal,automatic:false,retry:ai.weeklyPapers.current)})
                .navigationDestination(isPresented:homeStudyBinding) {
                    StudyScreenLazy(presented:homeStudyBinding,content:{AnyView(studyScreen)})
                }
        }
    }
    private var catalogTab:some View {
        NavigationStack {
            courseSidebar
                .navigationDestination(isPresented:catalogStudyBinding) {
                    StudyScreenLazy(presented:catalogStudyBinding,content:{AnyView(studyScreen)})
                }
                .toolbar { ToolbarItem(placement:.topBarLeading){syncButton} }
        }
    }
    private var homeStudyBinding:Binding<Bool> {
        Binding(get:{tab == .home && studyPresented},set:{studyPresented=$0})
    }
    private var catalogStudyBinding:Binding<Bool> {
        Binding(get:{tab == .catalog && studyPresented},set:{studyPresented=$0})
    }
    private var studyScreen:some View {
        ZStack {
            Color(uiColor:.systemBackground).ignoresSafeArea()
            readerContent.opacity(reviewID==nil ? 1:0).allowsHitTesting(reviewID==nil).accessibilityHidden(reviewID != nil)
            if let reviewID {
                PracticeDetailView(id:reviewID)
                    .toolbar { ToolbarItem(placement:.topBarLeading){Button("回到正文"){self.reviewID=nil}} }
            }
        }
        .toolbar(.hidden, for:.tabBar)
    }
    private var syncButton:some View {
        Button {manualSync=true;toast.show("正在同步最新内容…",icon:"arrow.clockwise");model.sync()} label:{
            if model.syncing {ProgressView().controlSize(.small)}
            else {Image(systemName:"arrow.clockwise")}
        }
        .disabled(model.syncing || model.selected == nil)
        .accessibilityLabel("从 GitHub 同步课程")
    }
    @ViewBuilder private var courseSidebar:some View {
        if let snapshot=model.snapshot {
            CourseCatalogView(snapshot:snapshot,courseID:model.selected?.id ?? "",reader:reader,visibility:catalogVisibility,html:webWorkspace,pdf:pdfLibrary,notes:handwrittenNotes,onOpenPDF:openPDF,onCourses:{courses=true},onStudies:{localStudies=true},onAgent:{openAgent()},onGlossary:glossaryCatalog == nil ? nil : {openGlossary()},onLocalFiles:{localCourseFiles=true},onToolbox:{toolbox=true},onOpen:open,showsNotes:sizeClass == .regular,selectedNoteID:selectedNoteID,onCreateNote:createNote,onOpenNote:openNote,onDeleteNote:deleteNote).id(snapshot.id)
        } else {
            CourseCatalogEmptyView(html:webWorkspace,pdf:pdfLibrary,notes:handwrittenNotes,onOpenPDF:openPDF,onCourses:{courses=true},onStudies:{localStudies=true},onAgent:{openAgent()},showsNotes:sizeClass == .regular,selectedNoteID:selectedNoteID,onCreateNote:createNote,onOpenNote:openNote,onDeleteNote:deleteNote)
        }
    }
    @ViewBuilder private var readerMenu:some View {
        Section("学习") {
            Button("加入章节回顾",systemImage:"calendar.badge.plus"){chapterSource=currentLocation}.disabled(currentLocation==nil)
            Button("课程术语库",systemImage:"text.book.closed"){openGlossary()}.disabled(glossaryCatalog == nil)
            Button("对应笔记或练习", systemImage: "arrow.left.arrow.right") { reader.send("counterpart") }.disabled(reader.state?.counterpart.isEmpty != false)
            Button("导出试卷 PDF",systemImage:"printer") {exportPaper=true}
                .disabled(reader.state?.documentKind != "exercise" || reader.state?.hasDocument != true)
        }
        Section {
            Button("搜索", systemImage: "magnifyingglass") { globalSearch = true }
            Button("历史记录", systemImage: "clock") { history = true }
            Button(reader.state?.pinned == true ? "取消置顶" : "置顶本页", systemImage: "pin") { reader.send("pin") }
            Button(reader.state?.previews == true ? "关闭三维预览" : "开启三维预览", systemImage: "cube") { reader.send("previews") }
        }
    }
    private var readerContent:some View {
        Group {
            if let snapshot = model.snapshot, let source = model.selected {
                ReaderSurface(snapshot: snapshot, sourceID: source.id, legacy: model.legacyReadingState, legacyState: model.legacyState, controller: reader, onError: { model.issue = $0 }).ignoresSafeArea(edges: [.top, .bottom]).id(source.id + snapshot.id)
            } else {
                VStack(spacing: 20) {
                    Image(systemName: "book.pages").font(.system(size: 48)).foregroundStyle(.tint)
                    Text(model.selected?.title ?? "知序").font(.title)
                    Text(model.status).font(.callout).foregroundStyle(.secondary)
                    Button("添加或切换课程") { courses = true }.buttonStyle(.borderedProminent)
                    Button("设置") { settings = true }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(reader.state?.title ?? model.selected?.title ?? "知序")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if reviewID==nil {
                ToolbarItem(placement:.topBarLeading) {
                    Button { reader.send("back") } label: { Image(systemName:"arrow.uturn.backward") }
                        .disabled(reader.state?.canBack != true).accessibilityLabel("返回原文")
                }
                ToolbarItem(placement:.topBarTrailing) {syncButton}
                ToolbarItem(placement:.topBarTrailing) {
                    Button { openAssistant(.tools) } label: {
                        Image(systemName:"sidebar.right")
                            .overlay(alignment: .topTrailing) {
                                if !assistantTasks.activities.isEmpty { Circle().fill(AppTheme.accent).frame(width: 6, height: 6).offset(x: 3, y: -2) }
                            }
                    }
                        .accessibilityLabel("右侧助手面板")
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu { readerMenu } label: { Image(systemName: "ellipsis.circle") }.help("阅读与同步设置")
                }
            }
        }
    }
    private var studyPresentations:some View {
        rootView
            .fullScreenCover(item:$reference){ReferenceStudyView(study:$0).environment(\.courseGlossary,courseGlossary)}
            .sheet(item:$integralVerification){IntegralVerificationView(context:$0)}
            .sheet(item:$assessment){QuestionAssessmentView(reference:$0,workspace:ai.assessments)}
            .sheet(item:$weeklyPaper){ paper in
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
                        openTarget(.init(kind:kind,path:source.path,anchor:unchanged ? source.anchor : ""),courseID:course.id)
                        openStudy()
                        if !unchanged {toast.show("原文已更新，已打开来源文件")}
                    }
                })
            }
            .sheet(item:$glossaryPresentation){presentation in NativeGlossaryView(presentation:presentation,onOpen:open)}
            .sheet(isPresented:$exportPaper){ExerciseExportView(reader:reader)}
            .sheet(item:$annotationRecord){record in NavigationStack{SavedStudyView(initial:record,onSource:{source in annotationRecord=nil;ai.study.onOpenSource?(source)})}}
            .sheet(isPresented:$practiceLibrary){PracticeLibraryView(courseTitles: Dictionary(uniqueKeysWithValues: model.library.sources.map { ($0.id, $0.title) }),initialFilter:practiceFilter,model:model)}
            .sheet(isPresented:$localStudies){StudyLibraryView(courseID:model.selected?.id)}
            .sheet(isPresented:$report){PersonalReportView(courses:model.library.sources,journal:journal,classroom:classroom)}
    }
    private var personalPresentations:some View {
        studyPresentations
            .sheet(item:$model.syncPresentation){progress in CourseSyncPopup(model:model,progress:progress,onRetry:{model.sync()})}
            .sheet(isPresented: $courses) { CourseLibraryView(model: model) }
            .sheet(item:$questionTools){question in if let snapshot=model.snapshot,let source=model.selected{QuestionToolboxView(context:.init(snapshot:snapshot,courseID:source.id,open:open),question:question)}}
            .sheet(isPresented:$toolbox){if let snapshot=model.snapshot,let source=model.selected{ToolboxView(snapshot:snapshot,courseID:source.id,onOpen:open)}}
            .sheet(isPresented:$localCourseFiles){if let source=model.selected{CourseLocalFilesView(model:model,source:source)}}
            .sheet(item:$personalAnnotation){AnnotationEditor(item:$0)}
            .sheet(isPresented:$annotationLibrary){AnnotationLibraryView()}
            .confirmationDialog("选择笔记或讲解",isPresented:$chooseMark,titleVisibility:.visible){
                ForEach(markChoices,id:\.self){id in Button(ai.annotations.items.first(where:{$0.id.uuidString==id})?.quote ?? ai.study.records.first(where:{$0.id.uuidString==id})?.title ?? "查看记录"){openMark(id)}}
            }
    }
    @ViewBuilder private var assistantHost:some View {
        if sizeClass == .regular {
            readerDetail.inspector(isPresented:$assistantPanel) {
                AssistantPanelView(tab:$assistantTab,presented:$assistantPanel,snapshot:model.snapshot,reader:reader,agentNotes:agentNotes,aiContext:homeAIContext,agentCommand:pendingAgentCommand,agentNoteID:pendingAgentNoteID,onOpen:open)
            }
        } else {
            readerDetail.sheet(isPresented:$assistantPanel) {
                AssistantPanelView(tab:$assistantTab,presented:$assistantPanel,snapshot:model.snapshot,reader:reader,agentNotes:agentNotes,aiContext:homeAIContext,agentCommand:pendingAgentCommand,agentNoteID:pendingAgentNoteID,onOpen:open)
                    .presentationDetents([.large])
            }
        }
    }
    private var readerDetail:some View {
        personalPresentations
            .sheet(isPresented:$classrooms){ClassroomLibraryView(workspace:classroom,model:model,source:currentLocation)}
            .sheet(item:$chapterSource){source in ChapterReviewEditor(source:source,journal:journal,onRead:{openLocation(source)})}
            .sheet(isPresented: $settings) { AppSettingsView(model: model,journal:journal,classroom:classroom,pdfLibrary:pdfLibrary) }
            .sheet(isPresented: $pdfReader) { PDFLibraryView(library:pdfLibrary) }
            .sheet(item:$selectedPDF) { file in PDFReaderView(title:file.name,url:pdfLibrary.fileURL(for:file),documentID:file.id) }
            .sheet(isPresented: $globalSearch) {
                GlobalSearchView(model:model,visibility:catalogVisibility,htmlDocuments:webWorkspace.documents,pdfFiles:pdfLibrary.files,onOpenDocument:{target in globalSearch=false;open(target)},onOpenStudy:{record in globalSearch=false;annotationRecord=ai.study.record(record.id)},onOpenAnnotation:{item in globalSearch=false;personalAnnotation=item},onOpenPractice:{id in globalSearch=false;startReview(id)},onOpenHTML:{document in globalSearch=false;webWorkspace.open(document)},onOpenPDF:{file in globalSearch=false;openPDF(file)})
            }
            .sheet(isPresented: $history) { ReadingHistoryView(reader: reader) }
            .alert("知序", isPresented: Binding(get: { model.issue != nil }, set: { if !$0 { model.issue = nil } })) {
                Button("知道了") { model.issue = nil }
            } message: { Text(model.issue ?? "") }
            .task {
                reader.glossaryMode=glossaryMode
                AgentToolWorkspace.shared.connect(model:model,ai:ai,classroom:classroom,journal:journal,pdfs:pdfLibrary)
                ai.practice.onOpenQuestion=startReview
                ai.study.onOpenSource={source in
                    reference=nil;localStudies=false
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
                reader.onToolbox={path,number in questionTools=ToolboxQuestion(path:path,number:number)}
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
                    case .verification: integralVerification=IntegralQuestionContext(question)
                    case .comparison: break
                    }
                }
                ai.practice.onOpen={practiceFilter=0;practiceLibrary=true}
                reader.onCheckpointMistake={ai.practice.captureCheckpoint($0,courseID:$1)}
                reader.onGlossary={ids in openGlossary(ids)}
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
                reader.selectionActions=ai.settings.actions
                reader.annotationData={ai.study.annotations(courseID:model.selected?.id ?? "")+ai.annotations.marks(courseID:model.selected?.id ?? "")}
                await model.start()
                if scenePhase == .active { ai.weeklyPapers.check(model:model,ai:ai,journal:journal,automatic:true) }
                loadGlossaryCatalog()
                reader.refreshAnnotations()
            }
            .onReceive(ai.annotations.$items){_ in Task{@MainActor in reader.refreshAnnotations()}}
            .onReceive(ai.study.$records){_ in Task{@MainActor in reader.refreshAnnotations()}}
            .onReceive(ai.study.$hiddenAnnotations){_ in Task{@MainActor in reader.refreshAnnotations()}}
            .onReceive(NotificationCenter.default.publisher(for:UIApplication.significantTimeChangeNotification)){_ in ai.practice.refresh()}
            .onReceive(ai.$settings) { reader.selectionActions=$0.actions }
            .onChange(of: model.library.selectedID) { _ in reader.state = nil;loadGlossaryCatalog() }
            .onChange(of: model.snapshot?.id) { _, _ in loadGlossaryCatalog() }
            .onChange(of: readerFontScale) { _, _ in reader.applyAppearance() }
            .onChange(of: readerLineHeight) { _, _ in reader.applyAppearance() }
            .onChange(of: readerWidth) { _, _ in reader.applyAppearance() }
            .onChange(of: glossaryMode) { _, mode in reader.glossaryMode=mode;if reader.webView != nil {reader.send("glossaryMode",payload:["mode":mode])} }
            .onChange(of: scenePhase) { value in if value == .active { ai.practice.refresh();model.sync(automatic: true) } else {ai.study.flush()} }
    }
    private var currentLocation:LearningLocation? {
        guard let course=model.selected,let state=reader.state,state.hasDocument,let kind=state.documentKind,kind=="note" || kind=="exercise" else{return nil}
        return LearningLocation(course:course,kind:kind,path:state.path,title:state.title)
    }
    private func openTarget(_ target:ReaderDocumentTarget,courseID:String) {
        reader.pendingOpen=(courseID,target)
        if reader.webView != nil,reader.loadedSourceID==courseID,reader.state?.hasDocument==true {
            reader.open(target)
            reader.pendingOpen=nil
        }
    }
    private func openStudy(reviewID:UUID?=nil){
        selectedNoteID=nil
        self.reviewID=reviewID
        studyPresented=true
    }
    private func startReview(_ id:UUID){openStudy(reviewID:id)}
    private func openPDF(_ file:LocalPDF){
        pdfLibrary.markOpened(file)
        selectedPDF=pdfLibrary.files.first(where:{$0.id==file.id}) ?? file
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
    private func handleURL(_ url: URL) {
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
        assistantTasks.visibleKind = assistantPanel ? (assistantTab == .ask ? .ask : assistantTab == .agent ? .agent : nil) : nil
        assistantTasks.visibleAgentID = assistantTasks.visibleKind == .agent ? agentSessions.selectedID : nil
        ApprovalCenter.shared.showPendingAgentApproval()
    }

    private func openAssistantTask(_ destination: AssistantTaskDestination) {
        switch destination.kind {
        case .ask:
            ai.restoreHomeConversation()
            guard ai.homeConversation?.id == destination.id else { return }
            openAssistant(.ask)
        case .agent:
            guard let session = agentSessions.conversations.first(where: { $0.id == destination.id }), session.archivedAt == nil else { return }
            agentSessions.select(destination.id)
            openAgent()
        case .weeklyPaper:
            guard let run=ai.weeklyPapers.runs.first(where:{$0.id==destination.id}),!run.questions.isEmpty else {tab = .home;return}
            weeklyPaper=run
        }
        assistantTasks.acknowledge(destination)
    }

    private func openAssistant(_ tab:AssistantTab) {
        assistantTab=tab
        assistantPanel=true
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
        glossaryCatalog=try? CourseGlossary.decodeCatalog(data)
    }
    private func openGlossary(_ selected:[String]=[]) {
        guard let catalog=glossaryCatalog else { model.issue="当前课程没有术语库。";return }
        glossaryPresentation=GlossaryPresentation(catalog:catalog,courseID:model.selected?.id ?? "",selected:selected)
    }
    private var courseGlossary: CourseGlossaryContext? {
        guard let data=model.snapshot?.course.indices["glossary.json"] else { return nil }
        return try? CourseGlossaryContext(data:data,courseID:model.selected?.id ?? "",mode:glossaryMode) { target in
            reference=nil
            open(target)
        }
    }
    private func open(_ target:ReaderDocumentTarget) {
        if sizeClass == .regular { tab = .home }
        openStudy()
        if let course=model.selected {openTarget(target,courseID:course.id)}
    }

}


private struct StudyScreenLazy: View {
    @Binding var presented: Bool
    let content: () -> AnyView

    var body: some View {
        if presented { content() } else { EmptyView() }
    }
}
