import Foundation
import AICore
import StudyLibrary

struct MacAIConversationContext: Equatable {
    let title: String
    let documentIncluded: Bool
    let courseID: String
    let kind: String
    let path: String
}

@MainActor
final class MacAIService: ObservableObject {
    static let keyService = "chatgpt.nice114514.MathLearning.ai"

    @Published private(set) var settings = AISettings()
    @Published private(set) var learningMemory = LearningMemory()
    @Published private(set) var history: [StudySummary] = []
    @Published private(set) var conversation: AIConversation?
    @Published private(set) var conversationContext: MacAIConversationContext?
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

    func explain(_ material: AIMaterial, includeDocument: Bool, action: AISelectionAction = .explain,
                 reasoning: AIReasoning? = nil) {
        do {
            let session = try makeConversation(material: material, action: action, includeDocument: includeDocument,
                                               reasoning: reasoning)
            session.retry()
            conversation = session
            let source = material.source ?? material.chapter?.source
            conversationContext = MacAIConversationContext(title: material.title, documentIncluded: includeDocument,
                                                           courseID: source?.courseID ?? "", kind: source?.kind ?? "",
                                                           path: source?.path ?? "")
            isRunning = true
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    @discardableResult
    func ask(_ question: String, document: String, title: String, source: StudySource?,
             hintLevel: AIHintTier? = nil, reasoning: AIReasoning? = nil) -> Bool {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let cleanTitle = title.isEmpty ? "问 AI" : title
        do {
            let chapter = source.map { AIMessage.Chapter(source: $0, title: title) }
            let material = AIMaterial(title: cleanTitle, text: trimmed, document: document,
                                      source: source, chapter: chapter)
            let session = try makeConversation(material: material, action: .home, includeDocument: !document.isEmpty,
                                               hintLevel: hintLevel, reasoning: reasoning)
            session.retry()
            conversation = session
            conversationContext = MacAIConversationContext(title: cleanTitle, documentIncluded: !document.isEmpty,
                                                           courseID: source?.courseID ?? "", kind: source?.kind ?? "",
                                                           path: source?.path ?? "")
            isRunning = true
            issue = nil
            return true
        } catch {
            issue = error.localizedDescription
            return false
        }
    }

    /// One-shot answer for the iPhone relay queue and local tasks. It uses the
    /// Mac's configured text profile without replacing `conversation` or
    /// publishing `isRunning`, so background work never interrupts the panel.
    func answer(prompt: String, document: String = "", title: String = "",
                history: [AssistantRelayMessage] = [], hintLevel: AIHintTier? = nil,
                onPartial: (@Sendable (String) async -> Void)? = nil) async throws -> String {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AIError.empty }
        guard let profile = settings.profile(forImage: false) else { throw AIError.configuration }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let materialTitle = trimmedTitle.isEmpty ? "Mac 接力" : trimmedTitle
        var historyMessages: [AIMessage] = []
        for item in history {
            let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            historyMessages.append(.init(role: item.role == "assistant" ? .assistant : .user, text: text))
        }
        while let first = historyMessages.first, first.role != .user { historyMessages.removeFirst() }
        let maxHistory = AIInputBudget.maximumMessages - 1
        if historyMessages.count > maxHistory {
            historyMessages = Array(historyMessages.suffix(maxHistory))
            while let first = historyMessages.first, first.role != .user { historyMessages.removeFirst() }
        }
        var messages: [AIMessage] = []
        if let first = historyMessages.first {
            let firstMaterial = AIMaterial(title: materialTitle, text: first.text, document: document)
            messages.append(try firstMaterial.message(includeDocument: !document.isEmpty))
            messages.append(contentsOf: historyMessages.dropFirst())
            messages.append(AIMessage(role: .user, text: trimmed))
        } else {
            let material = AIMaterial(title: materialTitle, text: trimmed, document: document)
            messages.append(try material.message(includeDocument: !document.isEmpty))
        }
        try AIInputBudget.validate(messages)
        let contextMaterial = AIMaterial(title: materialTitle,
                                         text: historyMessages.first?.text ?? trimmed,
                                         document: document)
        let context = AIContextBuilder.build(settings: settings, material: contextMaterial, action: .home,
                                             includeDocument: !document.isEmpty, learningMemory: learningMemory,
                                             socratic: false, hintLevel: hintLevel)
        let request = AIRequest(profile: profile, key: try key(for: profile), system: context.system,
                                messages: messages, sessionID: UUID().uuidString)
        let stream = AnswerPartialStream()
        do {
            _ = try await AIClient().generate(request, onText: { text in
                if await stream.accept(text, isFinal: false), let onPartial {
                    await onPartial(text)
                }
            })
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw error
        }
        let answer = (await stream.current).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { throw AIError.empty }
        if let onPartial { await onPartial(answer) }
        return answer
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
            let source = record.source
            let included = !(record.citationSources?.isEmpty ?? true)
            conversationContext = MacAIConversationContext(title: record.title, documentIncluded: included,
                                                           courseID: source?.courseID ?? "", kind: source?.kind ?? "",
                                                           path: source?.path ?? "")
            isRunning = session.running
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    var canUndoHistoryDelete: Bool { study?.canUndo == true }

    func deleteHistory(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        if let conversation, ids.contains(conversation.id) { clearConversation() }
        do {
            try study?.delete(ids)
            refreshHistory()
        } catch { issue = error.localizedDescription }
    }

    func undoDeleteHistory() {
        do {
            try study?.undo()
            refreshHistory()
        } catch { issue = error.localizedDescription }
    }

    func allStudyRecords() throws -> [StudyRecord] {
        guard let study else { throw CocoaError(.fileReadUnknown) }
        return try study.records()
    }

    func applySyncedStudies(_ records: [StudyRecord], deleting ids: Set<UUID>) throws {
        guard let study else { throw CocoaError(.fileReadUnknown) }
        let existing = try study.records()
        let existingByID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        let removed = ids.intersection(Set(existingByID.keys))
        if !removed.isEmpty {
            if let conversation, removed.contains(conversation.id) { clearConversation() }
            try study.deleteRemote(removed)
        }
        for record in records {
            var merged = record
            if let old = existingByID[record.id] {
                var versions = Dictionary(uniqueKeysWithValues: old.versions.map { ($0.id, $0) })
                for version in record.versions {
                    if versions[version.id] == nil || record.updatedAt >= old.updatedAt { versions[version.id] = version }
                }
                merged.versions = versions.values.sorted { $0.date < $1.date }
                if old.updatedAt > record.updatedAt {
                    merged.updatedAt = old.updatedAt
                    merged.title = old.title
                    merged.titleEdited = old.titleEdited
                    merged.position = old.position
                }
            }
            guard merged.hasAnswer else { continue }
            try study.upsert(merged, explicit: true)
        }
        refreshHistory()
    }

    func stop() {
        conversation?.stop()
        isRunning = false
    }

    func clearConversation() {
        conversation?.stop()
        conversation = nil
        conversationContext = nil
        isRunning = false
    }

    func clearConversationIfStale(courseID: String, kind: String, path: String) {
        guard let context = conversationContext else { return }
        let hadLocation = !context.courseID.isEmpty || !context.path.isEmpty
        let pathChanged = context.path != path
        let courseChanged = !context.courseID.isEmpty && !courseID.isEmpty && context.courseID != courseID
        if courseChanged || (hadLocation && pathChanged) {
            clearConversation()
        }
    }

    @discardableResult
    func followUp(_ text: String, hintLevel: AIHintTier? = nil, reasoning: AIReasoning? = nil) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let conversation,
              !conversation.running, !conversation.answer.isEmpty else { return false }
        conversation.reasoningOverride = reasoning
        conversation.followUp(trimmed, hintLevel: hintLevel)
        return true
    }

    func makeConversation(material: AIMaterial, action: AISelectionAction, includeDocument: Bool,
                          comment: String = "", hintLevel: AIHintTier? = nil,
                          reasoning: AIReasoning? = nil) throws -> AIConversation {
        guard let profile = settings.profile(forImage: material.image != nil) else {
            throw material.image == nil ? AIError.configuration : AIError.imageUnsupported
        }
        let context = AIContextBuilder.build(settings: settings, material: material, action: action,
                                             includeDocument: includeDocument, learningMemory: learningMemory,
                                             socratic: settings.socraticExplanations, hintLevel: hintLevel)
        let session = AIConversation(title: material.title, profile: profile, key: try key(for: profile),
                                     system: context.system,
                                     initial: try material.message(includeDocument: includeDocument, comment: comment),
                                     actionTitle: action.title, material: material, action: action,
                                     socratic: settings.socraticExplanations, citationSources: context.citations,
                                     reasoning: reasoning, hintLevel: hintLevel)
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

    func settingsUpdate(_ updated: AISettings) throws {
        try settingsStore.save(updated)
        settings = updated
        issue = nil
    }

    func clearLearningMemory() {
        var updated = learningMemory
        updated.clear()
        do {
            try memoryStore.save(updated)
            learningMemory = updated
            issue = nil
        } catch { issue = "无法清空学习档案：" + error.localizedDescription }
    }

    @discardableResult
    func saveLearnerProfile(_ profile: LearnerProfile?) -> Bool {
        var updated = learningMemory
        updated.profile = profile?.hasContent == true ? profile : nil
        do {
            try memoryStore.save(updated)
            learningMemory = updated
            issue = nil
            return true
        } catch {
            issue = "无法保存学习画像：" + error.localizedDescription
            return false
        }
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
        if updated.suggestionProfileID == profile.id { updated.suggestionProfileID = nil }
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

private actor AnswerPartialStream {
    private(set) var current = ""
    private var lastEmit = Date.distantPast

    func accept(_ value: String, isFinal: Bool) -> Bool {
        current = value
        let now = Date()
        guard isFinal || value.isEmpty || now.timeIntervalSince(lastEmit) >= 0.4 else { return false }
        lastEmit = now
        return true
    }
}
