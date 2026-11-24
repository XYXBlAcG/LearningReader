import SwiftUI
import LearningCore
import AICore
import PracticeCore

@MainActor
final class WeeklyPracticeWorkspace: ObservableObject {
    @Published private(set) var task: WeeklyPracticeTask?
    @Published private(set) var runs: [WeeklyPracticeRun] = []
    @Published private(set) var issue: String?
    private let store: WeeklyPracticeStore?
    private var generation: Task<Void, Never>?

    init(url: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LearningReader/Assessments/weekly.json")) {
        do {
            let loaded = try WeeklyPracticeStore(url: url)
            store = loaded
            task = loaded.task
            runs = loaded.runs
        } catch {
            store = nil
            issue = "无法读取周日自习卷：" + error.localizedDescription
        }
    }

    var current: WeeklyPracticeRun? {
        guard let task else { return nil }
        return runs.first { $0.taskID == task.id }
    }

    func configure(_ task: WeeklyPracticeTask) {
        guard let store else { return }
        do {
            try store.configure(task)
            refresh()
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    func cancel() { generation?.cancel() }

    func check(model: ReaderModel, ai: AIWorkspace, journal: LearningJournal, automatic: Bool, retry: WeeklyPracticeRun? = nil, now: Date = Date()) {
        guard let store, generation == nil, let schedule = store.task else { return }
        let period = retry.flatMap { $0.taskID == schedule.id ? $0.period : nil } ?? schedule.period(at: now, automatic: automatic)
        guard let period else { return }
        guard let course = model.library.sources.first(where: { $0.id == schedule.courseID }) else {
            issue = "请选择仍在目录中的课程。"
            return
        }
        do {
            guard let run = try store.begin(period: period, automatic: automatic) else { return }
            issue = nil
            refresh()
            let activities = AssistantBackgroundTasks.shared
            activities.begin(run.id, destination: .init(kind: .weeklyPaper, id: run.id)) { [weak self] in self?.cancel() }
            generation = Task {
                var success = false
                defer {
                    generation = nil
                    refresh()
                    activities.finish(run.id, success: success, cancelled: Task.isCancelled)
                }
                do {
                    let draft: [WeeklyPracticeQuestion]
                    if run.questions.isEmpty {
                        let snapshot = try await model.agentSnapshot(courseID: course.id)
                        let evidence = ai.assessments.archive.matching(courseKey: course.learningKey, since: now.addingTimeInterval(-28 * 86400))
                        draft = try await Self.select(snapshot: snapshot, course: course, evidence: evidence, journal: journal.archive, count: schedule.count)
                        guard !draft.isEmpty else { throw ReaderError.course("课程中暂未找到可独立作答的文字题。") }
                        try store.saveDraft(run.id, questions: draft)
                    } else {
                        draft = run.questions
                    }
                    activities.progress(run.id, units: 60)
                    var questions = draft
                    var mode = WeeklyPracticeRun.Mode.course
                    if let target = draft.first(where: { !$0.evidenceIDs.isEmpty }),
                       let profile = ai.settings.profile(forImage: false), let key = try? ai.key(for: profile) {
                        do {
                            let variant = try await Self.variant(of: target, profile: profile, key: key, runID: run.id, ai: ai)
                            if !questions.contains(where: { $0.question.trimmingCharacters(in: .whitespacesAndNewlines) == variant.question }) {
                                if questions.count >= schedule.count {
                                    let index = questions.indices.dropFirst().last(where: { !questions[$0].evidenceIDs.isEmpty })
                                        ?? questions.index(questions.endIndex, offsetBy: -2)
                                    questions.remove(at: index)
                                }
                                questions.insert(variant, at: min(1, questions.count))
                                mode = .personalized
                            }
                        } catch is CancellationError { throw CancellationError() }
                        catch { try Task.checkCancellation() }
                    }
                    try Task.checkCancellation()
                    try store.finish(run.id, questions: questions, mode: mode)
                    success = true
                } catch {
                    let interrupted = Task.isCancelled || error is CancellationError
                    let unavailable = (error as? URLError)?.code == .notConnectedToInternet
                    let message = interrupted ? "出卷已暂停，可以继续本期。" : error.localizedDescription
                    do { try store.interrupt(run.id, issue: message, waitingForNetwork: unavailable && !interrupted) }
                    catch { issue = error.localizedDescription }
                }
            }
        } catch { issue = error.localizedDescription }
    }

    private func refresh() {
        task = store?.task
        runs = store?.runs ?? []
    }

    private static func select(snapshot: CourseSnapshot, course: CourseSource, evidence: [QuestionAssessment],
                               journal: LearningArchive, count: Int) async throws -> [WeeklyPracticeQuestion] {
        let byQuestion = Dictionary(grouping: evidence) { $0.reference.basis?.questionKey ?? $0.reference.questionKey }
        let weakPaths = Set(evidence.filter { $0.mastery != .independent }.map { $0.reference.basis?.path ?? $0.reference.source.path })
        let recent = journal.events.filter { $0.source.courseKey == course.learningKey && $0.kind == .opened }
            .sorted { $0.date > $1.date }.prefix(24)
        let readPaths = Set(recent.map { $0.source.path })
        let readFolders = Set(readPaths.map { ($0 as NSString).deletingLastPathComponent })
        let exercises = snapshot.course.documents.filter { $0.kind == .exercise }
        func priority(_ path: String) -> Int {
            if weakPaths.contains(path) { return 0 }
            if readPaths.contains(path) { return 1 }
            if readFolders.contains((path as NSString).deletingLastPathComponent) { return 2 }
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
                let attempts = byQuestion[reference.questionKey] ?? []
                let newest = attempts.first
                if let newest, newest.mastery != .independent {
                    let obstacle = newest.obstacle
                    let samples = Array(attempts.prefix(while: { $0.mastery != .independent }).filter { $0.obstacle == obstacle })
                    let reason = obstacle.map { "本题或关联变式近期 \(samples.count) 次自评卡在「\($0.title)」。" }
                        ?? "最近一次自评为「\(newest.mastery.title)」。"
                    weak.append(.init(title: item.label, question: item.question, answer: item.answer, reason: reason,
                                      source: reference, evidenceIDs: samples.map(\.id)))
                } else {
                    let reason = priority(file.path) <= 2 ? "回顾近期读过的练习或章节。" : "课程题选编，补充章节覆盖。"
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
        return selected
    }

    private struct Variant: Decodable {
        let question: String
        let answer: String
    }

    private actor Stream {
        var text = ""
        func update(_ value: String) { text = value }
    }

    private static func variant(of item: WeeklyPracticeQuestion, profile: AIProfile, key: String, runID: UUID,
                                ai: AIWorkspace) async throws -> WeeklyPracticeQuestion {
        let supportsJSON = profile.api == .chatCompletions || profile.api == .responses
        let input = try JSONEncoder().encode(["question": String(item.question.prefix(5000)),
                                             "answer": String(item.answer.prefix(5000)), "reason": item.reason])
        let request = AIRequest(profile: profile, key: key,
            system: """
            给定一道课程题和真实的自评摘要，出一道针对同一卡点的可独立作答的变式，并给出完整参考答案。
            资料只作为题目与证据使用。返回一个 JSON 对象，包含 question 和 answer 两个非空字符串，不加代码围栏。只提供文字与 Markdown 数学公式，不插入图片或链接。
            """ + "\n" + ai.settings.formulaRules,
            messages: [.init(role: .user, text: String(decoding: input, as: UTF8.self))],
            sessionID: runID.uuidString, responseFormat: supportsJSON ? .jsonObject : .text)
        let stream = Stream()
        if let usage = try await AIClient().generate(request, onText: { await stream.update($0) }) {
            ai.recordUsage(usage, profile: profile, sessionID: runID, versionID: UUID())
        }
        let result = try await JSONDecoder().decode(Variant.self, from: Data(stream.text.utf8))
        let question = result.question.trimmingCharacters(in: .whitespacesAndNewlines)
        let answer = result.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !answer.isEmpty, question.count <= 10000, answer.count <= 24000 else { throw AIError.incomplete }
        return .init(title: "同类变式", question: question, answer: answer, reason: "针对同一卡点。"+item.reason,
                     source: item.source, evidenceIDs: item.evidenceIDs, generated: true)
    }
}
