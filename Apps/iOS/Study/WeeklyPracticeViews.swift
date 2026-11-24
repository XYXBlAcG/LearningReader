import SwiftUI
import LearningCore
import PracticeCore
import AICore

struct WeeklyPracticeSettingsView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var journal: LearningJournal
    @ObservedObject var workspace: WeeklyPracticeWorkspace
    @EnvironmentObject private var ai: AIWorkspace
    @State private var enabled = false
    @State private var courseID = ""
    @State private var count = 5
    @State private var zoneID = TimeZone.current.identifier

    var body: some View {
        Form {
            Section("周日自习卷") {
                Toggle("周日打开时自动出卷", isOn: $enabled)
                Picker("课程", selection: $courseID) {
                    Text("请选择").tag("")
                    ForEach(model.library.sources) { Text($0.title).tag($0.id) }
                }
                Stepper("题量：\(count) 道", value: $count, in: 3...10)
                Picker("出卷时区", selection: $zoneID) {
                    ForEach(Array(Set(TimeZone.knownTimeZoneIdentifiers + [zoneID])).sorted(), id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.navigationLink)
                if let issue = workspace.issue { Text(issue).foregroundStyle(.red) }
            }
            Section {
                Button("保存设置") { apply() }
                    .disabled(courseID.isEmpty)
                Button("准备本期试卷") {
                    apply(manual: true)
                }
                .disabled(courseID.isEmpty || workspace.current?.state == .preparing)
            }
        }
        .navigationTitle("学习任务")
        .onAppear {
            if let task = workspace.task {
                enabled = task.enabled
                courseID = task.courseID
                count = task.count
                zoneID = task.timeZoneID
            } else {
                courseID = model.selected?.id ?? ""
            }
        }
    }

    private func apply(manual: Bool = false) {
        let current = workspace.task.flatMap { $0.courseID == courseID ? $0 : nil }
        var task = current ?? WeeklyPracticeTask(courseID: courseID, timeZoneID: zoneID)
        task.enabled = enabled
        task.count = count
        task.timeZoneID = zoneID
        workspace.configure(task)
        if workspace.issue == nil {
            workspace.check(model: model, ai: ai, journal: journal, automatic: !manual)
        }
    }
}

struct WeeklyPracticeCard: View {
    @ObservedObject var workspace: WeeklyPracticeWorkspace
    let onOpen: (WeeklyPracticeRun) -> Void
    let onRetry: () -> Void

    var body: some View {
        if let run = workspace.current {
            VStack(alignment: .leading, spacing: 10) {
                Label("周日自习卷", systemImage: "doc.text")
                    .font(.headline)
                switch run.state {
                case .preparing:
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("正在准备").foregroundStyle(.secondary)
                        Spacer()
                        Button("暂停") { workspace.cancel() }
                    }
                case .ready:
                    Button { onOpen(run) } label: {
                        LabeledContent {
                            Text("\(run.questions.count) 道题 · 打开")
                        } label: {
                            Text(run.period)
                            if run.mode == .course { Text("课程原题选编") }
                        }
                    }
                    .buttonStyle(.plain)
                case .waitingForNetwork, .retry:
                    if let issue = run.issue { Text(issue).font(.footnote).foregroundStyle(.secondary) }
                    HStack {
                        Button("继续准备", action: onRetry)
                        if !run.questions.isEmpty { Button("查看草稿") { onOpen(run) }.tint(.secondary) }
                    }
                }
            }
            .padding(16)
            .catalogCard()
        }
    }
}

struct WeeklyPracticePaperView: View {
    let run: WeeklyPracticeRun
    @ObservedObject var assessments: QuestionAssessmentWorkspace
    let onOpenSource: (StudySource) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selection: UUID?
    @State private var assessment: QuestionAssessmentReference?
    @State private var integral: IntegralQuestionContext?
    @State private var reveal = false
    @State private var includeAnswers = false
    @State private var export = false
    @State private var preview: ExportedExercise?
    @State private var issue: String?
    @State private var renderer = ExercisePDFRenderer()
    private let title = "周日自习卷"

    private var selected: WeeklyPracticeQuestion? {
        run.questions.first { $0.id == selection } ?? run.questions.first
    }

