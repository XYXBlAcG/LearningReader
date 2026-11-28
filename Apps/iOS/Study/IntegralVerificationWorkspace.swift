import Foundation
import SwiftUI
import AICore
import PracticeCore

struct IntegralVerificationDraft: Codable, Identifiable {
    struct Result: Codable {
        let verification: QuestionVerification
        let markdown: String

        func matches(_ input: IntegralVerificationInput) -> Bool {
            let input = input.normalized
            return verification.target == input.target && verification.formula == input.candidate &&
                verification.variable == input.variable && verification.checkedInterval == input.interval &&
                verification.basis == input.mode
        }
    }

    struct Entry: Codable {
        var input: IntegralVerificationInput
        var inputRevision = 0
        var transcriptions: [UUID: [String]] = [:]
        var latestTranscription: UUID?
        var symbolic: Result?
        var reviews: [UUID: Result] = [:]
        var latestReview: UUID?
        var issue: String?
        var localReference: String?
        var photo = false

        init(problem: IntegralQuestionContext.Problem?) {
            input = .init(target: problem?.integrand ?? "", candidate: "",
                          variable: problem?.variable ?? "x", interval: problem?.interval ?? "", mode: .integrand)
        }

        var candidates: [String] { latestTranscription.flatMap { transcriptions[$0] } ?? [] }
        var opinion: Result? { latestReview.flatMap { reviews[$0] } }

        mutating func addTranscription(_ candidates: [String], run: UUID, revision: Int) {
            transcriptions[run] = candidates
            latestTranscription = run
            if inputRevision == revision, input.candidate.isEmpty, candidates.count == 1 {
                input.candidate = candidates[0]
            }
        }
    }

    let id: UUID
    let context: IntegralQuestionContext
    var selection: Int
    var entries: [Int: Entry] = [:]
    let created: Date

    init(context: IntegralQuestionContext) {
        id = UUID()
        self.context = context
        created = .now
        selection = context.problems.count == 1 ? 0 : -1
    }

    var problem: IntegralQuestionContext.Problem? {
        let problems = context.problems
        return problems.indices.contains(selection) ? problems[selection] : nil
    }

    var entry: Entry { entries[selection] ?? Entry(problem: problem) }
}

@MainActor
final class IntegralVerificationWorkspace: ObservableObject {
    @Published private(set) var drafts: [UUID: IntegralVerificationDraft] = [:]
    @Published private(set) var running: [UUID: String] = [:]
    @Published private(set) var storageIssue: String?
    private var requests: [UUID: Task<Void, Never>] = [:]
    private let engine = IntegralCAS()
    private var localCalculation: UUID?
    private let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? URL.applicationSupportDirectory.appendingPathComponent("LearningReader/IntegralVerification", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: self.directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "draft" {
            do {
                let draft = try JSONDecoder().decode(IntegralVerificationDraft.self, from: Data(contentsOf: file))
                drafts[draft.id] = draft
            } catch { storageIssue = "有核验草稿无法读取。" }
        }
    }

    func open(_ context: IntegralQuestionContext) -> UUID {
        if let draft = drafts.values.first(where: {
            $0.context.sourceKey == context.sourceKey && $0.context.fingerprint == context.fingerprint
        }) { return draft.id }
        let draft = IntegralVerificationDraft(context: context)
        save(draft)
        return draft.id
    }

    func previousDraft(for id: UUID) -> IntegralVerificationDraft? {
        guard let current = drafts[id] else { return nil }
        return drafts.values.filter { $0.context.sourceKey == current.context.sourceKey && $0.created < current.created }
            .max { $0.created < $1.created }
    }

    func select(_ index: Int, in id: UUID) {
        guard var draft = drafts[id], index != draft.selection,
              index == -1 || draft.context.problems.indices.contains(index) else { return }
        draft.selection = index
        save(draft)
    }

    func update(_ id: UUID, selection: Int? = nil, _ change: (inout IntegralVerificationDraft.Entry) -> Void) {
        guard var draft = drafts[id] else { return }
        let index = selection ?? draft.selection
        var value = draft.entries[index] ?? .init(problem: draft.context.problems.indices.contains(index) ? draft.context.problems[index] : nil)
        let prior = value.input
        change(&value)
        if prior != value.input { value.inputRevision += 1 }
        draft.entries[index] = value
        save(draft)
    }

