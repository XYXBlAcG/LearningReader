import SwiftUI
import LearningCore
import PracticeCore
import AICore

struct ScheduledStudySettingsView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var journal: LearningJournal
    @ObservedObject var workspace: WeeklyPracticeWorkspace
    let onOpen: (WeeklyPracticeRun) -> Void
    @EnvironmentObject private var ai: AIWorkspace
    @EnvironmentObject private var toast: ToastCenter
    @AppStorage(WeeklyPracticeWorkspace.homeVisibilityKey) private var showOnHome = true
    @State private var draft: StudySchedule?
    @State private var filter: StudySchedule.Kind?

    var body: some View {
        Form {
            Section {
                Toggle("在首页显示定时任务", isOn: $showOnHome)
                Button("新建定时任务", systemImage: "plus") {
                    draft = StudySchedule(courseID: model.selected?.id ?? model.library.sources.first?.id ?? "",
                                          kind: .mathPaper, timeZoneID: TimeZone.current.identifier)
                }
                if let issue = workspace.issue { Text(issue).font(.footnote).foregroundStyle(.secondary) }
            }
            Section("排程") {
                if workspace.schedules.isEmpty {
                    Text("暂无定时任务").foregroundStyle(.secondary)
                }
                ForEach(workspace.schedules) { schedule in
                    HStack {
                        Button { draft = schedule } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(schedule.kind.title).foregroundStyle(.primary)
                                Text(model.library.sources.first { $0.id == schedule.courseID }?.title ?? "课程已移除")
                                    .font(.caption).foregroundStyle(.secondary)
                                if let next = schedule.nextDate(after: .now) {
                                    Text((schedule.dayKey(next) ?? "") + " " + String(format: "%02d:%02d", schedule.hour, schedule.minute) + " · " + schedule.timeZoneID)
                                        .font(.caption).foregroundStyle(.secondary)
                                } else {
                                    Text("已暂停").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Menu {
                            Button("立即运行", systemImage: "play") { run(schedule) }
                                .disabled(workspace.runs.contains { $0.state == .preparing })
                            Button("跳过本期", systemImage: "forward.end") {
                                if workspace.skip(schedule) { toast.show("已跳过本期") }
                            }.disabled(!schedule.enabled || workspace.runs.contains { $0.taskID == schedule.id && $0.state == .preparing })
                            if !schedule.kind.isEnglish, let run = workspace.runs.first(where: { $0.taskID == schedule.id }), run.isLegacy {
                                Button("按本期另生成变式", systemImage: "doc.badge.plus") {
                                    _ = workspace.check(model: model, ai: ai, journal: journal, automatic: false,
                                                        schedule: schedule, replacement: run)
                                }.disabled(workspace.runs.contains { $0.state == .preparing })
                            }
                            Button(schedule.enabled ? "暂停排程" : "启用排程",
                                   systemImage: schedule.enabled ? "pause" : "play") {
                                var updated = schedule
                                updated.enabled.toggle()
                                if updated.enabled { updated.activationDay = updated.dayKey(.now) }
                                if workspace.configure(updated) { toast.show(updated.enabled ? "排程已启用" : "排程已暂停") }
                            }
                        } label: { Image(systemName: "ellipsis.circle").appMenuIcon().accessibilityLabel("任务操作") }
                        .buttonStyle(.borderless)
                    }
                }
            }
            if !workspace.runs.isEmpty {
                Section("生成历史") {
                    Picker("类型", selection: $filter) {
                        Text("全部").tag(StudySchedule.Kind?.none)
                        ForEach(StudySchedule.Kind.allCases) { Text($0.title).tag(Optional($0)) }
                    }
                    ForEach(workspace.runs.filter { filter == nil || $0.kind == filter }) { run in
                        ScheduledStudyRow(run: run, workspace: workspace, onOpen: onOpen) { resume(run) }
                    }
                }
            }
        }
        .navigationTitle("定时任务")
        .sheet(item: $draft) { schedule in
            ScheduledStudyEditor(value: schedule, courses: model.library.sources) { updated in
                var updated = updated
                let previous = workspace.schedules.first { $0.id == updated.id }
                if previous == nil || (previous?.enabled == false && updated.enabled) {
                    updated.activationDay = updated.dayKey(.now)
                }
                guard workspace.configure(updated) else { return false }
                toast.show("定时任务已保存")
                workspace.check(model: model, ai: ai, journal: journal, automatic: true)
                return true
            }
        }
    }

    private func run(_ schedule: StudySchedule) {
        if let pending = workspace.runs.first(where: { $0.taskID == schedule.id }),
           [.waitingForNetwork, .retry].contains(pending.state) {
            resume(pending)
        } else if workspace.check(model: model, ai: ai, journal: journal, automatic: false, schedule: schedule) {
            toast.show("开始生成" + schedule.kind.title)
        } else if workspace.issue == nil {
            toast.show("本期已有记录")
        }
    }

    private func resume(_ run: WeeklyPracticeRun) {
        if workspace.check(model: model, ai: ai, journal: journal, automatic: false, retry: run) {
            toast.show("继续生成" + run.kind.title)
        }
    }
}

