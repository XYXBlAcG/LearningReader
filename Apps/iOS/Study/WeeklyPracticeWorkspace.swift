import SwiftUI
import BackgroundTasks
import UIKit
import LearningCore
import AICore
import UserNotifications
import PracticeCore

@MainActor
final class WeeklyPracticeWorkspace: ObservableObject {
    enum ShortcutAction: Equatable {
        case start(StudySchedule, day: String)
        case resume(WeeklyPracticeRun)
        case existing(WeeklyPracticeRun)
        case unavailable
    }

    static let shared = WeeklyPracticeWorkspace()
    static let homeVisibilityKey = "showsWeeklyPracticeOnHome"
    nonisolated static let reminderID = "weeklyPracticeDue"
    nonisolated static let refreshID = (Bundle.main.bundleIdentifier ?? "chatgpt.nice114514.MathLearning") + ".scheduled-study"
    @Published private(set) var schedules: [StudySchedule] = []
    @Published private(set) var runs: [WeeklyPracticeRun] = []
    @Published private(set) var streamingText: [UUID: String] = [:]
    @Published private(set) var streamingReasoning: [UUID: String] = [:]
    @Published private(set) var issue: String?
    private let store: WeeklyPracticeStore?
    private var generation: Task<Void, Never>?
    private var requestedWake: Date?
    private var reminders: Task<Void, Never>?

    init(url: URL = URL.applicationSupportDirectory.appendingPathComponent("LearningReader/Assessments/weekly.json")) {
        do {
            let loaded = try WeeklyPracticeStore(url: url)
            store = loaded
            schedules = loaded.schedules
            runs = loaded.runs
        } catch {
            store = nil
            issue = "无法读取定时任务：" + error.localizedDescription
        }
    }

    var homeRuns: [WeeklyPracticeRun] {
        let ids = Set(schedules.filter(\.enabled).map(\.id))
        var seen = Set<UUID>()
        return Array(runs.filter {
            ($0.followUp != nil || ids.contains($0.taskID)) && $0.state != .skipped && $0.dismissedAt == nil
                && seen.insert($0.taskID).inserted
        }.prefix(4))
    }

    var latestReadyMathRun: WeeklyPracticeRun? {
        runs.filter { $0.state == .ready && !$0.kind.isEnglish && !$0.visibleQuestions.isEmpty }
            .max { $0.day < $1.day }
    }

    func followUpCandidate(assessments: QuestionAssessmentArchive, now: Date = .now) -> PracticeFollowUpCandidate? {
        PracticeFollowUpPlanner.next(runs: runs, assessments: assessments, now: now)
    }

    @discardableResult
    func startFollowUp(_ candidate: PracticeFollowUpCandidate, model: ReaderModel, ai: AIWorkspace,
                       journal: LearningJournal) -> Bool {
        guard let store, generation == nil else {
            issue = generation == nil ? issue : "已有任务正在生成，请稍后再开始卡点练习。"
            return false
        }
        let source = candidate.followUp.source
        var schedule = StudySchedule(courseID: source.source.courseID, kind: .mathPractice,
                                     timeZoneID: TimeZone.current.identifier)
        schedule.count = 1
        schedule.scope = candidate.followUp.basis.title
        do {
            guard let created = try store.beginFollowUp(candidate.followUp, schedule: schedule) else {
                issue = "这道题的次日卡点练习已生成过，不重复出题。"
                return false
            }
            refresh()
            return check(model: model, ai: ai, journal: journal, automatic: false, retry: created)
        } catch {
            issue = error.localizedDescription
            return false
        }
    }

    var nextScheduled: Date? {
        let now = Date()
        return schedules.compactMap { schedule in
            var date = schedule.nextDate(after: now)
            while let current = date, runs.contains(where: { $0.taskID == schedule.id && $0.day == schedule.dayKey(current) }) {
                date = schedule.nextDate(after: current)
            }
            return date
        }.min()
    }