    private var taskIDs: [UUID: UUID] = [:]
    func cancel(_ id: UUID) {
        if let taskID = taskIDs[id] { AssistantBackgroundTasks.shared.cancel(taskID) }
        else { requests[id]?.cancel() }
    }

    func resumeTask(_ destination: AssistantTaskDestination, revision: Int, ai: AIWorkspace) throws -> Bool {
        guard running[destination.id] == nil else { return false }
        guard var draft = drafts[destination.id], let selection = destination.selection, let taskID = destination.resultID else {
            throw AIError.generation("找不到这次积分核验的草稿。")
        }
        draft.selection = selection
        if storageIssue == nil, draft.entry.transcriptions[taskID] != nil || draft.entry.reviews[taskID] != nil {
            return AssistantBackgroundTasks.shared.completeSavedResult(taskID)
        }
        guard draft.entry.inputRevision == revision else {
            throw AIError.generation("公式或照片已经修改，请用当前内容重新核验。")
        }
        if destination.kind == .integralOCR {
            recognize(draft.id, ai: ai, selection: selection, taskID: taskID)
        } else {
            review(draft.id, ai: ai, selection: selection, taskID: taskID)
        }
        guard running[draft.id] != nil else {
            throw AIError.generation(drafts[draft.id]?.entries[selection]?.issue ?? "当前公式或照片无法核验。")
        }
        return true
    }

