import Foundation
import AICore
import StudyLibrary

@MainActor
final class MacAIService: ObservableObject {
    static let keyService = "chatgpt.nice114514.MathLearning.ai"

    @Published private(set) var settings = AISettings()
    @Published private(set) var learningMemory = LearningMemory()
    @Published private(set) var history: [StudySummary] = []
    @Published private(set) var conversation: AIConversation?
    @Published private(set) var isRunning = false
    @Published var issue: String?

    private let settingsStore: AISettingsStore
    private let memoryStore: LearningMemoryStore
    let study: StudyStore?
    private var saveTask: Task<Void, Never>?

    init() {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LearningReader/AI")
        settingsStore = AISettingsStore(url: root.appendingPathComponent("settings.json"))
        memoryStore = LearningMemoryStore(url: root.appendingPathComponent("learning-memory.json"))
        do { settings = try settingsStore.load() }
        catch { issue = "无法读取 AI 设置：" + error.localizedDescription }
        do { learningMemory = try memoryStore.load() }
        catch { issue = "无法读取学习档案：" + error.localizedDescription }
        do { study = try StudyStore() }
        catch {
            study = nil
            issue = "无法打开本地讲解库：" + error.localizedDescription
        }
        refreshHistory()
    }

    var hasProfile: Bool { settings.profile(forImage: false) != nil }
    var keyService: String { Self.keyService }
    var followUpBlocked: Bool {
        guard let conversation else { return false }
        return !conversation.running && conversation.answer.isEmpty
    }

    func refreshHistory() {
        history = (try? study?.summaries()) ?? []
    }

