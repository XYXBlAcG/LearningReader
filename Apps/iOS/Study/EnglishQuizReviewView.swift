import SwiftUI
import LearningCore
import PracticeCore
import AICore
import AVFoundation

struct EnglishQuizReviewLibrary: View {
    let source: CourseSource
    @Binding var incoming: EnglishQuizIncoming?
    let open: (String) -> Void
    @EnvironmentObject private var model: ReaderModel
    @EnvironmentObject private var practice: PracticeWorkspace
    @EnvironmentObject private var toast: ToastCenter
    @State private var reviews: [String: EnglishQuizReview] = [:]
    @State private var localFiles: [CourseLocalFile] = []
    @State private var pending: EnglishQuizImport?
    @State private var importing = false
    @State private var loading = true
    @State private var working = false
    @State private var issue: String?
    @State private var confirmation: CourseLocalFile?
    @State private var sharedEntries: [EnglishQuizShareInbox.Entry] = []
    @State private var previewingSharedEntry: EnglishQuizShareInbox.Entry?

    var body: some View {
        List {
            if loading {
                ProgressView("正在读取课文")
            } else if reviews.isEmpty {
                ContentUnavailableView("还没有课文", systemImage: "text.book.closed",
                                       description: Text("可导入 ChatGPT 生成的 Markdown 复习包。"))
            }
            if !loading {
                EnglishVocabularyActions(lessons: reviews, source: source)
            }
            if let issue { Text(issue).foregroundStyle(.red).textSelection(.enabled) }
            if !sharedEntries.isEmpty {
                Section("分享待导入") {
                    ForEach(sharedEntries) { entry in
                        Button {
                            Task {
                                do {
                                    let data = try await BackgroundWork.run { try EnglishQuizShareInbox.appInbox.load(entry) }
                                    await preview(data, sharedEntry: entry)
                                } catch { issue = error.localizedDescription }
                            }
                        } label: {
                            Label(entry.name, systemImage: "square.and.arrow.down")
                        }
                        .disabled(working)
                        .swipeActions {
                            Button("移除", role: .destructive) {
                                do {
                                    try EnglishQuizShareInbox.appInbox.remove(entry)
                                    sharedEntries.removeAll { $0.id == entry.id }
                                } catch { issue = error.localizedDescription }
                            }
                        }
                    }
                }
            }
            ForEach(reviews.sorted { $0.value.title.localizedStandardCompare($1.value.title) == .orderedAscending }, id: \.key) { path, review in
                Button {
                    open(path)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(review.title).font(.headline)
                        Text("\(review.entries.count) 个词与搭配 · \(review.quizzes.count) 套 Quiz")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            let drafts = localFiles.filter { file in reviews[file.path] != nil && !file.submitted }
            if !drafts.isEmpty {
                Section("本地待提交") {
                    ForEach(drafts) { file in
                        Button {
                            confirmation = file
                        } label: {
                            Label(reviews[file.path]?.title ?? file.path, systemImage: "arrow.up.circle")
                        }
                        .disabled(working)
                    }
                }
            }
        }
        .navigationTitle("课文复习")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("导入 Markdown", systemImage: "plus") { importing = true }.disabled(working)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [EnglishQuizImport.documentType, .plainText]) { result in
            Task {
                do {
                    let url = try result.get()
                    let data = try await BackgroundWork.run { try EnglishQuizImport.load(url) }
                    await preview(data)
                } catch { issue = error.localizedDescription }
            }
        }
        .task {
            await reload()
            if let request = incoming {
                incoming = nil
                await preview(request.data, sharedEntry: request.sharedEntry)
            }
        }
        .fullScreenCover(item: $pending) { input in
            NavigationStack {
                List {
                    LabeledContent("课文", value: input.review.title)
                    LabeledContent("词汇与搭配", value: String(input.review.entries.count))
                    LabeledContent("Quiz", value: String(input.review.quizzes.count))
                    if input.previous != nil {
                        Text("保存会修订已有课文。已完成的 Quiz 和词汇复习记录会保留。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let issue { Text(issue).foregroundStyle(.red) }
                    Section("复习内容") {
                        ForEach(input.review.entries) { Text($0.term + " · " + $0.meaning) }
                    }
                }
                .navigationTitle("预览复习包")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { pending = nil }.disabled(working)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(working ? "正在保存…" : "保存到课程") {
                            Task { await save(input) }
                        }.disabled(working)
                    }
                }
                .interactiveDismissDisabled(working)
            }
        }
        .confirmationDialog("提交到 GitHub", isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }), titleVisibility: .visible, presenting: confirmation) { file in
            Button("提交复习包") {
                Task {
                    working = true
                    defer { working = false }
                    do {
                        try await model.submitLocalCourseFile(file, source: source)
                        await reload()
                        toast.show("已提交复习包")
                    } catch { issue = error.localizedDescription }
                }
            }
        } message: { _ in Text(source.repository?.fullName ?? source.title) }
    }

    private func reload() async {
        defer { loading = false }
        do {
            sharedEntries = try await BackgroundWork.run { try EnglishQuizShareInbox.appInbox.pending() }
            let snapshot = try await model.agentSnapshot(courseID: source.id)
            reviews = try await BackgroundWork.run { try EnglishQuizReview.catalog(in: snapshot.course) }
            localFiles = try await model.localCourseFiles(source)
            let cards = practice.items.filter { $0.kind == "vocabulary" && $0.source?.courseKey == source.learningKey }
            let recalls = cards.compactMap { item -> RecallExercise? in
                guard let origin = item.source,
                      let entry = reviews[origin.path]?.entries.first(where: { $0.id == origin.anchor }) else { return nil }
                let recall = entry.recall(path: origin.path, source: source)
                return recall.title == item.title && recall.question == item.question && recall.answer == item.answer ? nil : recall
            }
            practice.saveVocabulary(recalls, enroll: false)
        } catch { issue = error.localizedDescription }
    }

    private func preview(_ data: Data, sharedEntry: EnglishQuizShareInbox.Entry? = nil) async {
        issue = nil
        working = true
        defer { working = false }
        do {
            let snapshot = try await model.agentSnapshot(courseID: source.id)
            pending = try await BackgroundWork.run { try EnglishQuizImport(data: data, course: snapshot.course) }
            previewingSharedEntry = sharedEntry
        } catch { issue = error.localizedDescription }
    }

    private func save(_ input: EnglishQuizImport) async {
        working = true
        defer { working = false }
        do {
            try await model.saveEnglishQuizReview(input, source: source)
            if let entry = previewingSharedEntry {
                do { try await BackgroundWork.run { try EnglishQuizShareInbox.appInbox.remove(entry) } }
                catch { toast.show("已保存课文，分享队列未能清理", icon: "exclamationmark.circle") }
            }
            previewingSharedEntry = nil
            pending = nil
            await reload()
            toast.show("已保存到课程")
        } catch { issue = error.localizedDescription }
    }
}