private struct ScheduledStudyEditor: View {
    @State var value: StudySchedule
    let courses: [CourseSource]
    let onSave: (StudySchedule) -> Bool
    @Environment(\.dismiss) private var dismiss

    private let days = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
    private var time: Binding<Date> {
        Binding(get: {
            Calendar.current.date(bySettingHour: value.hour, minute: value.minute, second: 0, of: .now) ?? .now
        }, set: {
            value.hour = Calendar.current.component(.hour, from: $0)
            value.minute = Calendar.current.component(.minute, from: $0)
        })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("生成内容") {
                    Picker("类型", selection: $value.kind) {
                        ForEach(StudySchedule.Kind.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("课程", selection: $value.courseID) {
                        if !courses.contains(where: { $0.id == value.courseID }) { Text("选择课程").tag(value.courseID) }
                        ForEach(courses) { Text($0.title).tag($0.id) }
                    }
                    if value.kind.isEnglish {
                        Picker("出题主题", selection: Binding(get: { value.randomEnglishTheme == true },
                                                             set: { value.randomEnglishTheme = $0 ? true : nil })) {
                            Text("指定主题").tag(false)
                            Text("随机不重复").tag(true)
                        }
                    }
                    if !value.kind.isEnglish || value.randomEnglishTheme != true {
                        TextField("范围或话题，留空按近期学习", text: $value.scope)
                    }
                    Picker("难度", selection: $value.difficulty) {
                        ForEach(["基础", "四级", "六级", "提高"], id: \.self) { Text($0) }
                    }
                    if value.kind.isEnglish {
                        ForEach(EnglishPaper.Item.Kind.allCases, id: \.self) { kind in
                            Stepper("\(kind.title) · \(value.englishCounts[kind.rawValue] ?? 0) 题",
                                    value: Binding(get: { value.englishCounts[kind.rawValue] ?? 0 }, set: { count in
                                        value.englishCounts[kind.rawValue] = count > 0 ? count : nil
                                    }), in: 0...(kind.extended ? 3 : 12))
                        }
                        Picker("题目关系", selection: Binding(get: { value.englishOrganization ?? .byKind },
                                                              set: { value.englishOrganization = $0 })) {
                            ForEach(EnglishPaperOrganization.allCases, id: \.self) { organization in
                                Text(organization.title).tag(organization)
                            }
                        }
                        Text((value.englishOrganization ?? .byKind).detail).font(.caption).foregroundStyle(.secondary)
                        Toggle("参考本课程的答题薄弱点", isOn: Binding(get: { value.englishPersonalized ?? true },
                                                                 set: { value.englishPersonalized = $0 }))
                    } else {
                        Stepper("题量 · \(value.count) 题", value: $value.count, in: value.kind.mathCountRange)
                    }
                }
                Section("重复") {
                    Button(value.weekdays.count == 7 ? "每天 · 已选" : "每天") { value.weekdays = Set(1...7) }
                    ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { day in
                        Toggle(days[day - 1], isOn: Binding(get: { value.weekdays.contains(day) }, set: { enabled in
                            if enabled { value.weekdays.insert(day) } else { value.weekdays.remove(day) }
                        }))
                    }
                    DatePicker("时间", selection: time, displayedComponents: .hourAndMinute)
                    Picker("时区", selection: $value.timeZoneID) {
                        ForEach(Set(TimeZone.knownTimeZoneIdentifiers + [value.timeZoneID]).sorted(), id: \.self) { Text($0) }
                    }
                    Toggle("到点提醒", isOn: $value.reminder)
                    Toggle("启用排程", isOn: $value.enabled)
                }
            }
            .navigationTitle("定时任务")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if value.kind.isEnglish { value.difficulty = value.normalizedEnglishDifficulty }
            }
            .onChange(of: value.kind) { _, kind in
                if !kind.isEnglish { value.count = max(value.count, kind.mathCountRange.lowerBound) }
                else { value.difficulty = value.normalizedEnglishDifficulty }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { if onSave(value) { dismiss() } }
                        .disabled(!value.isValid || !courses.contains { $0.id == value.courseID })
                }
            }
        }
    }
}

