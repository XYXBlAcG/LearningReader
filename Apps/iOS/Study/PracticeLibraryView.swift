import SwiftUI
import PracticeCore
import LearningCore
import AICore
import UniformTypeIdentifiers

struct PracticeLibraryView:View {
    let model: ReaderModel
    private let journal: LearningJournal
    private let classroom: ClassroomWorkspace
    let onReadingHistory: () -> Void
    let onChoiceBatch: ([PracticeItem]) -> Void
    let onChoiceSource: (StudySource) -> Void
    @State private var showingChoiceMistakes = false
    @State private var report = false
    @State private var sourceLabels:[String:String]=[:]
    @State private var sourceNames:[String:String]=[:]
    @EnvironmentObject private var toast: ToastCenter
    private var courseTitles: [String: String] {
        Dictionary(uniqueKeysWithValues: model.library.sources.map { ($0.id, $0.title) })
    }
    @EnvironmentObject private var practice:PracticeWorkspace
    @EnvironmentObject private var library:StudyWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var filter=0
    @State private var exporting=false
    @State private var search = ""
    @State private var course = ""
    @State private var kind = ""
    @State private var pendingExerciseRemoval: PracticeItem?
    init(model: ReaderModel, journal: LearningJournal, classroom: ClassroomWorkspace,
         onReadingHistory: @escaping () -> Void,
         onChoiceBatch: @escaping ([PracticeItem]) -> Void,
         onChoiceSource: @escaping (StudySource) -> Void) {
        self.model = model
        self.journal = journal
        self.classroom = classroom
        self.onReadingHistory = onReadingHistory
        self.onChoiceBatch = onChoiceBatch
        self.onChoiceSource = onChoiceSource
    }
    private var visible:[PracticeItem] {
        practice.items
            .filter { item in
                switch filter {
                case 0: return !item.isRemoved && item.subject == .general && item.scheduled && item.card.due <= Date()
                case 1: return !item.isRemoved && item.favorite
                case 2: return !item.isRemoved && item.mistake && item.choice == nil
                default: return item.isRemoved
                }
            }
            .filter { (course.isEmpty || $0.source?.courseID == course) && (kind.isEmpty || $0.kind == kind) }
            .filter { search.isEmpty || ($0.title + $0.question + ($0.source.map{sourceLabels[PracticeSourceLabels.key($0)] ?? $0.path} ?? "")).localizedCaseInsensitiveContains(search) }
            .sorted { $0.card.due < $1.card.due }
    }
    var body:some View {
        NavigationStack {
            List {
                Picker("范围",selection:$filter){Text("今日复习").tag(0);Text("收藏").tag(1);Text("错题集").tag(2);Text("已移除").tag(3)}.pickerStyle(.segmented)
                Picker("来源课程", selection: $course) {
                    Text("全部课程").tag("")
                    ForEach(model.library.sources) { source in
                        Text(source.title).tag(source.id)
                    }
                }
                Picker("类型", selection: $kind) { Text("全部").tag(""); Text("题目").tag("question"); Text("知识点").tag("knowledge"); Text("工具卡").tag("toolbox") }
                if filter == 2 {
                    let choiceMistakes = practice.items.filter {
                        $0.choice != nil && $0.mistake && !$0.isRemoved && (course.isEmpty || $0.source?.courseID == course)
                    }.count
                    if choiceMistakes > 0 {
                        Button {
                            showingChoiceMistakes = true
                        } label: {
                            LabeledContent("选择题错题", value: String(choiceMistakes))
                        }
                        .navigationDestination(isPresented: $showingChoiceMistakes) {
                            ChoiceMistakesView(courseTitles: courseTitles, initialCourse: course,
                                                onBatch: onChoiceBatch, onSource: onChoiceSource)
                        }
                    }
                }
                if filter == 0 {
                    Text("到期 \(visible.count) 题，每轮最多 \(practice.settings.dailyLimit) 题").foregroundStyle(.secondary)
                    if let id = practice.session?.current ?? visible.first?.id {
                        NavigationLink(practice.session?.current == nil ? "开始本轮" : "继续本轮") { PracticeDetailView(id: id, queue: visible.map(\.id)) }
                    } else {
                        emptyState
                    }
                } else if visible.isEmpty {
                    emptyState
                }
                ForEach(Array(visible.prefix(filter==0 ? practice.settings.dailyLimit : visible.count))){item in
                    NavigationLink{PracticeDetailView(id:item.id, queue: visible.map(\.id))}label:{
                        HStack(alignment:.firstTextBaseline,spacing:10){
                            VStack(alignment:.leading,spacing:4){
                                FormulaSummary(source:item.title).lineLimit(2)
                                if let source=item.source {
                                    Text([courseTitles[source.courseID], sourceNames[PracticeSourceLabels.key(source)] ?? PracticeSourceLabels.displayNameFallback(source)].compactMap{$0}.joined(separator:"："))
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer(minLength:6)
                            if let date=trailingDate(item) {
                                Text(date).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityElement(children:.combine)
                    .accessibilityLabel([item.title, item.source.map{sourceNames[PracticeSourceLabels.key($0)] ?? PracticeSourceLabels.displayNameFallback($0)}, trailingDate(item)].compactMap{$0}.joined(separator:"，"))
                    .contextMenu {
                        if item.isRemoved {
                            Button("恢复复习", systemImage: "arrow.uturn.backward") { practice.restoreReview(item) }
                        } else {
                            Button("不再复习", systemImage: "minus.circle", role: .destructive) { practice.removeFromReview(item) }
                            if item.source != nil {
                                Button("移除本练习全部复习", systemImage: "trash", role: .destructive) { pendingExerciseRemoval = item }
                            }
                        }
                        if let source=item.source {
                            Button("复制来源路径", systemImage: QuestionActionIcon.copy.symbol) {
                                UIPasteboard.general.string=source.path
                                toast.show("已复制来源路径", icon: QuestionActionIcon.copy.symbol)
                            }
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        if item.isRemoved {
                            Button("恢复") { practice.restoreReview(item) }.tint(AppTheme.accentText)
                        } else {
                            Button("不再复习", role: .destructive) { practice.removeFromReview(item) }
                        }
                    }
                }

            }.navigationTitle("学习记录")
            .task(id:(model.snapshot?.id ?? "")+practice.items.compactMap{$0.source.map{PracticeSourceLabels.key($0)}}.sorted().joined()) {
                var loaded:[String:String]=[:]
                var loadedNames:[String:String]=[:]
                for courseID in Set(practice.items.compactMap{$0.source?.courseID}) {
                    do {
                        let snapshot=try await model.agentSnapshot(courseID:courseID)
                        let (labels,names)=try await BackgroundWork.run{ (try PracticeSourceLabels.labels(snapshot:snapshot,courseID:courseID), try PracticeSourceLabels.displayNames(snapshot:snapshot,courseID:courseID)) }
                        try Task.checkCancellation()
                        loaded.merge(labels){_,new in new}
                        loadedNames.merge(names){_,new in new}
                    }catch is CancellationError{return}catch{}
                }
                sourceLabels=loaded
                sourceNames=loadedNames
            }
            .searchable(text: $search, prompt: "搜索题目或来源")
            .toolbar {
                ToolbarItem(placement:.cancellationAction){Button("完成"){dismiss()}}
                ToolbarItem(placement: .primaryAction) {
                    Menu("更多", systemImage: "ellipsis.circle") {
                        Button("阅读历史", systemImage: "clock", action: onReadingHistory)
                            .disabled(model.snapshot == nil)
                        Button("学习报告", systemImage: "chart.bar.xaxis") { report = true }
                        Button("导出摘要", systemImage: "square.and.arrow.up") { exporting = true }
                    }
                }
            }
            .sheet(isPresented: $report) { StudyReportHubView(model: model, journal: journal, classroom: classroom) }
            .fileExporter(isPresented:$exporting,document:StudyDataDocument(data:Data((practice.summary()+"\n\n## 已保存的 AI 讲解\n\n"+library.records.map{$0.title+"（"+$0.updatedAt.formatted()+"）"}.joined(separator:"\n")).utf8)),contentType:UTType(importedAs:"net.daringfireball.markdown"),defaultFilename:"知序学习摘要.md"){result in if case .failure(let error)=result {practice.issue=error.localizedDescription}}
            .alert("学习记录",isPresented:Binding(get:{practice.issue != nil},set:{if !$0 {practice.issue=nil}})){Button("知道了"){practice.issue=nil}}message:{Text(practice.issue ?? "")}
            .confirmationDialog("移除本练习全部复习？", isPresented: Binding(
                get: { pendingExerciseRemoval != nil }, set: { if !$0 { pendingExerciseRemoval = nil } }
            ), titleVisibility: .visible, presenting: pendingExerciseRemoval) { item in
                Button("全部移除", role: .destructive) { practice.removeExerciseFromReview(item) }
                Button("取消", role: .cancel) {}
            } message: { _ in
                Text("此练习来源下的所有题目都会移到“已移除”，之后可以逐项恢复。")
            }
        }
    }

    private func trailingDate(_ item: PracticeItem) -> String? {
        if filter == 0 {
            return "到期 " + item.card.due.formatted(date: .abbreviated, time: .omitted)
        }
        let answered = ([item.reviews.last?.date] + (item.choice?.attempts.map(\.date) ?? [])).compactMap { $0 }.max()
        return answered.map { "作答 " + $0.formatted(date: .abbreviated, time: .omitted) }
    }

    private var choiceMistakesForFilter: Int {
        practice.items.filter {
            $0.choice != nil && $0.mistake && !$0.isRemoved && (course.isEmpty || $0.source?.courseID == course)
        }.count
    }

    private var emptyState: some View {
        let searching = !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return Group {
            switch filter {
            case 0:
                StudyEmptyState(title: searching ? "没有匹配的题目" : "暂无到期题目",
                                systemImage: searching ? "magnifyingglass" : "checkmark.circle",
                                description: searching ? "换个关键词或清除筛选试试。" : "今天要复习的题目已经处理完了。")
            case 1:
                StudyEmptyState(title: searching ? "没有匹配的收藏" : "还没有收藏",
                                systemImage: searching ? "magnifyingglass" : "star",
                                description: searching ? "换个关键词或清除筛选试试。" : "在题目页收藏需要反复看的内容。")
            case 2:
                StudyEmptyState(title: searching ? "没有匹配的错题" : choiceMistakesForFilter > 0 ? "这里没有普通错题" : "还没有错题",
                                systemImage: searching ? "magnifyingglass" : (choiceMistakesForFilter > 0 ? "exclamationmark.circle" : "checkmark.circle"),
                                description: searching ? "换个关键词或清除筛选试试。" : choiceMistakesForFilter > 0 ? "选择题错题可在上方查看。" : "练习中的错题会自动收集到这里。")
            default:
                StudyEmptyState(title: searching ? "没有匹配的内容" : "没有已移除的内容",
                                systemImage: searching ? "magnifyingglass" : "trash",
                                description: searching ? "换个关键词或清除筛选试试。" : "从复习中移除的题目会保留在这里，方便恢复。")
            }
        }
    }
}
