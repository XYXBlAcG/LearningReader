import SwiftUI
import LearningCore
import PracticeCore

enum EnglishPaperRoute: Hashable {
    case attempt(UUID, questionID: String? = nil)
    case report(UUID? = nil)
    case reviews(courseID: String)
    case lesson(courseID: String, path: String)

    var reviewCourseID: String? {
        switch self {
        case .reviews(let id), .lesson(let id, _): id
        case .attempt, .report: nil
        }
    }
}

struct EnglishPaperPresentation: Identifiable {
    let id = UUID()
    var paper: EnglishPaper?
    var courseID: String?
    var courseKey: String?
    var attemptID: UUID?
    var questionID: String?
    var incomingQuiz: EnglishQuizIncoming?
    var quizReviewPath: String?
    var openReviews = false
}

struct EnglishPaperLibraryView: View {
    let presentation: EnglishPaperPresentation
    var onStartVocabulary: (([RecallExercise]) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: ReaderModel
    @EnvironmentObject private var toast: ToastCenter
    @ObservedObject private var workspace = EnglishPaperWorkspace.shared
    @ObservedObject private var tasks = AssistantBackgroundTasks.shared
    @AppStorage("selectedEnglishCourse") private var remembered = ""
    @State private var path: [EnglishPaperRoute] = []
    @State private var selection = ""
    @AppStorage("englishListSortNewest") private var sortNewest = true
    @State private var papers: [EnglishPaper] = []
    @State private var paperDates: [String: Date] = [:]
    @State private var issue: String?
    @State private var loading = false
    @State private var hasExerciseSection = false
    @State private var adding = false
    @State private var loaded = false
    @State private var refreshing = false
    @State private var generating: CourseSource?
    @State private var importing: CourseSource?
    @State private var showingCETLibrary = false
    @State private var generated: GeneratedEnglishPaper?
    @State private var pendingQuiz: EnglishQuizIncoming?
    @State private var clearTarget: ClearTarget?

    private struct ClearTarget: Identifiable {
        let paper: EnglishPaper
        let course: String
        var id: String { course + "#" + paper.id }
    }

    private var sources: [CourseSource] { model.library.sources.filter { $0.repository != nil } }
    private var source: CourseSource? { sources.first { $0.id == selection } }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                library
            }
            .navigationTitle("英语练习与试卷")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu("更多", systemImage: "ellipsis.circle") {
                        Picker("排序", selection: $sortNewest) {
                            Text("最新在前").tag(true)
                            Text("标题顺序").tag(false)
                        }
                        NavigationLink(value: EnglishPaperRoute.report()) { Label("个人报告", systemImage: "chart.bar.xaxis") }
                    }
                }
            }
            .navigationDestination(for: EnglishPaperRoute.self) { route in
                switch route {
                case .attempt(let id, let questionID):
                    EnglishPaperView(workspace: workspace, attemptID: id, initialQuestionID: questionID)
                case .report(let id):
                    EnglishPaperReportView(workspace: workspace, attemptID: id)
                case .reviews, .lesson:
                    if let id = route.reviewCourseID, let course = sources.first(where: { $0.id == id }) {
                        switch route {
                        case .reviews:
                            EnglishQuizReviewLibrary(source: course, incoming: $pendingQuiz, open: { location in
                                path.append(.lesson(courseID: id, path: location))
                            }, onStartVocabulary: onStartVocabulary)
                            .id(id)
                        case .lesson(_, let location):
                            EnglishQuizLessonDestination(path: location, source: course, open: { paper, fresh in
                                open(paper, course: course.learningKey, fresh: fresh)
                            }, onStartVocabulary: onStartVocabulary)
                        default:
                            EmptyView()
                        }
                    } else {
                        ContentUnavailableView("课程不可用", systemImage: "books.vertical",
                                               description: Text("请返回并重新选择英语课程。"))
                    }
                }
            }
            .sheet(isPresented: $adding) {
                AddCourseView(model: model, suggestedRepository: model.account == "XYXBlAcG" ? "XYXBlAcG/EnglishLearning" : "") { source in
                    if source.repository != nil { selection = source.id }
                    toast.show("课程已导入")
                }
            }
            .sheet(item: $generating) { source in
                EnglishPaperGeneratorView(source: source) { _ in toast.show("已开始生成试卷", icon: "sparkles") }
            }
            .sheet(item: $importing) { source in
                EnglishPaperImportView(source: source) { _ in
                    Task { await read(source) }
                }
            }
            .sheet(isPresented: $showingCETLibrary) {
                if let source {
                    CETPaperLibraryView(source: source) { _ in
                        Task { await read(source) }
                    }
                }
            }
            .sheet(item: $generated, onDismiss: {
                if let source { Task { await read(source) } }
            }) { draft in
                EnglishPaperDraftView(draft: draft)
            }
            .alert("英语试卷", isPresented: Binding(get: { issue != nil || workspace.issue != nil }, set: { if !$0 { issue = nil } })) {
                Button("完成") { if workspace.issue != nil { dismiss() } }
            } message: { Text(issue ?? workspace.issue ?? "") }
            .confirmationDialog("清空历史作答？", isPresented: Binding(get: { clearTarget != nil }, set: { if !$0 { clearTarget = nil } }),
                                titleVisibility: .visible, presenting: clearTarget) { target in
                Button("清空", role: .destructive) {
                    do {
                        let count = try workspace.removeAttempts(paperID: target.paper.id, courseKey: target.course)
                        toast.show(count > 0 ? "已清空 \(count) 次作答" : "没有需要清空的作答")
                    } catch { issue = error.localizedDescription }
                }
                Button("取消", role: .cancel) {}
            } message: { target in
                Text("会删除《\(target.paper.title)》在本课程内的全部作答记录，试卷本身不受影响。")
            }
        }
        .task {
            guard !loaded else { return }
            await model.start()
            guard !Task.isCancelled, !loaded else { return }
            loaded = true
            selection = presentation.courseID.flatMap { id in sources.contains(where: { $0.id == id }) ? id : nil }
                ?? (sources.contains(where: { $0.id == remembered }) ? remembered : "")
            if selection.isEmpty { selection = sources.first { $0.repository?.fullName.caseInsensitiveCompare("XYXBlAcG/EnglishLearning") == .orderedSame }?.id ?? "" }
            pendingQuiz = presentation.incomingQuiz
            if presentation.openReviews, source != nil, path.isEmpty {
                path = [.reviews(courseID: selection)]
            }
            if pendingQuiz != nil, !selection.isEmpty { path = [.reviews(courseID: selection)] }
            else if let id = presentation.attemptID { path = [.attempt(id, questionID: presentation.questionID)] }
            else if let location = presentation.quizReviewPath, !selection.isEmpty {
                path = [.lesson(courseID: selection, path: location)]
            }
            else if let paper = presentation.paper {
                let courseKey = presentation.courseKey ?? model.library.sources.first { $0.id == presentation.courseID }?.learningKey
                if let courseKey { open(paper, course: courseKey) }
                else { issue = "找不到这份试卷所属的课程。" }
            }
        }
        .task(id: selection) {
            papers = []
            hasExerciseSection = false
            guard let source else { loading = false; return }
            await read(source)
        }
        .onChange(of: selection) { _, selected in
            if (pendingQuiz != nil || presentation.openReviews), !selected.isEmpty, path.isEmpty { path = [.reviews(courseID: selected)] }
        }
        .modifier(AssistantResultHost())
    }

    private var library: some View {
        List {
            Section("英语仓库") {
                Picker("切换仓库", selection: $selection) {
                    Text("请选择").tag("")
                    ForEach(sources) { Text($0.title).tag($0.id) }
                }
                if let source {
                    LabeledContent("仓库", value: source.repository?.fullName ?? source.title)
                    if !loading && hasExerciseSection {
                        Button { generating = source } label: {
                            Label("新建试卷", systemImage: "plus")
                        }
                        .buttonStyle(PrimaryFillButtonStyle())
                        NavigationLink(value: EnglishPaperRoute.reviews(courseID: source.id)) {
                            Label("课文复习", systemImage: "text.book.closed")
                                .foregroundStyle(.primary)
                        }
                    }
                    Button(refreshing ? "正在检查更新…" : "更新试卷", systemImage: "arrow.clockwise") {
                        Task { await refresh(source) }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary)
                    .disabled(loading || refreshing)
                    if !loading && hasExerciseSection {
                        Button("导入试卷", systemImage: "square.and.arrow.down") { importing = source }
                            .buttonStyle(.plain)
                            .foregroundStyle(.primary)
                        Button("四六级真题库", systemImage: "graduationcap") { showingCETLibrary = true }
                            .buttonStyle(.plain)
                            .foregroundStyle(.primary)
                    }
                }
                Button("从 GitHub 导入", systemImage: "plus") { adding = true }
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary)
            }
            let jobs = tasks.activities.filter { $0.destination.kind == .englishGeneration }
            if !jobs.isEmpty {
                Section("出卷任务") {
                    ForEach(jobs.prefix(6)) { job in
                        Button {
                            do { generated = try AssistantResultStore.shared.load(GeneratedEnglishPaper.self, id: job.destination.id) }
                            catch { issue = job.issue ?? job.label }
                        } label: {
                            if job.state.isActive { HStack { ProgressView(); Text(job.label) } }
                            else { LabeledContent(job.detail ?? "英语试卷", value: job.state.rawValue) }
                        }
                        .disabled(job.state.isActive)
                    }
                }
            }
            if loading {
                ProgressView("正在读取试卷")
            } else if let source {
                if papers.isEmpty {
                    ContentUnavailableView("这个仓库还没有英语试卷", systemImage: "doc.text")
                } else {
                    Section("试卷") {
                        ForEach(orderedPapers) { paper in paperRow(paper, course: source.learningKey, date: paperDates[paper.id]) }
                        if workspace.attempts.contains(where: { $0.courseKey == "english-practice-samples" && papers.contains($0.paper) }) {
                            Button("关联旧内置试卷记录") {
                                do {
                                    let count = try workspace.associateLegacySamples(courseKey: source.learningKey, papers: papers)
                                    toast.show("已关联 \(count) 份作答")
                                } catch { issue = error.localizedDescription }
                            }
                        }
                    }
                }
            }
            if !workspace.attempts.isEmpty {
                Section("作答记录") {
                    ForEach(orderedAttempts) { attempt in
                        NavigationLink(value: EnglishPaperRoute.attempt(attempt.id)) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(attempt.paper.title)
                                Text([attempt.createdAt.formatted(date: .abbreviated, time: .shortened),
                                      attempt.onPaper ? "纸笔" : "在线", attempt.runMode.title,
                                      attempt.isComplete ? "已交卷" : "草稿"].joined(separator: "，"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func read(_ source: CourseSource, prepared: CourseSnapshot? = nil) async {
        loading = true
        defer { if selection == source.id && !Task.isCancelled { loading = false } }
        do {
            let snapshot: CourseSnapshot
            if let prepared { snapshot = prepared }
            else { snapshot = try await model.agentSnapshot(courseID: source.id) }
            let (catalog, lessons, dates) = try await BackgroundWork.run { () -> ([String: EnglishPaper], [String: EnglishQuizReview], [String: Date]) in
                let catalog = try EnglishPaper.catalog(in: snapshot.course)
                var dates: [String: Date] = [:]
                for (path, paper) in catalog {
                    guard let file = try? snapshot.documentURL(path: path),
                          let value = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { continue }
                    dates[paper.id] = value
                }
                return (catalog, try EnglishQuizReview.catalog(in: snapshot.course), dates)
            }
            try Task.checkCancellation()
            guard selection == source.id else { return }
            hasExerciseSection = snapshot.course.manifest.sections.contains { $0.kind == .exercise }
            var resolved: [String: Date] = [:]
            for (path, paper) in catalog {
                if let date = EnglishPaperDateStore.shared.resolved(paper.id, fallback: generatedDate(path: path) ?? dates[paper.id]) {
                    resolved[paper.id] = date
                }
            }
            paperDates = resolved
            papers = Array(catalog.values)
            if !papers.isEmpty || !lessons.isEmpty { remembered = source.id }
        } catch is CancellationError {
        } catch { if selection == source.id { issue = error.localizedDescription } }
    }

    private func generatedDate(path: String) -> Date? {
        let name = (path as NSString).lastPathComponent
        guard name.hasPrefix("ai-"), name.hasSuffix(".md"),
              let id = UUID(uuidString: String(name.dropFirst(3).dropLast(3))),
              let draft = try? AssistantResultStore.shared.load(GeneratedEnglishPaper.self, id: id) else { return nil }
        return draft.completedAt
    }

    private func refresh(_ source: CourseSource) async {
        refreshing = true
        defer { refreshing = false }
        do {
            let (prepared, updated) = try await model.refreshStoredCourse(source)
            guard source.id == selection else { return }
            await read(source, prepared: prepared)
            if issue == nil { toast.show(updated ? "英语试卷已更新" : "已经是最新试卷") }
        } catch { if selection == source.id { issue = error.localizedDescription } }
    }

    private var orderedPapers: [EnglishPaper] {
        guard sortNewest else { return papers.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } }
        return papers.sorted { left, right in
            let leftDate = paperDates[left.id] ?? .distantPast
            let rightDate = paperDates[right.id] ?? .distantPast
            if leftDate != rightDate { return leftDate > rightDate }
            return left.title.localizedStandardCompare(right.title) == .orderedAscending
        }
    }

    private var orderedAttempts: [EnglishAttempt] {
        guard sortNewest else { return workspace.attempts.sorted { $0.paper.title.localizedStandardCompare($1.paper.title) == .orderedAscending } }
        return workspace.attempts.sorted { $0.createdAt > $1.createdAt }
    }

    private func paperRow(_ paper: EnglishPaper, course: String, date: Date?) -> some View {
        HStack {
            Button { open(paper, course: course) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(paper.title).foregroundStyle(.primary)
                    HStack(spacing: 6) {
                        Text("\(paper.contentMode.title) \(paper.questions.count) 题")
                        if let date {
                            Text(date.formatted(date: .abbreviated, time: .omitted))
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu {
                Button("重新做一份", systemImage: "arrow.counterclockwise") { open(paper, course: course, fresh: true) }
                Button("练习模式", systemImage: "pencil.and.outline") { open(paper, course: course, fresh: true, mode: .practice) }
                Button("调试模式", systemImage: "ladybug") { open(paper, course: course, fresh: true, mode: .debug) }
                Button("录入纸笔作答", systemImage: "square.and.pencil") { open(paper, course: course, fresh: true, onPaper: true) }
                if workspace.attempts.contains(where: { $0.paper.id == paper.id && $0.courseKey == course }) {
                    Button("清空历史作答", systemImage: "trash", role: .destructive) {
                        clearTarget = ClearTarget(paper: paper, course: course)
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .appMenuIcon()
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("试卷操作")
        }
    }

    private func open(_ paper: EnglishPaper, course: String, fresh: Bool = false, onPaper: Bool = false,
                      mode: EnglishAttempt.Mode? = nil) {
        do {
            path.append(.attempt(try workspace.open(paper, courseKey: course, fresh: fresh, onPaper: onPaper, mode: mode)))
        } catch { issue = error.localizedDescription }
    }
}

struct EnglishMarkdown: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(text.components(separatedBy: "\n\n").enumerated()), id: \.offset) { _, paragraph in
                let trimmed = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    if trimmed.hasPrefix("#") {
                        let lines = trimmed.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                        let heading = lines[0].drop(while: { $0 == "#" || $0 == " " })
                        Text(heading).font(.headline)
                        if lines.count > 1 {
                            let body = String(lines[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                            if !body.isEmpty {
                                let value = (try? AttributedString(markdown: body, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(body)
                                Text(value).textSelection(.enabled)
                            }
                        }
                    } else {
                        let value = (try? AttributedString(markdown: trimmed, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(trimmed)
                        Text(value).textSelection(.enabled)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