    @discardableResult
    func configure(_ schedule: StudySchedule) -> Bool {
        guard let store else { return false }
        do {
            try store.configure(schedule)
            refresh()
            issue = nil
            reminders?.cancel()
            reminders = Task { await updateReminders() }
            scheduleRefresh()
            return true
        } catch {
            issue = error.localizedDescription
            return false
        }
    }

    func cancel() { generation?.cancel() }

    @discardableResult
    func skip(_ schedule: StudySchedule, now: Date = .now) -> Bool {
        guard let store, schedule.enabled else { return false }
        let pending = runs.first { $0.taskID == schedule.id }
        let interrupted = pending.flatMap { [.retry, .waitingForNetwork].contains($0.state) ? $0 : nil }
        guard let day = interrupted?.day ?? pendingDay(schedule, now: now) else { return false }
        do {
            guard try store.skip(schedule: schedule, day: day) else { return false }
            if let interrupted { AssistantBackgroundTasks.shared.remove(interrupted.id) }
            issue = nil
            refresh()
            scheduleRefresh()
            return true
        } catch {
            issue = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func complete(_ run: WeeklyPracticeRun) -> Bool {
        guard let store else { return false }
        do {
            try store.dismiss(run.id)
            refresh()
            return true
        } catch {
            issue = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func saveProgress(_ id: UUID, _ edit: (inout WeeklyPracticeRun) -> Void) -> Bool {
        guard let store else { return false }
        do {
            try store.updateProgress(id, edit)
            refresh()
            issue = nil
            return true
        } catch {
            issue = error.localizedDescription
            return false
        }
    }

    func pendingDay(_ schedule: StudySchedule, now: Date = .now) -> String? {
        if let due = schedule.occurrence(at: now),
           !runs.contains(where: { $0.taskID == schedule.id && $0.day >= due.key }) {
            return due.key
        }
        var date = schedule.nextDate(after: now)
        while let next = date, let day = schedule.dayKey(next) {
            if !runs.contains(where: { $0.taskID == schedule.id && $0.day == day }) { return day }
            date = schedule.nextDate(after: next)
        }
        return schedule.dayKey(now)
    }

    private func updateReminders() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        guard !Task.isCancelled else { return }
        center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter {
            $0 == Self.reminderID || $0.hasPrefix(Self.reminderID + ".")
        })
        let enabled = schedules.filter { $0.enabled && $0.reminder }
        guard !enabled.isEmpty else { return }
        do {
            guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                if !Task.isCancelled { issue = "请在系统设置中允许知序通知。定时任务已保存。" }
                return
            }
            for schedule in enabled {
                let days: [Int?] = schedule.weekdays.count == 7 ? [nil] : schedule.weekdays.sorted().map(Optional.some)
                for day in days {
                    try Task.checkCancellation()
                    let content = UNMutableNotificationContent()
                    content.title = schedule.kind.title
                    content.body = "定时任务已到期，打开知序查看。"
                    content.sound = .default
                    content.userInfo[Self.reminderID] = schedule.id.uuidString
                    var when = DateComponents()
                    when.timeZone = TimeZone(identifier: schedule.timeZoneID)
                    when.weekday = day
                    when.hour = schedule.hour
                    when.minute = schedule.minute
                    let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: true)
                    let identifier = Self.reminderID + "." + schedule.id.uuidString + "." + String(day ?? 0)
                    try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
                }
            }
        } catch where Task.isCancelled { }
        catch { issue = error.localizedDescription }
    }