    var body: some View {
        NavigationStack {
            if let item = selected {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("题目", selection: $selection) {
                        ForEach(Array(run.questions.enumerated()), id: \.element.id) { index, question in
                            Text("第 \(index + 1) 题").tag(Optional(question.id))
                        }
                    }
                    .pickerStyle(.menu)
                    Text(item.reason).font(.footnote).foregroundStyle(.secondary)
                    if item.generated {
                        Label("AI 变式 · 答案待核对", systemImage: "sparkles").font(.caption).foregroundStyle(.secondary)
                    }
                    if let source = item.source?.source {
                        Button { onOpenSource(source) } label: {
                            Label(source.path, systemImage: "arrow.up.right")
                                .lineLimit(1)
                        }
                        .font(.caption)
                    }
                    if !item.evidenceIDs.isEmpty {
                        let matched = assessments.archive.records.filter { item.evidenceIDs.contains($0.id) }
                        DisclosureGroup("自评依据 · \(item.evidenceIDs.count) 次") {
                            ForEach(matched) { record in
                                LabeledContent(record.date.formatted(date: .abbreviated, time: .omitted), value: record.mastery.title)
                            }
                            if matched.isEmpty { Text("关联的自评已删除或尚未同步。").font(.caption).foregroundStyle(.secondary) }
                        }
                        .font(.footnote)
                    }
                    MarkdownContentView(markdown: reveal ? (item.answer.isEmpty ? "原课程未提供参考答案。" : item.answer) : item.question)
                        .id(item.id)
                    HStack {
                        Button(reveal ? "查看题目" : "显示答案") { reveal.toggle() }
                            .buttonStyle(.borderedProminent)
                        Spacer()
                        let context = IntegralQuestionContext(title: item.title, stem: item.question,
                                                              referenceAnswer: item.answer, assessment: reference(for: item))
                        if context.canVerify {
                            Button { integral = context } label: {
                                Image(systemName: QuestionActionIcon.verify.symbol)
                            }.buttonStyle(.bordered).accessibilityLabel("核验不定积分")
                        }
                        if let ref = reference(for: item) {
                            Button("作答自评", systemImage: "checkmark.circle") { assessment = ref }
                                .buttonStyle(.bordered)
                        }
                    }
                }
                .padding()
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button("导出题目 PDF") { includeAnswers = false; export = true }
                            Button("导出题目与答案 PDF") { includeAnswers = true; export = true }
                        } label: {
                            if export { ProgressView() }
                            else { Label("导出试卷", systemImage: "square.and.arrow.up") }
                        }
                        .disabled(export)
                    }
                }
                .background { ExerciseRenderHost(renderer: renderer).frame(width: 1, height: 1).accessibilityHidden(true) }
                .sheet(item: $integral) { IntegralVerificationView(context: $0) }
                .sheet(item: $assessment) { QuestionAssessmentView(reference: $0, workspace: assessments) }
                .sheet(item: $preview) { ExercisePDFPreview(url: $0.url) }
                .alert("导出试卷失败", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
                    Button("好", role: .cancel) {}
                } message: { Text(issue ?? "") }
                .onChange(of: selection, initial: true) {
                    if selection == nil { selection = run.questions.first?.id }
                    reveal = false
                }
                .task(id: export) { if export { await exportPDF() } }
            }
        }
    }

    private func reference(for item: WeeklyPracticeQuestion) -> QuestionAssessmentReference? {
        if !item.generated { return item.source }
        let source = StudySource(courseID: run.courseID, kind: "weeklyPaper", path: title + " " + run.period, anchor: item.id.uuidString,
                                 courseKey: item.source?.courseKey ?? run.courseID)
        return .init(source: source, title: item.title, question: item.question, basis: item.source.map(QuestionAssessmentReference.Basis.init))
    }

    private func exportPDF() async {
        defer { export = false }
        do {
            let paper = try await renderer.compose(run.questions, title: title + " " + run.period, answers: includeAnswers)
            let data = try await renderer.export(paper, header: false, footer: false, style: .init(tex: true))
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(paper.title + ".pdf")
            try data.write(to: file, options: .atomic)
            preview = .init(url: file)
        } catch is CancellationError {} catch { issue = error.localizedDescription }
    }
}