    func recognize(_ id: UUID, image: AIImage? = nil, ai: AIWorkspace, selection: Int? = nil, taskID: UUID = UUID()) {
        guard var draft = drafts[id], running[id] == nil else { return }
        draft.selection = selection ?? draft.selection
        let photoURL = directory.appendingPathComponent("\(id)-\(draft.selection).image")
        let cropped: AIImage
        do {
            if let image {
                try JSONEncoder().encode(image).write(to: photoURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                update(id, selection: draft.selection) { $0.photo = true; $0.inputRevision += 1 }
                draft.entries = drafts[id]?.entries ?? draft.entries
                cropped = image
            } else {
                cropped = try JSONDecoder().decode(AIImage.self, from: Data(contentsOf: photoURL))
            }
        } catch {
            update(id, selection: draft.selection) { $0.issue = "无法保存或读取裁剪照片：" + error.localizedDescription }
            return
        }
        perform(draft, label: "正在识别公式…", kind: .integralOCR, taskID: taskID) { entry, run in
            let candidates: [String]
            if let saved = try AssistantResumeStore.shared.response([String].self, id: run) { candidates = saved }
            else {
                candidates = try await IntegralVerificationAI.transcribe(cropped, workspace: ai)
                try Task.checkCancellation()
                try AssistantResumeStore.shared.saveResponse(candidates, id: run)
            }
            return { $0.addTranscription(candidates, run: run, revision: entry.inputRevision) }
        }
    }

    func removePhoto(_ id: UUID) {
        guard let draft = drafts[id] else { return }
        let photoURL = directory.appendingPathComponent("\(id)-\(draft.selection).image")
        do {
            if FileManager.default.fileExists(atPath: photoURL.path) { try FileManager.default.removeItem(at: photoURL) }
            update(id) { $0.photo = false; $0.inputRevision += 1 }
        } catch { update(id) { $0.issue = "无法移除裁剪照片：" + error.localizedDescription } }
    }

    func verify(_ id: UUID) {
        guard let draft = drafts[id], draft.entry.input.normalized.isValid else { return }
        perform(draft, label: "正在进行符号计算…") { [engine] entry, _ in
            let input = entry.input.normalized
            let data = try await engine.run(input.wire)
            let outcome = try JSONDecoder().decode(IntegralSymbolicResult.self, from: data)
            let verification = QuestionVerification(method: .symbolic, basis: outcome.mode, verdict: outcome.status,
                target: input.target, formula: input.candidate, variable: input.variable,
                checkedInterval: input.interval, detail: outcome.assessmentMarkdown)
            return { $0.symbolic = .init(verification: verification, markdown: outcome.summaryMarkdown) }
        }
    }

    func solveReference(_ id: UUID) {
        guard let draft = drafts[id], let problem = draft.problem else { return }
        perform(draft, label: "正在求参考原函数…") { [engine] _, _ in
            let input = IntegralVerificationInput(target: problem.integrand, candidate: "", variable: problem.variable,
                                                  interval: problem.interval, mode: .integrand)
            let data = try await engine.run(input.wire.merging(["operation": "integrate"]) { _, new in new })
            struct Outcome: Decodable { let formula: String?; let message: String }
            let outcome = try JSONDecoder().decode(Outcome.self, from: data)
            return { $0.localReference = outcome.formula; $0.issue = outcome.formula == nil ? outcome.message : nil }
        }
    }

    func review(_ id: UUID, ai: AIWorkspace, selection: Int? = nil, taskID: UUID = UUID()) {
        guard var draft = drafts[id] else { return }
        draft.selection = selection ?? draft.selection
        guard draft.entry.input.normalized.isValid else { return }
        perform(draft, label: "等待 AI 复核…", kind: .integralReview, taskID: taskID) { entry, run in
            let input = entry.input.normalized
            let outcome: IntegralVerificationAI.Opinion
            if let saved = try AssistantResumeStore.shared.response(IntegralVerificationAI.Opinion.self, id: run) { outcome = saved }
            else {
                outcome = try await IntegralVerificationAI.judge(input, workspace: ai)
                try Task.checkCancellation()
                try AssistantResumeStore.shared.saveResponse(outcome, id: run)
            }
            let verification = QuestionVerification(method: .ai, basis: input.mode, verdict: outcome.verdict,
                target: input.target, formula: input.candidate, variable: input.variable,
                checkedInterval: input.interval, detail: outcome.explanation)
            return {
                $0.reviews[run] = .init(verification: verification, markdown: outcome.explanation)
                $0.latestReview = run
            }
        }
    }

    private func perform(_ draft: IntegralVerificationDraft, label: String, kind: AssistantTaskDestination.Kind? = nil,
                         taskID: UUID = UUID(), operation: @escaping (IntegralVerificationDraft.Entry, UUID) async throws -> (inout IntegralVerificationDraft.Entry) -> Void) {
        let id = draft.id
        guard running[id] == nil else { return }
        if kind == nil {
            guard localCalculation == nil else {
                update(id) { $0.issue = "本地引擎正在核验另一道题，请稍后重试。" }
                return
            }
            localCalculation = id
        }
        running[id] = label
        update(id, selection: draft.selection) { $0.issue = nil }
        let run: @MainActor () async throws -> Void = {
            let apply = try await operation(draft.entry, taskID)
            try Task.checkCancellation()
            guard self.drafts[id] != nil else { throw CocoaError(.fileNoSuchFile) }
            self.update(id, selection: draft.selection, apply)
            if let issue = self.storageIssue { throw AIError.generation(issue) }
        }
        let finish: @MainActor (Error?) -> Void = { error in
            self.running[id] = nil
            self.requests[id] = nil
            self.taskIDs[id] = nil
            if let error {
                let info = (error as NSError).userInfo
                self.update(id, selection: draft.selection) {
                    $0.issue = info["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription
                }
            }
        }
        if let kind {
            let started = AssistantBackgroundTasks.shared.start(
                .init(kind: kind, id: id, selection: draft.selection, resultID: taskID),
                detail: draft.context.title, input: .integral(revision: draft.entry.inputRevision), onEnd: finish, operation: run)
            if started { taskIDs[id] = taskID }
            else { running[id] = nil }
        } else {
            requests[id] = Task {
                defer { localCalculation = nil }
                do { try await run(); finish(nil) }
                catch { finish(Task.isCancelled ? nil : error) }
            }
        }
    }

    private func save(_ draft: IntegralVerificationDraft) {
        drafts[draft.id] = draft
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent(draft.id.uuidString).appendingPathExtension("draft")
            try JSONEncoder().encode(draft).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            storageIssue = nil
        } catch { storageIssue = "核验草稿保存失败：" + error.localizedDescription }
    }
}
