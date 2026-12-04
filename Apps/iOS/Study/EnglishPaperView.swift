import SwiftUI
import LearningCore

struct EnglishPaperView: View {
    @ObservedObject var workspace: EnglishPaperWorkspace
    let attemptID: UUID
    let initialQuestionID: String?
    @EnvironmentObject private var ai: AIWorkspace
    @EnvironmentObject private var model: ReaderModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    @ObservedObject private var tasks = AssistantBackgroundTasks.shared
    @State private var selection = 0
    @State private var questionJump: UUID?
    @State private var browse = false
    @State private var showMaterial = true
    @State private var submission: Submission?
    @State private var issue: String?
    @State private var renderer = ExercisePDFRenderer()
    @State private var pdf: ExportedExercise?
    @State private var exporting = false
    @State private var phraseHints: [String: String] = [:]
    @State private var translation: EnglishReadingTranslation.Material?
    private enum ScrollAnchor { case question }
    private enum Submission { case part(String), all }

    var body: some View {
        Group {
            if let attempt = workspace.attempt(attemptID), attempt.paper.questions.indices.contains(selection) {
                let question = attempt.paper.questions[selection]
                let material = attempt.paper.material(for: question.section, blanks: filledBlanks(attempt, sectionID: question.section.id))
                if sizeClass == .regular, let material {
                    HStack(spacing: 0) {
                        ScrollView { materialContent(attempt, section: question.section, text: material).padding(24) }
                            .id(question.section.materialID)
                            .frame(maxWidth: .infinity)
                        Divider()
                        questionScroll(attempt, question: question, material: nil).frame(maxWidth: .infinity)
                    }
                } else {
                    questionScroll(attempt, question: question, material: material)
                }
            } else {
                ContentUnavailableView("找不到试卷", systemImage: "doc.text")
            }
        }
        .navigationTitle(workspace.attempt(attemptID)?.paper.title ?? "英语试卷")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("题号列表", systemImage: "list.number") { browse = true }
                    NavigationLink(value: EnglishPaperRoute.report(attemptID)) { Label("本次报告", systemImage: "chart.bar.xaxis") }
                    if let attempt = workspace.attempt(attemptID), attempt.paper.questions.indices.contains(selection) {
                        let question = attempt.paper.questions[selection]
                        if attempt.paper.contentMode == .practice, attempt.editable(question),
                           question.item.kind != .readingResponse, let part = attempt.paper.part(for: question) {
                            let target = Submission.part(part.id)
                            Button("核对本题或题组", systemImage: "checkmark.circle") { submit(target) }
                                .disabled(unanswered(attempt, target: target) > 0)
                        }
                    }
                    Section("打印试卷") {
                        Button("仅题面") { export(answerSpace: false, answers: false) }
                        Button("题面与答题区") { export(answerSpace: true, answers: false) }
                        Button("题面与答案附录") { export(answerSpace: false, answers: true) }
                    }
                    Button("单独导出答案") { export(answerSpace: false, answers: true, solutionsOnly: true) }
                } label: {
                    if exporting { ProgressView() } else { Label("试卷操作", systemImage: "ellipsis.circle").labelStyle(.iconOnly).appMenuIcon() }
                }
                .disabled(exporting)
            }
        }
        .background { ExerciseRenderHost(renderer: renderer).frame(width: 1, height: 1).accessibilityHidden(true) }
        .sheet(item: $pdf) { ExercisePDFPreview(url: $0.url) }
        .sheet(isPresented: $browse) { indexSheet }
        .fullScreenCover(item: $translation) { EnglishReadingTranslation(material: $0) }
        .task(id: attemptID) { await readPhraseHints() }
        .confirmationDialog("交卷", isPresented: Binding(get: { submission != nil }, set: { if !$0 { submission = nil } }), presenting: submission) { target in
            Button("确认交卷") { submit(target) }
                .disabled(workspace.attempt(attemptID).map { unanswered($0, target: target) > 0 } ?? true)
            Button("返回补答", role: .cancel) {}
        } message: { target in
            if let attempt = workspace.attempt(attemptID) {
                let count = unanswered(attempt, target: target)
                Text(count > 0 ? "还有 \(count) 题未作答。请返回补答。" : "提交后作答将锁定，是否确认？")
            }
        }
        .alert("英语作答", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(issue ?? "") }
        .onAppear {
            if let attempt = workspace.attempt(attemptID),
               let target = initialQuestionID ?? attempt.selectedQuestionID,
               let first = attempt.paper.questions.firstIndex(where: { $0.id == target }),
               first != 0 || initialQuestionID != nil {
                selectQuestion(first)
            }
            startVisiblePart()
        }
        .onChange(of: selection) { _, _ in startVisiblePart() }
    }

    private func selectQuestion(_ index: Int) {
        selection = index
        questionJump = UUID()
    }

    private func filledBlanks(_ attempt: EnglishAttempt, sectionID: String) -> [String: String] {
        var filled: [String: String] = [:]
        for entry in attempt.paper.questions where entry.section.id == sectionID && entry.item.kind == .bankChoice {
            if let chosen = attempt.responses[entry.id], let label = attempt.displayChoiceTitle(chosen, for: entry) {
                filled[entry.id] = "(\(entry.number)) **\(label)**"
            }
        }
        return filled
    }

    private func questionScroll(_ attempt: EnglishAttempt, question: EnglishPaper.Question, material: String?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let instructions = attempt.paper.instructions, selection == 0 {
                        EnglishMarkdown(text: instructions).font(.callout).foregroundStyle(.secondary)
                    }
                    if let part = attempt.paper.part(for: question), attempt.paper.contentMode == .exam, attempt.paper.submissionParts.count > 1 {
                        LabeledContent(part.title, value: part.minutes.map { "\($0) 分钟" } ?? "")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Text(question.section.title).font(.title2.bold())
                    if let instructions = question.section.instructions {
                        EnglishMarkdown(text: instructions).font(.callout).foregroundStyle(.secondary)
                    }
                    if let material {
                        DisclosureGroup("阅读材料", isExpanded: $showMaterial) {
                            materialContent(attempt, section: question.section, text: material).padding(.top, 10)
                        }
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 14) {
                        LabeledContent("第 \(question.number) 题", value: question.item.kind.title + " · \(question.item.points) 分")
                            .font(.subheadline.weight(.semibold))
                        EnglishMarkdown(text: prompt(question))
                    }
                    .padding(.top, 8)
                    .id(ScrollAnchor.question)

                    Group {
                        if attempt.editable(question) {
                            editor(attempt, question: question)
                            Toggle("这题是猜的", isOn: Binding(get: { workspace.attempt(attemptID)?.guesses.contains(question.id) == true },
                                                               set: { value in perform { try $0.markGuess(question.id, value) } }))
                                .font(.subheadline)
                        } else {
                            feedback(attempt, question: question)
                        }
                    }
                    .id(question.id)
                }
                .padding(20)
                .frame(maxWidth: 680)
            }
            .onChange(of: question.section.materialID) { _, _ in showMaterial = true }
            .onChange(of: questionJump, initial: true) { _, request in
                if request != nil { proxy.scrollTo(ScrollAnchor.question, anchor: .top) }
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { questionBar(attempt, question: question) }
        }
    }

    private func materialContent(_ attempt: EnglishAttempt, section: EnglishPaper.Section, text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if attempt.isComplete,
               let original = attempt.paper.material(for: section, blanks: Dictionary(uniqueKeysWithValues: section.items.compactMap { item in
                   guard let correct = item.correctChoiceID,
                         let choice = section.choices?.first(where: { $0.id == correct }) else { return nil }
                   return (item.id, choice.text ?? choice.label)
               })), !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("翻译全文", systemImage: "character.bubble") {
                    translation = .init(title: section.title, source: original)
                }
                .buttonStyle(.bordered)
            }
            if let (illustration, alt) = attempt.paper.illustration(for: section), let picture = UIImage(data: illustration.data) {
                Image(uiImage: picture).resizable().scaledToFit().frame(maxHeight: 430).accessibilityLabel(alt)
            }
            EnglishMarkdown(text: text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func editor(_ attempt: EnglishAttempt, question: EnglishPaper.Question) -> some View {
        let answer = response(question.id)
        if !question.choices.isEmpty {
            let used = question.item.kind == .bankChoice && question.section.reuseChoices == false ?
                Dictionary(uniqueKeysWithValues: attempt.paper.questions.filter { $0.section.id == question.section.id && $0.item.kind == .bankChoice && $0.id != question.id }.compactMap {
                    entry in attempt.responses[entry.id].map { ($0, entry.number) }
                }) : [:]
            VStack(spacing: 8) {
                ForEach(attempt.displayChoices(for: question)) { choice in
                    Button {
                        answer.wrappedValue = choice.id == answer.wrappedValue ? "" : choice.id
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: choice.id == answer.wrappedValue ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(.tint)
                            Text(choice.label).fontWeight(.semibold)
                            if let text = choice.text { EnglishMarkdown(text: text) }
                            Spacer(minLength: 0)
                            if let number = used[choice.id] { Text("第 \(number) 题").font(.caption) }
                        }
                        .foregroundStyle(.primary)
                        .padding(12)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .background(choice.id == answer.wrappedValue ? AppTheme.accent.opacity(0.13) : Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(choice.id == answer.wrappedValue ? [.isSelected] : [])
                    .disabled(used[choice.id] != nil)
                }
            }
        } else if question.item.kind.extended {
            TextEditor(text: answer)
                .frame(minHeight: 160)
                .padding(6)
                .background(.background, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(.quaternary))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityLabel("英文作答")
            let count = EnglishWordCount.count(answer.wrappedValue)
            if let min = question.item.minWords, let max = question.item.maxWords {
                Text("\(count) 词 · 要求 \(min)–\(max) 词").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("\(count) 词").font(.caption).foregroundStyle(.secondary)
            }
            EnglishWritingPhotos(workspace: workspace, attemptID: attemptID, questionID: question.id, answer: answer)
        } else {
            TextField("填写完整答案", text: answer)
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }

    @ViewBuilder
    private func feedback(_ attempt: EnglishAttempt, question: EnglishPaper.Question) -> some View {
        let answer = attempt.responses[question.id] ?? ""
        let result = attempt.results.first(where: { $0.questionID == question.id })
        LabeledContent("你的作答", value: answer.isEmpty ? "未答" : attempt.displayChoiceTitle(answer, for: question) ?? answer)
        if question.item.kind.extended, !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let isReading = question.item.kind == .readingResponse
            let readingQuestions = isReading ? attempt.paper.questions.filter {
                $0.item.kind == .readingResponse && $0.section.materialID == question.section.materialID
            } : []
            let taskIndex = (readingQuestions.first?.number ?? question.number) - 1
            let waitingForGroup = readingQuestions.contains { attempt.editable($0) }
            let task = tasks.activities.first {
                $0.destination.kind == .englishReview && $0.destination.id == attemptID && $0.destination.selection == taskIndex
            }
            if task?.state.isActive == true {
                ProgressView(isReading ? "正在批改这篇阅读的作答" : "正在批改")
            }
            if let grade = attempt.grades[question.id]?.last {
                Label("AI 练习批改 · \(grade.points) / \(question.item.points) 分", systemImage: "sparkles").font(.headline)
                Text("评分依据与改法").font(.caption).foregroundStyle(.secondary)
                ForEach(grade.dimensions, id: \.id) { rating in
                    let label = question.item.rubric?.first(where: { $0.id == rating.id })?.label ?? rating.id
                    VStack(alignment: .leading, spacing: 5) {
                        Text("\(label) · \(rating.score) 分").font(.subheadline.bold())
                        if let quote = rating.quote { Text("“" + quote + "”").italic().textSelection(.enabled) }
                        EnglishMarkdown(text: rating.feedback)
                    }
                }
                Label("下一步练习", systemImage: "arrow.right.circle")
                    .font(.caption).foregroundStyle(.secondary)
                EnglishMarkdown(text: grade.nextStep).font(.callout)
            }
            if let issue = task?.issue { Text(issue).font(.caption).foregroundStyle(.secondary) }
            if let task, task.state == .waitingForNetwork {
                Button("继续批改", systemImage: "arrow.clockwise") { tasks.resume(task.destination) }
                    .buttonStyle(.bordered)
                    .disabled(!tasks.canResume(task.destination))
            } else if waitingForGroup {
                Text("提交这篇阅读的全部作答后批改。").font(.footnote).foregroundStyle(.secondary)
            } else if task?.state.isActive != true {
                Button(isReading ? "批改这篇阅读" : (attempt.grades[question.id] == nil ? "AI 批改" : "重新批改"), systemImage: "sparkles") {
                    workspace.grade(question, in: attemptID, ai: ai)
                }.buttonStyle(.bordered)
            }
        } else if let result, let earned = result.earned {
            let correct = result.status == .correct
            Label("\(earned) / \(result.possible) 分", systemImage: correct ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(correct ? Color.green : .secondary)
        }
        if let reference = question.item.correctChoiceID.flatMap({ attempt.displayChoiceTitle($0, for: question) }) ?? question.reference {
            Text(question.item.kind.extended ? "参考示例" : "正确答案").font(.headline)
            EnglishMarkdown(text: reference)
        }
        if let explanation = question.item.explanation { EnglishMarkdown(text: explanation) }
    }

    private func questionBar(_ attempt: EnglishAttempt, question: EnglishPaper.Question) -> some View {
        HStack(spacing: 8) {
            Button("上一题", systemImage: "chevron.left") { selectQuestion(selection - 1) }
                .labelStyle(.iconOnly).disabled(selection == 0)
            Button("\(question.number)/\(attempt.paper.questions.count)") { browse = true }
                .font(.subheadline.monospacedDigit())
                .lineLimit(1)
                .fixedSize()
            Button("下一题", systemImage: "chevron.right") { selectQuestion(selection + 1) }
                .labelStyle(.iconOnly).disabled(selection + 1 >= attempt.paper.questions.count)
            Spacer(minLength: 4)
            if !attempt.isComplete {
                let remaining = attempt.unansweredQuestions
                if let next = remaining.first {
                    Button { selectQuestion(next.number - 1) } label: {
                        Text("余 \(remaining.count) 题")
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .accessibilityLabel("还有 \(remaining.count) 题未答，跳到第 \(next.number) 题")
                }
                Button { submission = .all } label: {
                    Text("提交全部").lineLimit(1).minimumScaleFactor(0.85)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!remaining.isEmpty)
            } else {
                NavigationLink(value: EnglishPaperRoute.report(attemptID)) {
                    Text("报告").lineLimit(1)
                }
                .buttonStyle(.bordered)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial)
    }

    private var indexSheet: some View {
        NavigationStack {
            List {
                if let attempt = workspace.attempt(attemptID) {
                    ForEach(attempt.paper.documentParts) { part in
                        Section(part.title) {
                            ForEach(attempt.paper.questions.filter { part.sectionIDs.contains($0.section.id) }) { question in
                                Button {
                                    selectQuestion(question.number - 1)
                                    browse = false
                                } label: {
                                    LabeledContent("第 \(question.number) 题 · " + question.item.kind.title,
                                                   value: attempt.responses[question.id] == nil ? "未答" : attempt.guesses.contains(question.id) ? "猜的" : "已答")
                                }.foregroundStyle(.primary)
                            }
                        }
                    }
                }
            }.navigationTitle("题号列表")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { browse = false } } }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled()
    }

    private func response(_ questionID: String) -> Binding<String> {
        Binding(get: { workspace.attempt(attemptID)?.responses[questionID] ?? "" },
                set: { value in perform { try $0.answer(value, to: questionID) } })
    }

    private func perform(_ edit: (inout EnglishAttempt) throws -> Void) {
        do { try workspace.update(attemptID, edit) }
        catch { issue = error.localizedDescription }
    }

    private func startVisiblePart() {
        if let attempt = workspace.attempt(attemptID), attempt.paper.questions.indices.contains(selection) {
            let question = attempt.paper.questions[selection]
            perform { try $0.visit(question.id) }
        }
    }

    private func prompt(_ question: EnglishPaper.Question) -> String {
        let original = question.item.prompt
        guard question.item.kind == .textEntry, let hint = phraseHints[question.id],
              let blank = original.range(of: #"_{3,}"#, options: .regularExpression) else { return original }
        var result = original
        result.insert(contentsOf: " (" + hint + ")", at: blank.upperBound)
        return result
    }

    private func readPhraseHints() async {
        guard let attempt = workspace.attempt(attemptID),
              let course = model.library.sources.first(where: { $0.learningKey == attempt.courseKey }) else { return }
        do {
            let snapshot = try await model.agentSnapshot(courseID: course.id)
            let paper = attempt.paper
            let hints = try await BackgroundWork.run {
                try EnglishQuizReview.catalog(in: snapshot.course).values.lazy
                    .map { $0.phraseHints(for: paper) }.first(where: { !$0.isEmpty }) ?? [:]
            }
            try Task.checkCancellation()
            phraseHints = hints
        } catch is CancellationError {
        } catch {
            return
        }
    }

    private func unanswered(_ attempt: EnglishAttempt, target: Submission) -> Int {
        let questions = attempt.unansweredQuestions
        if case .part(let id) = target {
            return questions.filter { attempt.paper.part(for: $0)?.id == id }.count
        }
        return questions.count
    }

    private func submit(_ target: Submission) {
        do {
            var submitted = Set<String>()
            try workspace.update(attemptID) { attempt in
                switch target {
                case .all:
                    submitted = Set(try attempt.submitAll())
                case .part(let id):
                    submitted = Set(attempt.paper.questions.filter {
                        attempt.editable($0) && attempt.paper.part(for: $0)?.id == id
                    }.map(\.id))
                    try attempt.submit(id)
                }
            }
            try workspace.gradeSubmitted(submitted, in: attemptID, ai: ai)
        } catch { issue = error.localizedDescription }
    }

    private func export(answerSpace: Bool, answers: Bool, solutionsOnly: Bool = false) {
        guard let paper = workspace.attempt(attemptID)?.paper, !exporting else { return }
        exporting = true
        Task {
            defer { exporting = false }
            do {
                let content = solutionsOnly ? EnglishPaperPrint.solutions(paper) : EnglishPaperPrint.blocks(paper, answerSpace: answerSpace)
                let appendix = answers && !solutionsOnly ? EnglishPaperPrint.solutions(paper) : []
                let title = paper.title + (solutionsOnly ? " · 答案" : "")
                let print = try await renderer.compose(title: title, sections: content, answers: appendix)
                var style = ExercisePrintStyle()
                style.answerColumns = 1
                let data = try await renderer.export(print, header: true, footer: true, style: style)
                pdf = .init(url: try EnglishPaperPrint.file(data, title: title, ext: "pdf"))
            } catch { issue = error.localizedDescription }
        }
    }
}