struct WeeklyPracticeRows: View {
    @ObservedObject var workspace: WeeklyPracticeWorkspace
    let hidden: Set<String>
    let onHide: (String, String) -> Void
    let onOpen: (WeeklyPracticeRun) -> Void
    let onRetry: (WeeklyPracticeRun) -> Void

    private var next: Date? {
        guard workspace.homeRuns.isEmpty, !hidden.contains("weekly-next") else { return nil }
        return workspace.nextScheduled
    }

    private var runs: [WeeklyPracticeRun] {
        workspace.homeRuns.filter { !hidden.contains("weekly:" + $0.id.uuidString) }
    }

    var hasRows: Bool { next != nil || !runs.isEmpty }

    var body: some View {
        if let next {
            LabeledContent("下次定时任务", value: next.formatted(date: .abbreviated, time: .shortened))
                .font(.subheadline).foregroundStyle(.secondary)
                .homeHideAction { onHide("weekly-next", "下次定时任务") }
        }
        ForEach(runs) { run in
            ScheduledStudyRow(run: run, workspace: workspace, onOpen: onOpen) { onRetry(run) }
                .homeHideAction { onHide("weekly:" + run.id.uuidString, run.kind.title + " · " + run.day) }
                .contextMenu {
                    if run.state == .ready {
                        Button("标记完成并移出首页", systemImage: "checkmark.circle") { workspace.complete(run) }
                    }
                }
        }
    }
}

private struct ScheduledStudyRow: View {
    let run: WeeklyPracticeRun
    let workspace: WeeklyPracticeWorkspace
    let onOpen: (WeeklyPracticeRun) -> Void
    let onRetry: () -> Void

    var body: some View {
        let count = run.visibleQuestions.count
        switch run.state {
        case .ready:
            CatalogRow(title: run.kind.title, subtitle: run.day + (count > 0 ? " · \(count) 题" : ""),
                       symbol: "doc.text", tint: AppTheme.classroom, action: { onOpen(run) })
        case .preparing:
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在生成" + run.kind.title).font(.subheadline)
                    if let total = run.plan?.slots.count { Text("\(count) / \(total)").font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Button("暂停") { workspace.cancel() }.buttonStyle(.borderless)
                }
                if count > 0 {
                    Button("先做已生成的 \(count) 题") { onOpen(run) }.font(.subheadline).buttonStyle(.borderless)
                }
            }
        case .waitingForNetwork, .retry:
            VStack(alignment: .leading, spacing: 3) {
                CatalogRow(title: "继续生成" + run.kind.title, subtitle: run.issue ?? run.day,
                           symbol: "doc.text", tint: AppTheme.classroom, subtitleLineLimit: 2, action: onRetry)
                if count > 0 {
                    Button("查看已生成的 \(count) 题") { onOpen(run) }.font(.subheadline).buttonStyle(.borderless)
                }
            }
        case .skipped:
            LabeledContent(run.kind.title, value: run.day + " · 已跳过")
        }
    }
}

struct ScheduledActionClock: View {
    let date: Date?
    let onDue: () async -> Void

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: date) {
                guard let date else { return }
                do { try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow))) }
                catch { return }
                guard !Task.isCancelled else { return }
                await onDue()
            }
    }
}

struct WeeklyPracticePaperView: View {
    let run: WeeklyPracticeRun
    @ObservedObject private var workspace = WeeklyPracticeWorkspace.shared
    @ObservedObject var assessments: QuestionAssessmentWorkspace
    let onOpenSource: (StudySource) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selection: UUID?
    @State private var reveal = false
    @State private var includeAnswers = false
    @State private var export = false
    @State private var preview: ExportedExercise?
    @State private var issue: String?
    @State private var renderer = ExercisePDFRenderer()
    private var title: String { run.kind.title }
    private var live: WeeklyPracticeRun { workspace.runs.first { $0.id == run.id } ?? run }
    private var selected: WeeklyPracticeQuestion? {
        live.visibleQuestions.first { $0.id == selection } ?? live.visibleQuestions.first
    }