    func scheduleRefresh() {
        guard let next = nextScheduled else {
            if requestedWake != nil { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshID) }
            requestedWake = nil
            return
        }
        guard requestedWake != next else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        request.earliestBeginDate = next
        do {
            try BGTaskScheduler.shared.submit(request)
            requestedWake = next
        } catch { requestedWake = nil }
    }

    func background(model: ReaderModel, ai: AIWorkspace, journal: LearningJournal) async {
        requestedWake = nil
        await model.start()
        guard !Task.isCancelled else { scheduleRefresh(); return }
        if generation == nil, check(model: model, ai: ai, journal: journal, automatic: true, drain: false),
           let generation {
            await withTaskCancellationHandler { await generation.value } onCancel: { generation.cancel() }
        }
        scheduleRefresh()
    }

    func resumeTask(_ id: UUID, model: ReaderModel, ai: AIWorkspace, journal: LearningJournal) throws -> Bool {
        guard generation == nil else { return false }
        if runs.contains(where: { $0.id == id && $0.state == .ready }) {
            return AssistantBackgroundTasks.shared.completeSavedResult(id)
        }
        guard let run = runs.first(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
        return check(model: model, ai: ai, journal: journal, automatic: false, retry: run)
    }

    func shortcutAction(for id: UUID, now: Date = .now) -> ShortcutAction {
        guard let schedule = schedules.first(where: { $0.id == id && $0.enabled }) else { return .unavailable }
        let history = runs.lazy.filter { $0.taskID == id }
        if let run = history.first(where: { $0.state == .preparing }) { return .existing(run) }
        let day = schedule.occurrence(at: now)?.key ?? schedule.nextDate(after: now).flatMap { schedule.dayKey($0) }
        guard let day else { return .unavailable }
        if let run = history.first(where: { $0.day >= day }) {
            return [.waitingForNetwork, .retry].contains(run.state) ? .resume(run) : .existing(run)
        }
        if let run = history.first(where: { $0.state == .waitingForNetwork || $0.state == .retry }) { return .resume(run) }
        return .start(schedule, day: day)
    }

    func runShortcut(_ id: UUID, model: ReaderModel, ai: AIWorkspace, journal: LearningJournal) async throws -> String {
        await model.start()
        try Task.checkCancellation()
        let started: Bool
        switch shortcutAction(for: id) {
        case .start(let schedule, let day):
            guard generation == nil else { return "已有定时任务正在生成，请稍后再运行。" }
            started = check(model: model, ai: ai, journal: journal, automatic: false,
                            schedule: schedule, requestedDay: day, drain: false)
        case .resume(let run):
            guard generation == nil else { return "已有定时任务正在生成，请稍后再运行。" }
            started = check(model: model, ai: ai, journal: journal, automatic: false, retry: run, drain: false)
        case .existing(let run):
            switch run.state {
            case .preparing: return "此任务正在生成。"
            case .ready: return "本期已生成，可用「打开最新生成的练习」查看。"
            case .skipped: return "本期已跳过。"
            case .waitingForNetwork, .retry: return "本期已保存进度，可继续生成。"
            }
        case .unavailable:
            return issue ?? "定时任务已停用或移除，请重新选择。"
        }
        guard started, let generation, let runID = runs.first(where: { $0.taskID == id && $0.state == .preparing })?.id else {
            return issue ?? "无法启动定时任务，请在知序中查看。"
        }
        await withTaskCancellationHandler { await generation.value } onCancel: { generation.cancel() }
        scheduleRefresh()
        try Task.checkCancellation()
        guard let result = runs.first(where: { $0.id == runID }) else { return "请在知序中查看生成进度。" }
        switch result.state {
        case .ready: return result.kind.title + "已生成。"
        case .waitingForNetwork: return "已保存进度，联网后可继续。"
        case .retry: return "生成暂停，已保存进度，可再次运行此快捷指令。"
        case .preparing: return "此任务正在生成。"
        case .skipped: return "本期已跳过。"
        }
    }

    @discardableResult
    func check(model: ReaderModel, ai: AIWorkspace, journal: LearningJournal, automatic: Bool, schedule selected: StudySchedule? = nil,
               retry: WeeklyPracticeRun? = nil, replacement: WeeklyPracticeRun? = nil, requestedDay: String? = nil,
               now: Date = .now, drain: Bool = true) -> Bool {
        guard let store, generation == nil else { return false }
        let entry: (StudySchedule, String)?
        if let retry {
            var schedule = retry.schedule ?? schedules.first { $0.id == retry.taskID }
                ?? StudySchedule(courseID: retry.courseID, kind: .mathPaper, timeZoneID: TimeZone.current.identifier, id: retry.taskID)
            if let current = schedules.first(where: { $0.id == retry.taskID }) {
                schedule.difficulty = current.difficulty
                if let counts = current.mathCounts, !counts.isEmpty {
                    schedule.mathCounts = counts
                    schedule.count = current.resolvedMathCount
                }
            }
            entry = (schedule, retry.day)
        } else if automatic {
            entry = schedules.compactMap { schedule -> (StudySchedule, StudySchedule.Occurrence)? in
                guard let due = schedule.occurrence(at: now), !runs.contains(where: { $0.taskID == schedule.id && $0.day >= due.key }),
                      model.library.sources.contains(where: { $0.id == schedule.courseID }) else { return nil }
                return (schedule, due)
            }.sorted { $0.1.date < $1.1.date }.first.map { ($0.0, $0.1.key) }
        } else if let selected, let day = replacement?.day ?? requestedDay ?? pendingDay(selected, now: now) {
            entry = (selected, day)
        } else { entry = nil }
        guard let (schedule, day) = entry else { return false }
        guard let course = model.library.sources.first(where: { $0.id == schedule.courseID }) else {
            issue = "请选择仍在目录中的课程。"
            return false
        }
        if automatic, ai.settings.profile(forImage: false) == nil { return false }

        do {
            let next: WeeklyPracticeRun?
            if let retry { next = try store.resume(retry.id) }
            else { next = try store.begin(schedule: schedule, day: day, automatic: automatic, replacingLegacy: replacement != nil) }
            guard let run = next else { return false }
            issue = nil
            let activities = AssistantBackgroundTasks.shared
            guard let attempt = activities.begin(run.id, destination: .init(kind: .weeklyPaper, id: run.id),
                detail: schedule.kind.title + "：" + course.title, recoverable: true,
                cancel: { [weak self] in self?.cancel() }, expire: { [weak self] in self?.cancel() }) else {
                try store.interrupt(run.id, issue: "已有一次生成正在执行。")
                refresh()
                return false
            }
            generation = Task {
                var success = false
                var failure: String?
                var cause: Error?
                defer {
                    generation = nil
                    refresh()
                    activities.finish(run.id, attempt: attempt, success: success, cancelled: Task.isCancelled, issue: failure, error: cause)
                    if drain, UIApplication.shared.applicationState == .active {
                        check(model: model, ai: ai, journal: journal, automatic: true)
                    }
                }
                do {
                    if schedule.kind.isEnglish {
                        let evidence = (schedule.englishPersonalized ?? true)
                            ? EnglishReport(attempts: EnglishPaperWorkspace.shared.attempts.filter { $0.courseKey == course.learningKey })
                                .skills.filter { $0.incorrect > 0 }.prefix(6).map { "\($0.id) 答错 \($0.incorrect) 题" }
                            : []
                        try await EnglishPaperGeneration.generate(id: run.id, source: course,
                            theme: schedule.scope.isEmpty ? EnglishPaperGeneration.adaptiveTheme : schedule.scope,
                            difficulty: schedule.normalizedEnglishDifficulty, counts: schedule.englishCounts, evidence: evidence,
                            mode: schedule.kind == .englishPractice ? .practice : .exam, randomTheme: schedule.randomEnglishTheme == true,
                            organization: schedule.englishOrganization ?? .byKind, ai: ai, model: model)
                        try Task.checkCancellation()
                        try store.finishEnglish(run.id)
                        success = true
                        return
                    }
                    let plan: WeeklyPracticePlan
                    if let persisted = run.plan {
                        plan = persisted
                    } else {
                        let requestedCount = schedule.resolvedMathCount
                        let existing = run.questions.filter { !$0.generated }
                        let bases: [WeeklyPracticeQuestion]
                        if !existing.isEmpty {
                            bases = existing
                        } else {
                            let snapshot = try await model.agentSnapshot(courseID: course.id)
                            let evidence = ai.assessments.archive.matching(courseKey: course.learningKey,
                                since: now.addingTimeInterval(-28 * 86400))
                            bases = try await Self.select(snapshot: snapshot, course: course, evidence: evidence,
                                                          journal: journal.archive, count: requestedCount, scope: schedule.scope)
                        }
                        let mathKinds = schedule.mathQuestionKinds
                        plan = try WeeklyPracticePlan(count: requestedCount, bases: bases,
                                                      mathKinds: mathKinds.isEmpty ? nil : mathKinds)
                        try Task.checkCancellation()
                        try store.savePlan(run.id, plan: plan)
                        refresh()
                    }
                    var completed = run.plan == nil ? [] : run.questions
                    let historical = store.runs.lazy.filter { $0.courseID == run.courseID && $0.id != run.id && $0.state == .ready }
                        .prefix(4).flatMap { $0.questions.map(\.question) }
                    let total = plan.slots.count
                    activities.note(run.id, "已选定 \(total) 道依据题，正在生成第 1 题")
                    while !plan.remaining(after: completed).isEmpty {
                        try Task.checkCancellation()
                        let batch = Array(plan.remaining(after: completed).prefix(1))
                        activities.note(run.id, "正在生成第 \(completed.count + 1)–\(min(completed.count + batch.count, total)) 题，共 \(total) 题")
                        activities.progress(run.id, units: max(1, completed.count * 100 / total))
                        let previous = Array(historical) + completed.map(\.question)
                        let result = try await Self.generate(batch: batch, previous: previous, runID: run.id,
                                                             schedule: schedule, ai: ai,
                                                             onThinking: { [weak self] text in
                            self?.streamingReasoning[run.id] = text
                        },
                                                             onUpdate: { [weak self] text in
                            guard let self else { return }
                            self.streamingText[run.id] = text
                            AssistantBackgroundTasks.shared.note(run.id, "正在生成第 \(completed.count + 1)/\(total) 题，已收到 \(text.count) 字")
                        })
                        let checked = plan.checkBatch(result, requested: batch, excluding: previous)
                        try Task.checkCancellation()
                        guard !checked.accepted.isEmpty else {
                            throw ReaderError.course(checked.issue ?? WeeklyPracticePlanError.invalidVariant.localizedDescription)
                        }
                        try store.append(run.id, questions: checked.accepted)
                        completed += checked.accepted
                        streamingText[run.id] = nil
                        streamingReasoning[run.id] = nil
                        refresh()
                        activities.progress(run.id, units: completed.count * 100 / total)
                    }
                    try Task.checkCancellation()
                    try store.finish(run.id)
                    success = true
                } catch {
                    streamingText[run.id] = nil
                    streamingReasoning[run.id] = nil
                    let interrupted = Task.isCancelled || error is CancellationError
                    cause = error
                    let unavailable = AIConnectivity.permitsResume(error)
                    let reason = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                    let base = reason.hasSuffix("。") || reason.hasSuffix(".") ? String(reason.dropLast()) : reason
                    let message = interrupted ? "出卷已暂停，已出的题会保留。" : base + "（已出的题会保留，不会自动重试）"
                    failure = message
                    do { try store.interrupt(run.id, issue: message, waitingForNetwork: unavailable && !interrupted) }
                    catch { issue = error.localizedDescription }
                }
            }
            refresh()
            return true
        } catch {
            issue = error.localizedDescription
            return false
        }
    }

    private func refresh() {
        schedules = store?.schedules ?? []
        runs = store?.runs ?? []
    }

    private static func select(snapshot: CourseSnapshot, course: CourseSource, evidence: [QuestionAssessment],
                               journal: LearningArchive, count: Int, scope: String) async throws -> [WeeklyPracticeQuestion] {
        let byQuestion = Dictionary(grouping: evidence) { $0.reference.basis?.questionKey ?? $0.reference.questionKey }
        let weakPaths = Set(evidence.filter { $0.mastery != .independent }.map { $0.reference.basis?.path ?? $0.reference.source.path })
        let recent = journal.events.filter { $0.source.courseKey == course.learningKey && $0.kind == .opened }
            .sorted { $0.date > $1.date }.prefix(24)
        let roots = snapshot.course.manifest.sections.map(\.path).filter { $0 != "." }.sorted { $0.count > $1.count }
        func relativePath(_ path: String) -> String {
            guard let root = roots.first(where: { path.hasPrefix($0 + "/") }) else { return path }
            return String(path.dropFirst(root.count + 1))
        }
        let readPaths = Set(recent.map { relativePath($0.source.path) })
        let readFolders = Set(readPaths.map { ($0 as NSString).deletingLastPathComponent })
        let query = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        let documents = snapshot.course.documents.filter {
            query.isEmpty || $0.path.localizedStandardContains(query) || $0.source.localizedStandardContains(query)
        }
        let exercises = documents.filter { $0.kind == .exercise }
        func priority(_ path: String) -> Int {
            if weakPaths.contains(path) { return 0 }
            let comparable = relativePath(path)
            if readPaths.contains(comparable) { return 1 }
            if readFolders.contains((comparable as NSString).deletingLastPathComponent) { return 2 }
            return 3
        }
        let files = exercises.sorted {
            let l = priority($0.path), r = priority($1.path)
            return l == r ? $0.path.localizedStandardCompare($1.path) == .orderedAscending : l < r
        }
        let parser = ExercisePDFRenderer()
        var weak: [WeeklyPracticeQuestion] = []
        var other: [String: [WeeklyPracticeQuestion]] = [:]
        var knownDigests: Set<String> = []
        var paths: [String] = []
        for file in files.prefix(20) {
            try Task.checkCancellation()
            let sourceDigest = StudySource.hash(file.source)
            let questions = try await parser.questions(in: file.source)
            for item in questions {
                var source = StudySource(courseID: course.id, kind: file.kind.rawValue, path: file.path, anchor: item.anchor,
                                         fingerprint: sourceDigest, courseKey: course.learningKey)
                source.questionNumber = item.number
                guard let reference = QuestionAssessmentReference(source: source, title: item.label, question: item.request),
                      knownDigests.insert(reference.questionDigest).inserted else { continue }
                let attempts = (byQuestion[reference.questionKey] ?? []).sorted { $0.date > $1.date }
                let newest = attempts.first
                if let newest, newest.mastery != .independent {
                    let obstacle = newest.obstacle
                    let samples = Array(attempts.prefix(while: { $0.mastery != .independent }).filter { $0.obstacle == obstacle })
                    let reason = obstacle.map { "本题或关联变式近期 \(samples.count) 次自评卡在「\($0.title)」。" }
                        ?? "最近一次自评为「\(newest.mastery.title)」。"
                    let evidence = samples.map(\.id)
                    weak.append(.init(title: item.label, question: item.question, answer: item.answer, reason: reason,
                                      source: reference, evidenceIDs: evidence,
                                      target: PracticeTarget(obstacle: obstacle, firstStep: newest.firstStep,
                                                             hintLevel: newest.evidence.hintLevel,
                                                             error: newest.evidence.error,
                                                             reflection: newest.reflection,
                                                             evidenceIDs: evidence)))
                } else {
                    let reason = priority(file.path) <= 2 ? "回顾近期读过的练习或章节。" : "补充课程中的其他考点。"
                    if other[file.path] == nil { paths.append(file.path) }
                    other[file.path, default: []].append(.init(title: item.label, question: item.question, answer: item.answer,
                                                               reason: reason, source: reference))
                }
            }
            if paths.count >= count && priority(file.path) > 0 { break }
        }
        var selected = Array(weak.prefix(max(1, count - 1)))
        let weakFolders = Set(selected.compactMap { $0.source?.source.path }.map { ($0 as NSString).deletingLastPathComponent })
        if selected.count < count, !weakFolders.isEmpty,
           let review = paths.first(where: { !weakFolders.contains(($0 as NSString).deletingLastPathComponent) }),
           let item = other[review]?.removeFirst() {
            selected.append(item)
        }
        var row = 0
        while selected.count < count {
            let before = selected.count
            for path in paths where selected.count < count {
                if let items = other[path], items.indices.contains(row) { selected.append(items[row]) }
            }
            if before == selected.count { break }
            row += 1
        }
        if selected.count < count { selected += weak.dropFirst(max(1, count - 1)).prefix(count - selected.count) }
        if selected.isEmpty {
            let notes = documents.filter { $0.kind == .note }.sorted {
                let left = priority($0.path), right = priority($1.path)
                return left == right ? $0.path.localizedStandardCompare($1.path) == .orderedAscending : left < right
            }
            selected = Array(notes.lazy.compactMap { file in
                let topic = String(file.source.prefix(3500)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard topic.count >= 60 else { return nil }
                let title = (file.path as NSString).lastPathComponent
                let source = StudySource(courseID: course.id, kind: file.kind.rawValue, path: file.path,
                    anchor: "chapter", fingerprint: StudySource.hash(file.source), courseKey: course.learningKey)
                guard let reference = QuestionAssessmentReference(source: source, title: title, question: topic) else { return nil }
                return WeeklyPracticeQuestion(title: title, question: topic, answer: "", reason: "依据课程章节 " + title, source: reference)
            }.prefix(count))
        }
        return selected
    }

    private static func generate(batch: [WeeklyPracticePlan.Slot], previous: [String],
                                 runID: UUID, schedule: StudySchedule, ai: AIWorkspace,
                                 onThinking: @escaping @MainActor (String) -> Void,
                                 onUpdate: @escaping @MainActor (String) -> Void) async throws -> [WeeklyPracticeVariant] {
        struct TargetContext: Encodable {
            let obstacle: String?
            let firstStep: String?
            let hintLevel: Int?
            let error: String?
            let reflection: String?
        }
        struct Basis: Encodable {
            let question: String
            let answer: String
            let reason: String
            let target: TargetContext?

            init(_ question: WeeklyPracticeQuestion) {
                self.question = String(question.question.prefix(1400))
                answer = String(question.answer.prefix(1200))
                reason = question.reason
                target = question.target.map { value in
                    TargetContext(obstacle: value.obstacle?.rawValue, firstStep: value.firstStep?.rawValue,
                                  hintLevel: value.hintLevel,
                                  error: value.error.map { String($0.prefix(500)) },
                                  reflection: value.reflection.map { String($0.prefix(800)) })
                }
            }
        }
        struct Target: Encodable {
            let slotID: UUID
            let focus: String
            let mathKind: String?
            let basis: Basis
            let related: Basis?
        }
        struct Request: Encodable {
            let targets: [Target]
            let alreadyAsked: [String]
            let scope: String
            let difficulty: String
            let format: String
        }
        struct Reply: Decodable { let variants: [WeeklyPracticeVariant] }
        let mathDifficulty = schedule.mathDifficulty
        let mathKind = batch.first?.mathKind
        let request = Request(targets: batch.map {
            .init(slotID: $0.id, focus: $0.focus.rawValue, mathKind: $0.mathKind?.rawValue,
                  basis: .init($0.basis), related: $0.related.map(Basis.init))
        }, alreadyAsked: previous.suffix(8).map { String($0.prefix(160)) },
           scope: schedule.scope, difficulty: mathDifficulty.rawValue, format: schedule.kind.title)
        let payload = try JSONEncoder().encode(request)
        let sessionID = runID
        let system = StudySchedule.mathGenerationSystemPrompt(difficulty: mathDifficulty,
                                                              formulaRules: ai.settings.formulaRules,
                                                              mathKind: mathKind)
        let message = AIMessage(role: .user, text: String(decoding: payload, as: UTF8.self))
        let response = try await ai.streamedResponse(system: system, message: message, sessionID: sessionID,
                                                     onThinking: onThinking, onUpdate: onUpdate)
        guard let output = try? JSONDecoder().decode(Reply.self, from: Data(response.utf8)) else {
            throw WeeklyPracticePlanError.invalidVariant
        }
        return output.variants
    }
}
