import SwiftUI
import LearningCore
import AICore

@MainActor
final class EnglishPaperWorkspace: ObservableObject {
    static let shared = EnglishPaperWorkspace()

    @Published private(set) var attempts: [EnglishAttempt] = []
    @Published private(set) var issue: String?
    @Published private(set) var photoJobs = Set<UUID>()
    @Published private(set) var photoFailures: [UUID: String] = [:]
    private let store: EnglishAttemptStore
    private var readable = true

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("LearningReader/EnglishPapers")) {
        store = EnglishAttemptStore(directory: directory)
        do { attempts = try store.attempts() }
        catch { issue = "无法读取英语作答：" + error.localizedDescription; readable = false }
    }

    func attempt(_ id: UUID) -> EnglishAttempt? { attempts.first { $0.id == id } }

    func associateLegacySamples(courseKey: String, papers: [EnglishPaper]) throws -> Int {
        var count = 0
        for var value in attempts {
            if value.associateLegacySamples(courseKey: courseKey, papers: papers) {
                try save(value)
                count += 1
            }
        }
        return count
    }

    func portableRecords() throws -> [EnglishAttempt] {
        guard readable else { throw ReaderError.course(issue ?? "英语作答存储无法访问。") }
        return attempts.filter { $0.courseKey != "english-practice-samples" }.map(\.syncCopy)
    }

    func importRecords(_ incoming: [EnglishAttempt]) throws {
        for record in incoming {
            let old = attempt(record.id)
            let merged = try old?.merging(record.syncCopy) ?? record.syncCopy
            if old != merged { try save(merged) }
        }
    }

    func open(_ paper: EnglishPaper, courseKey: String, fresh: Bool = false, onPaper: Bool = false,
              mode: EnglishAttempt.Mode? = nil) throws -> UUID {
        let matches = attempts.filter {
            $0.courseKey == courseKey && $0.paper.id == paper.id && $0.paper.revision == paper.revision
        }
        if !fresh, let existing = matches.first { return existing.id }
        var attempt = EnglishAttempt(courseKey: courseKey, paper: paper, onPaper: onPaper)
        attempt.setMode(mode)
        try save(attempt)
        return attempt.id
    }

    func reset(_ id: UUID) throws {
        guard var value = attempt(id) else { throw ReaderError.course("找不到这次英语作答。") }
        try? FileManager.default.removeItem(at: store.directory.appendingPathComponent(id.uuidString, isDirectory: true))
        value.reset()
        try save(value)
    }

    func reopen(_ partID: String, in id: UUID) throws {
        guard let value = attempt(id), let part = value.paper.submissionParts.first(where: { $0.id == partID }) else {
            throw ReaderError.invalidIndex
        }
        for question in value.paper.questions where value.paper.part(for: question)?.id == part.id {
            for page in value.pageIDs[question.id] ?? [] {
                try? FileManager.default.removeItem(at: pageURL(page, in: id))
            }
        }
        try update(id) { try $0.reopen(partID) }
    }

    @discardableResult
    func removeAttempts(paperID: String, courseKey: String) throws -> Int {
        let matches = attempts.filter { $0.paper.id == paperID && $0.courseKey == courseKey }
        for value in matches { try store.delete(value.id) }
        let removed = Set(matches.map(\.id))
        attempts.removeAll { removed.contains($0.id) }
        return matches.count
    }

    func update(_ id: UUID, _ edit: (inout EnglishAttempt) throws -> Void) throws {
        guard var value = attempt(id) else { throw ReaderError.course("找不到这次英语作答。") }
        try edit(&value)
        if value != attempt(id) { try save(value) }
    }

    func page(_ pageID: UUID, in attemptID: UUID) throws -> EnglishPhotoPage {
        try JSONDecoder().decode(EnglishPhotoPage.self, from: Data(contentsOf: pageURL(pageID, in: attemptID)))
    }

    @discardableResult
    func attach(_ image: AIImage, to questionID: String, attemptID: UUID) throws -> UUID {
        guard let attempt = attempt(attemptID) else { throw ReaderError.course("找不到这次作答。") }
        let page = EnglishPhotoPage(image: image)
        var value = attempt
        try value.setPages((value.pageIDs[questionID] ?? []) + [page.id], for: questionID)
        try save(page, in: attemptID)
        do { try save(value) }
        catch {
            try? FileManager.default.removeItem(at: pageURL(page.id, in: attemptID))
            throw error
        }
        return page.id
    }

    func save(_ page: EnglishPhotoPage, in attemptID: UUID) throws {
        let url = pageURL(page.id, in: attemptID)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(page).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func removePage(_ pageID: UUID, from questionID: String, attemptID: UUID) throws {
        try update(attemptID) { attempt in
            try attempt.setPages((attempt.pageIDs[questionID] ?? []).filter { $0 != pageID }, for: questionID)
        }
        try FileManager.default.removeItem(at: pageURL(pageID, in: attemptID))
    }

    func recognize(_ source: EnglishPhotoPage, in attemptID: UUID, with ai: AIWorkspace? = nil) {
        if let ai {
            do { try transcribe(source, in: attemptID, ai: ai, id: UUID(), original: source.transcript) }
            catch { photoFailures[source.id] = error.localizedDescription }
            return
        }
        guard photoJobs.insert(source.id).inserted else { return }
        photoFailures[source.id] = nil
        Task {
            defer { photoJobs.remove(source.id) }
            var page = source
            do {
                let value = try await EnglishPhotoRecognition.recognize(page.image.data)
                page.transcript = value.text
                page.needsReview = value.needsReview
                page.issue = nil
            } catch {
                page.issue = "本机无法转写。可用 AI 转写此页，或手动输入。"
            }
            do {
                if try self.page(source.id, in: attemptID) == source { try save(page, in: attemptID) }
            } catch { photoFailures[source.id] = error.localizedDescription }
        }
    }

    @discardableResult
    func transcribe(_ source: EnglishPhotoPage, in attemptID: UUID, ai: AIWorkspace, id: UUID, original: String) throws -> Bool {
        guard !photoJobs.contains(source.id) else { return false }
        guard let attempt = attempt(attemptID),
              let index = attempt.paper.questions.firstIndex(where: { attempt.pageIDs[$0.id]?.contains(source.id) == true }) else {
            throw ReaderError.course("这页作答照片已移除。")
        }
        let saved = try AssistantResumeStore.shared.response(String.self, id: id)
        guard source.transcript == original || source.transcript == saved else {
            throw ReaderError.course("这页转写已经编辑，可用当前内容继续作答。")
        }
        photoFailures[source.id] = nil
        let started = AssistantBackgroundTasks.shared.start(.init(kind: .englishOCR, id: attemptID, selection: index, resultID: id),
                    detail: attempt.paper.title + " · 照片转写", input: .englishOCR(pageID: source.id, original: original),
                    onEnd: { error in
                        self.photoJobs.remove(source.id)
                        if let error { self.photoFailures[source.id] = error.localizedDescription }
                    }) {
            let text: String
            if let saved { text = saved }
            else {
                text = try await EnglishPaperGrading.transcribe(source.image, workspace: ai, sessionID: id)
                try Task.checkCancellation()
                try AssistantResumeStore.shared.saveResponse(text, id: id)
            }
            try Task.checkCancellation()
            var page = try self.page(source.id, in: attemptID)
            guard page.transcript != text || page.issue != nil else { return }
            guard page.transcript == original else { throw ReaderError.course("已保留你编辑过的转写。") }
            page.transcript = text
            page.needsReview = true
            page.issue = nil
            try self.save(page, in: attemptID)
        }
        if started { photoJobs.insert(source.id) }
        return started
    }

    @discardableResult
    func grade(_ question: EnglishPaper.Question, in attemptID: UUID, ai: AIWorkspace, id: UUID = UUID()) -> Bool {
        if question.item.kind == .readingResponse, let materialID = question.section.materialID {
            do {
                return try gradeReading(materialID, in: attemptID, ai: ai, id: id, regrade: true)
            } catch { return false }
        }
        guard let attempt = attempt(attemptID), !attempt.editable(question),
              let answer = attempt.responses[question.id], !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let index = attempt.paper.questions.firstIndex(where: { $0.id == question.id }) else { return false }
        let tasks = AssistantBackgroundTasks.shared
        guard !tasks.activities.contains(where: {
            $0.destination.kind == .englishReview && $0.destination.id == attemptID &&
            $0.destination.selection == index && $0.state.isActive
        }) else { return false }
        let context = [question.section.instructions, attempt.paper.material(for: question.section)].compactMap { $0 }.joined(separator: "\n\n")
        return tasks.start(.init(kind: .englishReview, id: attemptID, selection: index, resultID: id),
                           detail: attempt.paper.title + " · 第 \(question.number) 题", input: .englishGrade(questionID: question.id, answer: answer)) {
            let grade = try await EnglishPaperGrading.grade(item: question.item, context: context, answer: answer, workspace: ai, sessionID: id)
            try Task.checkCancellation()
            try self.update(attemptID) {
                guard $0.responses[question.id] == answer else { throw ReaderError.course("作答已更改，请重新批改。") }
                if $0.grades[question.id]?.contains(grade) != true { try $0.record(grade, for: question.id) }
            }
        }
    }

    func gradeSubmitted(_ questionIDs: Set<String>, in id: UUID, ai: AIWorkspace) throws {
        guard let attempt = attempt(id), ai.settings.profile(forImage: false) != nil else { return }
        let opened = attempt.paper.questions.filter { questionIDs.contains($0.id) && $0.item.kind.extended }
        let passages = Set(opened.filter { $0.item.kind == .readingResponse }.compactMap(\.section.materialID))
        for materialID in passages.sorted() { try gradeReading(materialID, in: id, ai: ai) }
        for question in opened where question.item.kind != .readingResponse {
            grade(question, in: id, ai: ai)
        }
    }

    @discardableResult
    func gradeReading(_ materialID: String, in attemptID: UUID, ai: AIWorkspace, id: UUID = UUID(),
                      originalAnswers: [String: String]? = nil, regrade: Bool = false) throws -> Bool {
        guard let attempt = attempt(attemptID),
              let index = attempt.paper.questions.firstIndex(where: {
                  $0.item.kind == .readingResponse && $0.section.materialID == materialID
              }) else { return false }
        let requestedIDs = originalAnswers.map { Set($0.keys) }
        let batch = attempt.readingBatch(materialID: materialID, includeGraded: regrade || requestedIDs != nil,
                                         questionIDs: requestedIDs)
        if let originalAnswers, batch?.answers != originalAnswers {
            throw ReaderError.course("阅读作答已变更，请重新提交批改。")
        }
        guard let batch else { return false }
        let tasks = AssistantBackgroundTasks.shared
        guard !tasks.activities.contains(where: {
            $0.destination.kind == .englishReview && $0.destination.id == attemptID &&
            $0.destination.selection == index && $0.state.isActive
        }) else { return false }
        return tasks.start(.init(kind: .englishReview, id: attemptID, selection: index, resultID: id),
                           detail: attempt.paper.title + " · 阅读开放题",
                           input: .englishReadingGrade(materialID: materialID, answers: batch.answers)) {
            let grades = try await EnglishPaperGrading.grade(batch, workspace: ai, sessionID: id)
            try Task.checkCancellation()
            try self.update(attemptID) { current in
                guard batch.answers.allSatisfy({ current.responses[$0.key] == $0.value }) else {
                    throw ReaderError.course("阅读作答已变更，请重新提交批改。")
                }
                for result in grades where current.grades[result.questionID]?.last != result.grade {
                    try current.record(result.grade, for: result.questionID)
                }
            }
        }
    }

    private func pageURL(_ id: UUID, in attemptID: UUID) -> URL {
        store.directory.appendingPathComponent(attemptID.uuidString, isDirectory: true).appendingPathComponent(id.uuidString + ".json")
    }

    private func save(_ attempt: EnglishAttempt) throws {
        guard readable else { throw ReaderError.course(issue ?? "英语作答存储无法访问。") }
        try store.save(attempt)
        if let index = attempts.firstIndex(where: { $0.id == attempt.id }) { attempts[index] = attempt }
        else { attempts.insert(attempt, at: 0) }
    }
}