    var body: some View {
        NavigationStack {
            if let item = selected {
                VStack(alignment: .leading, spacing: 12) {
                    generationBanner
                    Picker("题目", selection: $selection) {
                        ForEach(Array(live.visibleQuestions.enumerated()), id: \.element.id) { index, question in
                            Text("第 \(index + 1) 题").tag(Optional(question.id))
                        }
                    }
                    .pickerStyle(.menu)
                    if reveal {
                        DisclosureGroup("命题与来源") { details(for: item) }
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
                        QuestionOperationMenu(question: item.question, verification: context)
                        if let ref = reference(for: item) {
                            QuestionAssessmentButton(reference: ref, workspace: assessments)
                                .buttonStyle(.bordered)
                        }
                    }
                }
                .padding()
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("完成") {
                            WeeklyPracticeWorkspace.shared.complete(run)
                            dismiss()
                        }
                    }
                    ToolbarItem(placement: .primaryAction) { AssistantQuickLauncher() }
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button("导出题目 PDF") { includeAnswers = false; export = true }
                            Button("导出题目与答案 PDF") { includeAnswers = true; export = true }
                            Divider()
                            Button("标记完成并移出首页", systemImage: "checkmark.circle") {
                                WeeklyPracticeWorkspace.shared.complete(run)
                                dismiss()
                            }
                        } label: {
                            if export { ProgressView() }
                            else { Label("导出试卷", systemImage: "square.and.arrow.up") }
                        }
                        .disabled(export)
                    }
                }
                .background { ExerciseRenderHost(renderer: renderer).frame(width: 1, height: 1).accessibilityHidden(true) }
                .sheet(item: $preview) { ExercisePDFPreview(url: $0.url) }
                .alert("导出试卷失败", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
                    Button("好", role: .cancel) {}
                } message: { Text(issue ?? "") }
                .onChange(of: selection, initial: true) {
                    if selection == nil { selection = live.visibleQuestions.first?.id }
                    reveal = false
                }
                .task(id: export) { if export { await exportPDF() } }
            } else {
                ContentUnavailableView("暂无可作答的题目", systemImage: "doc.text")
                    .navigationTitle(title)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } } }
            }
        }
        .modifier(AssistantResultHost())
    }

    @ViewBuilder private var generationBanner: some View {
        if live.state == .preparing {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在生成第 \(live.visibleQuestions.count + 1) 题，可以先做已出的题")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let reasoning = workspace.streamingReasoning[run.id], !reasoning.isEmpty {
                    DisclosureGroup("查看 AI 思考") {
                        Text(reasoning)
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.caption)
                }
                if let stream = workspace.streamingText[run.id], !stream.isEmpty {
                    DisclosureGroup("查看实时生成内容") {
                        Text(stream)
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.caption)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    @ViewBuilder private func details(for item: WeeklyPracticeQuestion) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if item.generated {
                Label("AI 参考答案 · 待核对", systemImage: "sparkles")
            }
            if let variant = item.variant {
                Text(variant.focus.title + " · " + variant.change)
                if let source = variant.relatedSource?.source {
                    Button { onOpenSource(source) } label: { Label(source.path, systemImage: "arrow.up.right") }
                }
            }
            Text(item.reason).foregroundStyle(.secondary)
            if let source = item.source?.source {
                Button { onOpenSource(source) } label: {
                    Label(source.path, systemImage: "arrow.up.right").lineLimit(2)
                }
            }
            if !item.evidenceIDs.isEmpty {
                let matched = assessments.archive.records.filter { item.evidenceIDs.contains($0.id) }
                ForEach(matched) { record in
                    LabeledContent(record.date.formatted(date: .abbreviated, time: .omitted), value: record.mastery.title)
                }
                if matched.isEmpty {
                    Text("关联的自评已删除或尚未同步。").foregroundStyle(.secondary)
                }
            }
        }
    }

    private func reference(for item: WeeklyPracticeQuestion) -> QuestionAssessmentReference? {
        if !item.generated { return item.source }
        let source = StudySource(courseID: run.courseID, kind: "weeklyPaper", path: (item.variant == nil ? "周日自习卷 " : "每周自习卷 ") + run.period, anchor: item.id.uuidString,
                                 courseKey: item.source?.courseKey ?? run.courseID)
        return .init(source: source, title: item.title, question: item.question, basis: item.source.map(QuestionAssessmentReference.Basis.init))
    }

    private func exportPDF() async {
        defer { export = false }
        do {
            let paper = try await renderer.compose(run.visibleQuestions, title: title + " " + run.period, answers: includeAnswers)
            let data = try await renderer.export(paper, header: false, footer: false, style: .init(tex: true))
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(paper.title + ".pdf")
            try data.write(to: file, options: .atomic)
            preview = .init(url: file)
        } catch is CancellationError {} catch { issue = error.localizedDescription }
    }
}
