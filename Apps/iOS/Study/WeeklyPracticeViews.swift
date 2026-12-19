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
                    var schedule = StudySchedule(courseID: model.selected?.id ?? model.library.sources.first?.id ?? "",
                                                 kind: .mathPaper, timeZoneID: TimeZone.current.identifier)
                    schedule.mathCounts = [StudySchedule.MathQuestionKind.solution.rawValue: schedule.count]
                    draft = schedule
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
                                    Text((schedule.dayKey(next) ?? "") + " " + String(format: "%02d:%02d", schedule.hour, schedule.minute) + "（" + schedule.timeZoneID + "）")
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
        .appSettingsChrome()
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
    private func mathCount(for kind: StudySchedule.MathQuestionKind) -> Int {
        if let counts = value.mathCounts, !counts.isEmpty { return counts[kind.rawValue] ?? 0 }
        // 旧任务 mathCounts 为空时保持开放题行为，界面上把当前题量计为解答题数量。
        return kind == .solution ? value.count : 0
    }
    private var mathTotal: Int {
        if let counts = value.mathCounts, !counts.isEmpty { return counts.values.reduce(0, +) }
        return value.count
    }
    private func mathCountBinding(for kind: StudySchedule.MathQuestionKind) -> Binding<Int> {
        Binding(get: { mathCount(for: kind) }, set: { value.updateMathQuestionCount($0, for: kind) })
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
                    if value.kind.isEnglish {
                        Picker("难度", selection: $value.difficulty) {
                            ForEach(["基础", "四级", "六级", "提高"], id: \.self) { Text($0) }
                        }
                    } else {
                        Picker("难度", selection: Binding(get: { value.normalizedMathDifficulty },
                                                          set: { value.difficulty = $0 })) {
                            ForEach(StudySchedule.MathDifficulty.allCases) { level in
                                Text(level.title).tag(level.rawValue)
                            }
                        }
                        Text(value.mathDifficulty.detail).font(.caption).foregroundStyle(.secondary)
                    }
                    if value.kind.isEnglish {
                        ForEach(EnglishPaper.Item.Kind.allCases, id: \.self) { kind in
                            Stepper("\(kind.title) \(value.englishCounts[kind.rawValue] ?? 0) 题",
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
                        let range = value.kind.mathCountRange
                        ForEach(StudySchedule.MathQuestionKind.allCases) { kind in
                            Stepper("\(kind.title)题 \(mathCount(for: kind)) 题",
                                    value: mathCountBinding(for: kind),
                                    in: 0...max(range.upperBound, mathCount(for: kind)))
                        }
                        let total = mathTotal
                        let validTotal = range.contains(total)
                        Text(validTotal
                             ? "共 \(total) 题（每次 \(range.lowerBound)–\(range.upperBound) 题）。某题型设为 0 即不生成。"
                             : "共 \(total) 题，需在 \(range.lowerBound)–\(range.upperBound) 题之间。")
                            .font(.caption)
                            .foregroundStyle(validTotal ? Color.secondary : AppTheme.dangerText)
                    }
                }
                Section("重复") {
                    Button(value.weekdays.count == 7 ? "每天（已选）" : "每天") { value.weekdays = Set(1...7) }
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
            .appSettingsChrome()
            .navigationTitle("定时任务")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                value.difficulty = value.kind.isEnglish ? value.normalizedEnglishDifficulty : value.normalizedMathDifficulty
                if !value.kind.isEnglish, let counts = value.mathCounts, !counts.isEmpty {
                    value.count = counts.values.reduce(0, +)
                }
            }
            .onChange(of: value.kind) { _, kind in
                if !kind.isEnglish {
                    if let counts = value.mathCounts, !counts.isEmpty {
                        value.count = counts.values.reduce(0, +)
                    } else {
                        value.count = max(value.count, kind.mathCountRange.lowerBound)
                    }
                }
                value.difficulty = kind.isEnglish ? value.normalizedEnglishDifficulty : value.normalizedMathDifficulty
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

    private var recent: WeeklyPracticeRun? {
        guard !hidden.contains("weekly-recent"),
              !runs.contains(where: { !$0.kind.isEnglish && $0.state == .ready }),
              let latest = workspace.latestReadyMathRun,
              !hidden.contains("weekly:" + latest.id.uuidString) else { return nil }
        return latest
    }

    var hasRows: Bool { next != nil || !runs.isEmpty || recent != nil }

    var body: some View {
        if let next {
            HStack(spacing: 10) {
                Color.clear.frame(width: 32, height: 32)
                HStack(spacing: 8) {
                    Text("下次定时任务")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(next.formatted(date: .abbreviated, time: .shortened))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            }
            .padding(.vertical, 4)
            .frame(minHeight: 44)
            .homeHideAction { onHide("weekly-next", "下次定时任务") }
        }
        ForEach(runs) { run in
            ScheduledStudyRow(run: run, workspace: workspace, onOpen: onOpen) { onRetry(run) }
                .homeHideAction { onHide("weekly:" + run.id.uuidString, run.kind.title + " " + StudyDayLabel.short(run.day)) }
                .contextMenu {
                    if run.state == .ready {
                        Button("标记完成并移出首页", systemImage: "checkmark.circle") { workspace.complete(run) }
                    }
                }
        }
        if let recent {
            CatalogRow(title: "最近数学试卷",
                       subtitle: StudyDayLabel.short(recent.day) + " \(recent.visibleQuestions.count) 题",
                       symbol: "doc.text", tint: AppTheme.classroom, action: { onOpen(recent) })
                .homeHideAction { onHide("weekly-recent", "最近数学试卷") }
        }
    }
}

private enum StudyDayLabel {
    private static let parser: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
    private static let display: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = .current
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    static func short(_ raw: String) -> String {
        guard let date = parser.date(from: raw) else { return raw }
        return display.string(from: date)
    }
}

private struct ScheduledStudyRow: View {
    let run: WeeklyPracticeRun
    let workspace: WeeklyPracticeWorkspace
    let onOpen: (WeeklyPracticeRun) -> Void
    let onRetry: () -> Void

    private var title: String { run.followUp == nil ? run.kind.title : "卡点练习" }

    private var issueText: String? {
        guard let raw = run.issue?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let cleaned = raw
            .replacingOccurrences(of: "，可在首页继续生成", with: "")
            .replacingOccurrences(of: "可在首页继续生成，", with: "")
            .replacingOccurrences(of: "；不会再自动重试，避免重复消耗", with: "，不会自动重试")
            .replacingOccurrences(of: "，不会再自动重试，避免重复消耗", with: "，不会自动重试")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    var body: some View {
        let count = run.visibleQuestions.count
        switch run.state {
        case .ready:
            CatalogRow(title: title,
                       subtitle: (run.followUp.map { "针对「\($0.obstacle.title)」，" } ?? "") + StudyDayLabel.short(run.day) + (count > 0 ? "，\(count) 题" : ""),
                       symbol: "doc.text", tint: AppTheme.classroom, action: { onOpen(run) })
        case .preparing:
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small).frame(width: 32, height: 32)
                    Text("正在生成" + title).font(.subheadline)
                    if let total = run.plan?.slots.count { Text("\(count) / \(total)").font(.caption).foregroundStyle(.secondary) }
                    Spacer(minLength: 8)
                    Button("暂停") { workspace.cancel() }.buttonStyle(.borderless)
                }
                .padding(.vertical, 4)
                .frame(minHeight: 44)
                if count > 0 {
                    Button("先做已生成的 \(count) 题") { onOpen(run) }
                        .font(.subheadline).buttonStyle(.borderless)
                        .padding(.leading, 42)
                        .frame(minHeight: 36)
                }
            }
        case .waitingForNetwork, .retry:
            VStack(alignment: .leading, spacing: 2) {
                CatalogRow(title: "继续生成" + title, subtitle: issueText ?? StudyDayLabel.short(run.day),
                           symbol: "doc.text", tint: AppTheme.classroom, subtitleLineLimit: 2, action: onRetry)
                if count > 0 {
                    Button("查看已生成的 \(count) 题") { onOpen(run) }
                        .font(.subheadline).buttonStyle(.borderless)
                        .padding(.leading, 42)
                        .frame(minHeight: 36)
                }
            }
        case .skipped:
            HStack(spacing: 10) {
                CatalogIcon(symbol: "doc.text", tint: AppTheme.neutral, size: 32)
                Text(title).font(.subheadline).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(StudyDayLabel.short(run.day) + "（已跳过）")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            .frame(minHeight: 44)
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

private struct PaperMarkdownFace: View {
    let markdown: String
    let onQuote: (String) -> Void
    @State private var height: Double = 1

    var body: some View {
        MarkdownContentView(markdown: markdown, onHeight: { height = $0 },
                            onQuote: onQuote, quoteMenuTitle: "标为重点", transparentBackground: true)
            .frame(height: max(1, height))
    }
}

struct WeeklyPracticePaperView: View {
    let run: WeeklyPracticeRun
    @ObservedObject private var workspace = WeeklyPracticeWorkspace.shared
    @ObservedObject var assessments: QuestionAssessmentWorkspace
    let onOpenSource: (StudySource) -> Void
    @EnvironmentObject private var ai: AIWorkspace
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selection: UUID?
    @State private var includeAnswers = false
    @State private var askRequest: WeeklyPracticeAskRequest?
    @State private var export = false
    @State private var preview: ExportedExercise?
    @State private var analysis: ExportedExercise?
    @State private var issue: String?
    @State private var showResult = false
    @State private var reasoningSheet = false
    @State private var draft = ""
    @State private var draftQuestionID: UUID?
    @State private var draftSaveTask: Task<Void, Never>?
    @State private var renderer = ExercisePDFRenderer()
    @StateObject private var interaction = AIInteraction()
    @AppStorage(AIAskReasoning.storageKey) private var askReasoningRaw = AIAskReasoning.defaultSelection.rawValue
    private var title: String { run.followUp == nil ? run.kind.title : "卡点练习" }
    private var live: WeeklyPracticeRun { workspace.runs.first { $0.id == run.id } ?? run }
    private var selected: WeeklyPracticeQuestion? {
        live.visibleQuestions.first { $0.id == selection } ?? live.visibleQuestions.first
    }
    private var askProfile: AIProfile? { ai.settings.profile(forImage: false) }
    private var askReasoningSelection: AIAskReasoning { .resolved(rawValue: askReasoningRaw, for: askProfile) }

    var body: some View {
        NavigationStack {
            if let item = selected {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                    generationBanner
                    HStack(spacing: 10) {
                        Picker("题目", selection: $selection) {
                            ForEach(Array(live.visibleQuestions.enumerated()), id: \.element.id) { index, question in
                                Text(isQuestioned(question) ? "第 \(index + 1) 题（有疑问）" : "第 \(index + 1) 题")
                                    .tag(Optional(question.id))
                            }
                        }
                        .pickerStyle(.menu)
                        Button {
                            toggleQuestioned(item)
                        } label: {
                            Image(systemName: isQuestioned(item) ? "questionmark.bubble.fill" : "questionmark.bubble")
                                .foregroundStyle(isQuestioned(item) ? AppTheme.accentText : Color.secondary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isQuestioned(item) ? "取消疑问标记" : "标记为疑问")
                        Spacer(minLength: 0)
                    }
                    if let focus = focus(for: item) {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "text.marker")
                                .foregroundStyle(AppTheme.accentText)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("已标为重点").font(.caption.weight(.semibold))
                                Text(focus).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                            }
                            Spacer(minLength: 4)
                            Button {
                                setFocus(nil, for: item.id)
                            } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("取消重点段落")
                        }
                        .padding(10)
                        .background(AppTheme.accent.opacity(0.09), in: .rect(cornerRadius: StudyAppearance.radiusSmallCard))
                    }
                    if horizontalSizeClass == .regular, isRevealed(item) {
                        HStack(alignment: .top, spacing: 12) {
                            questionFace(item)
                                .reviewPaperSurface(radius: 16, padding: 14)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                            answerFace(item)
                                .reviewPaperSurface(radius: 16, padding: 14)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                    } else {
                        questionFace(item)
                            .reviewPaperSurface(radius: 16, padding: 14)
                        if isRevealed(item) {
                            answerFace(item)
                                .reviewPaperSurface(radius: 16, padding: 14)
                        }
                    }
                    HStack(spacing: 8) {
                        if isRevealed(item) {
                            Button("收起答案") {
                                setRevealed(false, for: item.id)
                            }
                            .buttonStyle(.bordered)
                            .tint(.secondary)
                        } else {
                            Button("显示答案") {
                                setRevealed(true, for: item.id)
                            }
                            .buttonStyle(CompactPrimaryButtonStyle())
                        }
                        Spacer(minLength: 4)
                        Menu {
                            Button("问 AI：" + askReasoningSelection.title, systemImage: "sparkles") {
                                askRequest = WeeklyPracticeAskRequest(
                                    paperTitle: title, item: item,
                                    index: (live.visibleQuestions.firstIndex { $0.id == item.id } ?? 0) + 1,
                                    source: reference(for: item)?.source, includeAnswer: isRevealed(item))
                            }
                            Section("分级提示") {
                                ForEach(AIHintTier.allCases) { tier in
                                    Button(tier.title, systemImage: "lightbulb") {
                                        askHint(item, tier)
                                    }
                                }
                            }
                            Section("快速解决（低思考）") {
                                Button("关键词解读", systemImage: "magnifyingglass") {
                                    ask(item, action: .keywords, reasoning: quickReasoning)
                                }
                                Button("翻译", systemImage: "character.book.closed") {
                                    ask(item, action: .translate, reasoning: quickReasoning)
                                }
                                Button("术语解读", systemImage: "book.closed") {
                                    ask(item, action: .terminology, reasoning: quickReasoning)
                                }
                            }
                        } label: {
                            Text("问 AI")
                                .font(.subheadline.weight(.medium))
                                .frame(minHeight: 40)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.primary)
                        let context = IntegralQuestionContext(title: item.title, stem: item.questionWithOptions,
                                                              referenceAnswer: item.answerWithCorrect,
                                                              assessment: reference(for: item))
                        QuestionOperationMenu(question: item.questionWithOptions, verification: context)
                    }
                    if let ref = reference(for: item) {
                        QuickAssessmentBar(reference: ref, workspace: assessments, issue: $issue,
                                           revealed: hasSeenAnswer(item), baseline: baseline(for: item))
                            .id(ref.questionKey)
                    }
                }
                .padding()
                }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("完成") {
                            finish()
                        }
                    }
                    ToolbarItem(placement: .primaryAction) { AssistantQuickLauncher() }
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button("导出题目 PDF", systemImage: "doc.text") { includeAnswers = false; export = true }
                            Button("导出题目与答案 PDF", systemImage: "doc.text.fill") { includeAnswers = true; export = true }
                            Button("导出试卷与自评 Markdown", systemImage: "doc.badge.arrow.up") { exportAnalysis() }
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
                .sheet(isPresented: $reasoningSheet) {
                    NavigationStack {
                        SelectableTextView(text: workspace.streamingReasoning[run.id] ?? "")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(12)
                            .navigationTitle("AI 思考")
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("完成") { reasoningSheet = false }
                                }
                            }
                    }
                }
                .sheet(item: $askRequest) { request in
                    WeeklyPracticeAIAskView(request: request, focus: focusBinding(for: request.item))
                }
                .sheet(item: $analysis) { file in
                    NavigationStack {
                        VStack(alignment: .leading, spacing: 14) {
                            Label("试卷、参考答案与全部自评", systemImage: "doc.richtext")
                                .font(.headline)
                            Text("Markdown 文件包含每道题的来源、参考答案、每次自评记录，以及选题依据里的原题自评，适合交给外部 AI 分析。")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            ShareLink(item: file.url) { Label("分享 Markdown", systemImage: "square.and.arrow.up") }
                                .buttonStyle(CompactPrimaryButtonStyle())
                            Spacer()
                        }
                        .padding(24)
                        .navigationTitle(title + "与自评")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { analysis = nil } } }
                    }
                    .presentationDetents([.medium])
                }
                .navigationDestination(isPresented: $showResult) {
                    WeeklyPracticeResultView(run: live, title: title, assessments: assessments.archive,
                                             onOpenQuestion: { id in
                                                 showResult = false
                                                 selection = id
                                             },
                                             onDone: { dismiss() })
                }
                .alert("操作失败", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
                    Button("好", role: .cancel) {}
                } message: { Text(issue ?? "") }
                .onChange(of: selection, initial: true) {
                    if selection == nil || !live.visibleQuestions.contains(where: { $0.id == selection }) {
                        selection = live.resumedQuestionID
                    }
                    if let selection {
                        workspace.saveProgress(run.id) { $0.selectedQuestionID = selection }
                    }
                    askRequest = nil
                }
                .onChange(of: live.visibleQuestions.map(\.id)) { _, ids in
                    guard let current = selection else {
                        selection = live.resumedQuestionID
                        return
                    }
                    guard !ids.contains(current) else { return }
                    selection = live.resumedQuestionID
                }
                .task(id: selection) {
                    guard let item = selected else { return }
                    draftSaveTask?.cancel()
                    if let previous = draftQuestionID, previous != item.id {
                        saveDraft(draft, for: previous)
                    }
                    draftQuestionID = item.id
                    draft = live.drafts?[item.id] ?? ""
                }
                .onChange(of: draft) { _, value in
                    scheduleDraftSave(value)
                }
                .onDisappear {
                    draftSaveTask?.cancel()
                    if let id = draftQuestionID { saveDraft(draft, for: id) }
                }
                .task(id: export) { if export { await exportPDF() } }
            } else {
                ContentUnavailableView("暂无可作答的题目", systemImage: "doc.text")
                    .navigationTitle(title)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } } }
            }
        }
        .modifier(AIHost(interaction: interaction))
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
                        Button("全屏查看", systemImage: "arrow.up.left.and.arrow.down.right") {
                            reasoningSheet = true
                        }
                        .font(.caption)
                        SelectableTextView(text: reasoning)
                            .frame(maxWidth: .infinity)
                            .frame(height: 220)
                    }
                    .font(.caption)
                }
                if let stream = workspace.streamingText[run.id], !stream.isEmpty {
                    DisclosureGroup("查看实时生成内容") {
                        SelectableTextView(text: stream)
                            .frame(maxWidth: .infinity)
                            .frame(height: 220)
                    }
                    .font(.caption)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous))
        }
    }

    private func isRevealed(_ item: WeeklyPracticeQuestion) -> Bool {
        live.revealedQuestionIDs?.contains(item.id) == true
    }

    private func hasSeenAnswer(_ item: WeeklyPracticeQuestion) -> Bool {
        live.seenAnswerQuestionIDs?.contains(item.id) == true
    }

    private func isQuestioned(_ item: WeeklyPracticeQuestion) -> Bool {
        live.questionedQuestionIDs?.contains(item.id) == true
    }

    private func setRevealed(_ value: Bool, for id: UUID) {
        workspace.saveProgress(run.id) { current in
            var revealed = current.revealedQuestionIDs ?? []
            var seen = current.seenAnswerQuestionIDs ?? []
            if value {
                revealed.insert(id)
                seen.insert(id)
            } else {
                revealed.remove(id)
            }
            current.revealedQuestionIDs = revealed
            current.seenAnswerQuestionIDs = seen
            current.selectedQuestionID = id
        }
    }

    private func toggleQuestioned(_ item: WeeklyPracticeQuestion) {
        workspace.saveProgress(run.id) { current in
            var questioned = current.questionedQuestionIDs ?? []
            if questioned.contains(item.id) { questioned.remove(item.id) } else { questioned.insert(item.id) }
            current.questionedQuestionIDs = questioned
            current.selectedQuestionID = item.id
        }
    }

    private func focus(for item: WeeklyPracticeQuestion) -> String? {
        let value = live.focusByQuestion?[item.id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? nil : value
    }

    private func setFocus(_ value: String?, for id: UUID) {
        workspace.saveProgress(run.id) { current in
            var focus = current.focusByQuestion ?? [:]
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            focus[id] = trimmed.isEmpty ? nil : String(trimmed.prefix(2_000))
            current.focusByQuestion = focus
            current.selectedQuestionID = id
        }
    }

    private func focusBinding(for item: WeeklyPracticeQuestion) -> Binding<String?> {
        Binding(get: { focus(for: item) }, set: { setFocus($0, for: item.id) })
    }

    private func scheduleDraftSave(_ value: String) {
        guard let id = draftQuestionID else { return }
        draftSaveTask?.cancel()
        draftSaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            saveDraft(value, for: id)
        }
    }

    private func saveDraft(_ value: String, for id: UUID) {
        workspace.saveProgress(run.id) { current in
            var drafts = current.drafts ?? [:]
            drafts[id] = value.isEmpty ? nil : String(value.prefix(20_000))
            current.drafts = drafts
        }
    }

    private func optionRow(_ text: String, index: Int, correct: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(WeeklyPracticeQuestion.optionLabel(index))
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(correct ? AppTheme.accentText : Color.secondary)
                .frame(width: 28, height: 28)
                .background((correct ? AppTheme.accentText : Color.secondary).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            FormulaSummary(source: text)
                .font(.body)
                .foregroundStyle(correct ? AppTheme.accentText : Color.primary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            if correct {
                Image(systemName: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.accentText)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(correct ? AppTheme.accentSurface : AppTheme.surface,
                    in: RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous)
                .strokeBorder(correct ? AppTheme.accentText.opacity(0.4) : StudyAppearance.separator, lineWidth: 1)
        }
    }

    @ViewBuilder private func questionFace(_ item: WeeklyPracticeQuestion) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let kind = item.mathKind {
                Text(kind.title + "题")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accentText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(AppTheme.accentSurface, in: Capsule())
            }
            PaperMarkdownFace(markdown: item.question) { text in
                setFocus(text, for: item.id)
            }
            .id("question-\(item.id)")
            if let options = item.options, !options.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    if item.mathKind == .multipleChoice {
                        Text("多选题，选出所有正确选项")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                        optionRow(option, index: index, correct: false)
                    }
                }
            }
            DisclosureGroup("我的草稿") {
                TextEditor(text: $draft)
                    .font(.callout)
                    .frame(minHeight: 100)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: StudyAppearance.radiusControl))
                    .accessibilityLabel("我的草稿")
            }
            .font(.caption)
            if isRevealed(item) {
                DisclosureGroup("命题与来源") { details(for: item) }
                    .font(.footnote)
            }
        }
    }

    @ViewBuilder private func answerFace(_ item: WeeklyPracticeQuestion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("参考答案")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if let correct = item.correct, !correct.isEmpty {
                Text("正确选项：" + correct.joined(separator: "、"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.accentText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(AppTheme.accentSurface, in: Capsule())
                if let options = item.options, !options.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                            optionRow(option, index: index,
                                      correct: correct.contains(WeeklyPracticeQuestion.optionLabel(index)))
                        }
                    }
                }
            }
            PaperMarkdownFace(markdown: item.answer.isEmpty ? "原课程未提供参考答案。" : item.answer) { text in
                setFocus(text, for: item.id)
            }
            .id("answer-\(item.id)")
        }
    }

    @ViewBuilder private func details(for item: WeeklyPracticeQuestion) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if item.generated {
                Label("AI 参考答案（待核对）", systemImage: "sparkles")
            }
            if let variant = item.variant {
                Text(variant.focus.title + "：" + variant.change)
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

    private func baseline(for item: WeeklyPracticeQuestion) -> QuestionAssessment? {
        guard item.generated else { return nil }
        let records = item.evidenceIDs.compactMap { id in assessments.archive.records.first { $0.id == id } }
        if let latest = records.max(by: { $0.date < $1.date }) { return latest }
        guard let source = item.source else { return nil }
        let current = self.reference(for: item)?.questionKey
        return assessments.archive.attempts(for: source).last { $0.reference.questionKey != current }
    }

    private func reference(for item: WeeklyPracticeQuestion) -> QuestionAssessmentReference? {
        live.assessmentReference(for: item)
    }

    private var quickReasoning: AIReasoning {
        AIAskReasoning.low.reasoning(for: askProfile) ?? AIReasoning(effort: .low)
    }

    private func askHint(_ item: WeeklyPracticeQuestion, _ tier: AIHintTier) {
        let index = (live.visibleQuestions.firstIndex { $0.id == item.id } ?? 0) + 1
        let material = WeeklyPracticeAsk.material(title: title, item: item, index: index,
                                                  includeAnswer: isRevealed(item), focus: focus(for: item),
                                                  source: reference(for: item)?.source)
        interaction.begin(AISelectionCommand(action: tier.action, requestsComment: tier.requestsComment,
                                             reasoning: quickReasoning, load: { material }), workspace: ai)
    }

    private func ask(_ item: WeeklyPracticeQuestion, action: AISelectionAction, reasoning: AIReasoning?) {
        let index = (live.visibleQuestions.firstIndex { $0.id == item.id } ?? 0) + 1
        let material = WeeklyPracticeAsk.material(title: title, item: item, index: index,
                                                  includeAnswer: isRevealed(item), focus: focus(for: item),
                                                  source: reference(for: item)?.source)
        interaction.begin(AISelectionCommand(action: action, reasoning: reasoning, load: { material }), workspace: ai)
    }

    private func finish() {
        guard live.state == .ready else {
            dismiss()
            return
        }
        guard WeeklyPracticeWorkspace.shared.complete(run) else {
            issue = WeeklyPracticeWorkspace.shared.issue ?? "无法完成试卷。"
            return
        }
        if live.kind.isEnglish {
            dismiss()
        } else {
            showResult = true
        }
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

    private func exportAnalysis() {
        do {
            let markdown = WeeklyPracticeAnalysis.markdown(run: live, title: title, assessments: assessments.archive)
            analysis = .init(url: try EnglishPaperPrint.file(Data(markdown.utf8), title: title + "与自评", ext: "md"))
        } catch { issue = error.localizedDescription }
    }
}