struct EnglishQuizLessonDestination: View {
    let path: String
    let source: CourseSource
    let open: (EnglishPaper, Bool) -> Void
    @EnvironmentObject private var model: ReaderModel
    @State private var review: EnglishQuizReview?
    @State private var issue: String?
    @State private var request = UUID()

    var body: some View {
        Group {
            if let review {
                EnglishQuizLesson(review: review, path: path, source: source, open: open)
            } else if let issue {
                ContentUnavailableView {
                    Label("无法打开课文", systemImage: "exclamationmark.circle")
                } description: {
                    Text(issue)
                } actions: {
                    Button("重试") { request = UUID() }.buttonStyle(.bordered)
                }
            } else {
                ProgressView("正在读取课文")
            }
        }
        .task(id: request) {
            issue = nil
            do {
                let snapshot = try await model.agentSnapshot(courseID: source.id)
                let lesson = try await BackgroundWork.run { try EnglishQuizReview.catalog(in: snapshot.course)[path] }
                try Task.checkCancellation()
                guard let lesson else { throw ReaderError.course("这篇课文不在当前课程版本。请更新课程。") }
                review = lesson
            } catch is CancellationError {
            } catch { issue = error.localizedDescription }
        }
    }
}

struct EnglishQuizLesson: View {
    let review: EnglishQuizReview
    let path: String
    let source: CourseSource
    let open: (EnglishPaper, Bool) -> Void
    @EnvironmentObject private var practice: PracticeWorkspace
    @EnvironmentObject private var toast: ToastCenter
    @ObservedObject private var workspace = EnglishPaperWorkspace.shared

    private var evidence: [(EnglishQuizReview.Quiz.Target, EnglishAttempt.Result)] {
        review.quizzes.flatMap { quiz -> [(EnglishQuizReview.Quiz.Target, EnglishAttempt.Result)] in
            guard let attempt = workspace.attempts.first(where: {
                $0.courseKey == source.learningKey && $0.paper.id == quiz.id && $0.paper.revision == quiz.paper.revision && $0.isComplete
            }) else { return [] }
            return attempt.results.compactMap { result in quiz.targets[result.questionID].map { ($0, result) } }
        }
    }

    var body: some View {
        List {
            if let origin = review.source { Text(origin).font(.subheadline).foregroundStyle(.secondary) }
            EnglishVocabularyActions(lessons: [path: review], source: source)
            Section("做 Quiz") {
                ForEach(review.quizzes) { quiz in
                    HStack {
                        Button { open(quiz.paper, false) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(quiz.paper.title)
                                Text("\(quiz.paper.questions.count) 题 · 无计时")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        Menu {
                            Button("重新做一份") { open(quiz.paper, true) }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Quiz 操作")
                    }
                }
            }
            Section("本课记录") {
                let results = evidence
                ForEach(EnglishQuizReview.Quiz.Target.Skill.allCases, id: \.rawValue) { skill in
                    let matches = results.filter { $0.0.skill == skill }
                    LabeledContent(skill.title, value: matches.isEmpty ? "未测" : "\(matches.filter { $0.1.status == .correct }.count) / \(matches.count) 正确")
                }
                let wrong = Set(results.filter { $0.1.status == .incorrect }.map { $0.0.entryID })
                let needed = review.entries.filter { wrong.contains($0.id) }
                if !needed.isEmpty {
                    Text(needed.map(\.term).joined(separator: "、")).foregroundStyle(.secondary)
                    Button("把薄弱词条加入复习", systemImage: "plus.circle") {
                        practice.saveVocabulary(needed.map { $0.recall(path: path, source: source) }, enroll: true)
                        if let issue = practice.issue { toast.show(issue, icon: "exclamationmark.circle") }
                        else { toast.show("已安排 \(needed.count) 个词条") }
                    }
                }
                let tested = Set(results.map { $0.0.entryID })
                LabeledContent("考点覆盖", value: "\(tested.count) / \(review.entries.count)")
            }
        }
        .navigationTitle(review.title)
    }
}

extension EnglishQuizReview.Entry {
    func recall(path: String, source: CourseSource) -> RecallExercise {
        let origin = StudySource(courseID: source.id, kind: "exercise", path: path, anchor: id, courseKey: source.learningKey)
        let prompt = (cloze ?? example).replacingOccurrences(of: "{{answer}}", with: "_____")
        return .init(title: term, question: prompt, answer: [term, meaning, paraphrase, example].joined(separator: "\n\n"), source: origin)
    }
}