    func explain(_ material: AIMaterial, includeDocument: Bool, action: AISelectionAction = .explain) {
        do {
            let session = try makeConversation(material: material, action: action, includeDocument: includeDocument)
            session.retry()
            conversation = session
            isRunning = true
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    @discardableResult
    func ask(_ question: String, document: String, title: String, source: StudySource?) -> Bool {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        do {
            let chapter = source.map { AIMessage.Chapter(source: $0, title: title) }
            let material = AIMaterial(title: title.isEmpty ? "问 AI" : title, text: trimmed, document: document,
                                      source: source, chapter: chapter)
            let session = try makeConversation(material: material, action: .home, includeDocument: !document.isEmpty)
            session.retry()
            conversation = session
            isRunning = true
            issue = nil
            return true
        } catch {
            issue = error.localizedDescription
            return false
        }
    }

    /// One-shot answer for the iPhone relay queue. It deliberately does not replace
    /// `conversation` or publish `isRunning`, so background work never interrupts
    /// the panel the user is reading.
    func answer(prompt: String, document: String = "", title: String = "") async throws -> String {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AIError.empty }
        guard let profile = settings.profile(forImage: false) else { throw AIError.configuration }
        let material = AIMaterial(title: title.isEmpty ? "Mac 接力" : title, text: trimmed, document: document)
        let context = AIContextBuilder.build(settings: settings, material: material, action: .home,
                                             includeDocument: !document.isEmpty, learningMemory: learningMemory,
                                             socratic: false)
        let session = AIConversation(title: material.title, profile: profile, key: try key(for: profile),
                                     system: context.system,
                                     initial: try material.message(includeDocument: !document.isEmpty),
                                     actionTitle: "Mac 接力", material: material, action: .home,
                                     socratic: false, citationSources: context.citations)
        session.supportsInteractiveChoices = false
        session.retry()
        let deadline = Date().addingTimeInterval(300)
        while true {
            if Task.isCancelled {
                session.stop()
                throw CancellationError()
            }
            if !session.running {
                let answer = session.answer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !answer.isEmpty { return session.answer }
                if let issue = session.issue { throw AIError.generation(issue) }
                let status = session.record.versions.last?.status
                if status == .complete { throw AIError.empty }
                throw AIError.generation("Mac 接力回答未完成。")
            }
            if Date() >= deadline {
                session.stop()
                throw AIError.generation("Mac 接力回答超时，请稍后重试。")
            }
            try await Task.sleep(for: .milliseconds(150))
        }
    }

    func resume(_ record: StudyRecord) {
        guard let profile = settings.profile(forImage: false) else {
            issue = AIError.configuration.localizedDescription
            return
        }
        var record = record
        if let index = record.versions.indices.last, record.versions[index].status == .generating {
            record.versions[index].status = .interrupted
        }
        do {
            let session = AIConversation(title: record.title, profile: profile, key: try key(for: profile),
                                         system: record.system, initial: record.initial, restored: record)
            attach(session)
            conversation = session
            isRunning = session.running
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    func deleteHistory(_ ids: Set<UUID>) {
        do {
            try study?.delete(ids)
            refreshHistory()
        } catch { issue = error.localizedDescription }
    }

    func stop() {
        conversation?.stop()
        isRunning = false
    }

    func clearConversation() {
        conversation?.stop()
        conversation = nil
        isRunning = false
    }

    @discardableResult
    func followUp(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let conversation,
              !conversation.running, !conversation.answer.isEmpty else { return false }
        conversation.followUp(trimmed)
        return true
    }

    func makeConversation(material: AIMaterial, action: AISelectionAction, includeDocument: Bool,
                          comment: String = "") throws -> AIConversation {
        guard let profile = settings.profile(forImage: material.image != nil) else {
            throw material.image == nil ? AIError.configuration : AIError.imageUnsupported
        }
        let context = AIContextBuilder.build(settings: settings, material: material, action: action,
                                             includeDocument: includeDocument, learningMemory: learningMemory,
                                             socratic: settings.socraticExplanations)
        let session = AIConversation(title: material.title, profile: profile, key: try key(for: profile),
                                     system: context.system,
                                     initial: try material.message(includeDocument: includeDocument, comment: comment),
                                     actionTitle: action.title, material: material, action: action,
                                     socratic: settings.socraticExplanations, citationSources: context.citations)
        // MacAnswerView cannot render zhixu-quiz blocks, so don't ask the model for them.
        session.supportsInteractiveChoices = false
        attach(session)
        return session
    }

    func key(for profile: AIProfile) throws -> String {
        guard let data = try KeychainStore.read(service: Self.keyService, account: profile.id.uuidString),
              let key = String(data: data, encoding: .utf8), !key.isEmpty else { throw AIError.missingKey }
        return key
    }

    func updateBehavior(socratic: Bool? = nil, autoSave: Bool? = nil, includeDocument: Bool? = nil) {
        var updated = settings
        if let socratic { updated.socraticExplanations = socratic }
        if let autoSave { updated.autoSaveExplanations = autoSave }
        if let includeDocument { updated.includeDocumentByDefault = includeDocument }
        guard updated != settings else { return }
        updated.updatedAt = Date()
        do {
            try settingsStore.save(updated)
            settings = updated
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    func setDefaultProfile(_ id: UUID?, image: Bool) {
        var updated = settings
        if image {
            guard let id, let profile = updated.profiles.first(where: { $0.id == id }), profile.supportsImages else { return }
            updated.imageProfileID = id
        } else {
            guard id == nil || updated.profiles.contains(where: { $0.id == id }) else { return }
            updated.textProfileID = id
        }
        guard updated != settings else { return }
        updated.updatedAt = Date()
        do {
            try settingsStore.save(updated)
            settings = updated
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    func save(profile: AIProfile, key: String) throws {
        _ = try profile.endpoint()
        var updated = settings
        if let index = updated.profiles.firstIndex(where: { $0.id == profile.id }) { updated.profiles[index] = profile }
        else { updated.profiles.append(profile) }
        if updated.textProfileID == nil { updated.textProfileID = profile.id }
        if !profile.supportsImages, updated.imageProfileID == profile.id { updated.imageProfileID = nil }
        updated.updatedAt = Date()
        try settingsStore.save(updated)
        if !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try KeychainStore.save(Data(key.utf8), service: Self.keyService, account: profile.id.uuidString)
        }
        settings = updated
        issue = nil
    }

    func remove(_ profile: AIProfile) throws {
        var updated = settings
        updated.profiles.removeAll { $0.id == profile.id }
        if updated.textProfileID == profile.id { updated.textProfileID = updated.profiles.first?.id }
        if updated.imageProfileID == profile.id { updated.imageProfileID = nil }
        updated.updatedAt = Date()
        try settingsStore.save(updated)
        try KeychainStore.save(nil, service: Self.keyService, account: profile.id.uuidString)
        settings = updated
    }

    private func attach(_ session: AIConversation) {
        session.onUpdate = { [weak self] record in
            guard let self else { return }
            let running = record.versions.last?.status == .generating
            if self.isRunning != running { self.isRunning = running }
            self.receive(record)
        }
    }

    private func receive(_ record: StudyRecord) {
        guard settings.autoSaveExplanations, record.hasAnswer,
              study?.isDeleted(record.id) != true else { return }
        saveTask?.cancel()
        let finished = record.versions.last?.status != .generating
        saveTask = Task { [weak self] in
            if !finished {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
            }
            self?.persist(record)
        }
    }

    private func persist(_ record: StudyRecord) {
        do {
            try study?.upsert(record)
            refreshHistory()
        } catch { issue = "无法保存讲解：" + error.localizedDescription }
    }
}
