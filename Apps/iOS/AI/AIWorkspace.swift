import SwiftUI
import AICore

struct LearningMemoryImportResult: Codable, Equatable {
    let changed: Int
    let noteCount: Int
}

enum RelayAnswerPlacement: Equatable {
    case current
    case stored
    case rebuilt
    case busy
    case fallback
}

@MainActor
final class AIWorkspace: ObservableObject {
    static let keyService = "chatgpt.nice114514.MathLearning.ai"
    @Published private(set) var settings = AISettings()
    @Published private(set) var learningMemory = LearningMemory()
    @Published private(set) var consolidatingMemory = false
    @Published private(set) var usage = AIUsageLedger()
    @Published var issue: String?
    let study=StudyWorkspace()
    let annotations=AnnotationWorkspace()
    let practice=PracticeWorkspace()
    let assessments = QuestionAssessmentWorkspace()
    let weeklyPapers = WeeklyPracticeWorkspace.shared
    let integralVerification = IntegralVerificationWorkspace()
    @Published private(set) var homeConversation: AIConversation?
    @Published private(set) var homeHistory: [HomeChatStore.Entry] = []
    private var runningConversations: [UUID: AIConversation] = [:]
    private var interruptedConversations: [UUID: AIConversation] = [:]
    private var pendingConversationDrafts: [UUID: AIConversationDraft] = [:]
    private var conversationSaveTasks: [UUID: Task<Void, Never>] = [:]
    private let homeChats: HomeChatStore
    private var homeIndex: HomeChatStore.Index?
    private var homePendingDrafts: [UUID: AIConversationDraft] = [:]
    private let store: AISettingsStore
    private let legacyExplanationPreferencesURL: URL
    private let memoryStore: LearningMemoryStore
    private var consolidationTask: Task<Void, Never>?
    private let usageStore: AIUsageLedgerStore

    init() {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LearningReader/AI")
        homeChats = HomeChatStore(root: root)
        store = AISettingsStore(url: root.appendingPathComponent("settings.json"))
        legacyExplanationPreferencesURL = root.appendingPathComponent("explanation-preferences.json")
        memoryStore = LearningMemoryStore(url: root.appendingPathComponent("learning-memory.json"))
        usageStore = AIUsageLedgerStore(url: root.appendingPathComponent("usage.json"))
        do { settings = try store.load() }
        catch { issue = "无法读取 AI 设置：" + error.localizedDescription }
        do { usage = try usageStore.load() }
        catch { issue = "无法读取 AI 用量：" + error.localizedDescription }
        do {
            learningMemory = try memoryStore.load()
            try migrateLegacyExplanationPreferences()
        } catch { issue = "无法读取学习档案：" + error.localizedDescription }
    }

    private func migrateLegacyExplanationPreferences() throws {
        guard FileManager.default.fileExists(atPath: legacyExplanationPreferencesURL.path) else { return }
        struct Legacy: Decodable {
            let instructions: String?
            let contexts: [ExplanationContext]?
        }
        let data = try Data(contentsOf: legacyExplanationPreferencesURL)
        let legacy = try JSONDecoder().decode(Legacy.self, from: data)
        if learningMemory.contexts.isEmpty, let contexts = legacy.contexts {
            learningMemory.contexts = contexts
        }
        if learningMemory.validatedInstructions == nil, let text = legacy.instructions, !text.isEmpty {
            learningMemory.instructions = text
        }
        try memoryStore.save(learningMemory)
        try FileManager.default.removeItem(at: legacyExplanationPreferencesURL)
    }

    func saveLearningMemory(_ memory: LearningMemory) {
        do {
            try memoryStore.save(memory)
            learningMemory = memory
            issue = nil
        } catch { issue = "无法保存学习档案：" + error.localizedDescription }
    }

    func addLearnerNote(_ note: LearnerNote) {
        var memory = learningMemory
        memory.add(note)
        saveLearningMemory(memory)
    }

    func updateLearnerNote(_ note: LearnerNote) {
        var memory = learningMemory
        memory.update(note)
        saveLearningMemory(memory)
    }

    func deleteLearnerNote(_ id: UUID) {
        var memory = learningMemory
        memory.delete(id)
        saveLearningMemory(memory)
    }

    func saveLearningContext(_ context: ExplanationContext) {
        var memory = learningMemory
        memory.saveContext(context)
        saveLearningMemory(memory)
    }

    func deleteLearningContext(_ id: UUID) {
        var memory = learningMemory
        memory.deleteContext(id)
        saveLearningMemory(memory)
    }

    func clearLearningMemory() {
        var memory = learningMemory
        memory.clear()
        saveLearningMemory(memory)
    }

    func refineLearningText(_ text: String) async throws -> Int {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 12 else { throw AIError.generation("请多写几句学习情况，或导入一段文档。") }
        struct Payload: Encodable {
            let existing: [String]
            let text: String
        }
        let payload = Payload(existing: learningMemory.activeNotes.map(\.summary), text: String(trimmed.prefix(30_000)))
        let data = try JSONEncoder().encode(payload)
        struct Reply: Decodable { let notes: [LearnerObservation] }
        let response = try await structuredResponse(
            system: AIPrompts.learningFromText,
            message: .init(role: .user, text: String(decoding: data, as: UTF8.self)),
            sessionID: UUID())
        let reply = try JSONDecoder().decode(Reply.self, from: Data(response.utf8))
        var memory = learningMemory
        let merged = memory.merging(reply.notes)
        memory = merged.profile
        saveLearningMemory(memory)
        return merged.changed
    }

    func runLearningImportTask(id: UUID, text: String) async throws {
        if (try? AssistantResultStore.shared.load(LearningMemoryImportResult.self, id: id)) != nil { return }
        let changed = try await refineLearningText(text)
        try AssistantResultStore.shared.save(LearningMemoryImportResult(changed: changed,
                                                                       noteCount: learningMemory.activeNotes.count), id: id)
    }

    func resumeLearningImportTask(_ destination: AssistantTaskDestination, text: String) -> Bool {
        if (try? AssistantResultStore.shared.load(LearningMemoryImportResult.self, id: destination.id)) != nil { return true }
        return AssistantBackgroundTasks.shared.start(destination, detail: "整理学习档案", input: .learningMemory(text: text)) { [weak self] in
            guard let self else { return }
            try await self.runLearningImportTask(id: destination.id, text: text)
        }
    }

    func consolidateLearningMemory(force: Bool = false) async {
        guard !consolidatingMemory else { return }
        guard force || learningMemory.shouldConsolidate() else { return }
        consolidatingMemory = true
        defer { consolidatingMemory = false }
        let evidence = LearningEvidenceBuilder.make(ai: self, memory: learningMemory)
        guard force || evidence.hasContent else { return }
        if !force, !learningMemory.shouldConsolidate(evidenceSignature: evidence.signature) { return }
        struct Payload: Encodable {
            let existing: [String]
            let evidence: LearningEvidence
        }
        let payload = Payload(existing: learningMemory.activeNotes.sorted { $0.updatedAt > $1.updatedAt }.prefix(80).map(\.summary),
                              evidence: evidence)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        do {
            struct Reply: Decodable { let notes: [LearnerObservation] }
            let response = try await structuredResponse(
                system: AIPrompts.learningConsolidation,
                message: .init(role: .user, text: String(decoding: data, as: UTF8.self)),
                sessionID: UUID())
            let reply = try JSONDecoder().decode(Reply.self, from: Data(response.utf8))
            var memory = learningMemory
            let changed = memory.consolidate(reply.notes, evidenceSignature: evidence.signature)
            saveLearningMemory(memory)
            if force, changed == 0 { issue = "这次没有发现新的学习证据。" }
        } catch is CancellationError {
        } catch {
            if force { issue = error.localizedDescription }
        }
    }

    private func scheduleConsolidationIfNeeded() {
        guard learningMemory.shouldConsolidate() else { return }
        consolidationTask?.cancel()
        consolidationTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await self?.consolidateLearningMemory()
        }
    }

    func beginHomeConversation(for material: AIMaterial, includeDocument: Bool, reasoning: AIReasoning? = nil, hintLevel: AIHintTier? = nil) throws {
        if homeIndex == nil { homeIndex = try homeChats.loadIndex() }
        let session = try conversation(for: material, action: .home, includeDocument: includeDocument, autoSave: false, reasoning: reasoning, hintLevel: hintLevel)
        homeConversation = session
        homeIndex?.selected = session.id
        track(session, autoSave: false, home: true)
        session.retry()
    }

    func restoreHomeConversation() {
        do {
            if homeIndex == nil { homeIndex = try homeChats.loadIndex() }
            homeHistory = homeIndex?.entries ?? []
            if homeConversation == nil, let id = homeIndex?.selected { try selectHomeConversation(id) }
        } catch { issue = "无法恢复问 AI 会话：" + error.localizedDescription }
    }

    func selectHomeConversation(_ id: UUID) throws {
        guard id != homeConversation?.id, var index = homeIndex, index.entries.contains(where: { $0.id == id }) else { return }
        flushHomeConversation()
        index = homeIndex ?? index
        let session: AIConversation
        if let existing = runningConversations[id] ?? interruptedConversations.values.first(where: { $0.id == id }) {
            session = existing
        } else {
            var draft = try homeChats.load(id)
            guard let profile = settings.profiles.first(where: { $0.id == draft.profileID }) else { throw AIError.configuration }
            if let version = draft.record.versions.last, version.status == .generating,
               let checkpoint = try? AssistantResultStore.shared.load(AIConversationDraft.self, id: version.id),
               checkpoint.record.id == id, checkpoint.record.updatedAt > draft.record.updatedAt {
                draft = checkpoint
            }
            if let latest = draft.record.versions.indices.last, draft.record.versions[latest].status == .generating {
                draft.record.versions[latest].status = .interrupted
                draft.record.versions[latest].issue = "上次回答已中断。可继续当前回答。"
            }
            session = AIConversation(title: draft.record.title, profile: profile, key: try key(for: profile), system: draft.record.system,
                                     initial: draft.record.initial, restored: draft.record)
            track(session, autoSave: false, home: true)
        }
        index.selected = id
        try homeChats.select(index)
        homeIndex = index
        homeConversation = session
    }

    func deselectHomeConversation() {
        flushHomeConversation()
        homeConversation = nil
        guard var index = homeIndex else { return }
        index.selected = nil
        homeIndex = index
        do { try homeChats.select(index) }
        catch { issue = "无法更新问 AI 会话：" + error.localizedDescription }
    }

    func deleteHomeConversation(_ id: UUID) {
        do {
            if homeConversation?.id == id {
                homeConversation?.stop()
                homeConversation = nil
            }
            runningConversations[id] = nil
            interruptedConversations = interruptedConversations.filter { $0.value.id != id }
            var index = try homeIndex ?? homeChats.loadIndex()
            try homeChats.delete(id, from: &index)
            homeIndex = index
            homeHistory = index.entries
        } catch { issue = "无法删除对话：" + error.localizedDescription }
    }

    /// Places a Mac answer into the original iPhone conversation. The current
    /// home conversation is updated in place; an archived conversation is
    /// loaded and saved without switching selection; when the original was
    /// deleted a new conversation is rebuilt from the task history so context
    /// is not lost. Returns `.busy` if the target conversation is generating.
    @discardableResult
    func placeRelayAnswer(task: AssistantRelayTask, result: AssistantRelayResult) -> RelayAnswerPlacement {
        guard let rawMarkdown = result.markdown else { return .fallback }
        let markdown = rawMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = task.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !markdown.isEmpty, !prompt.isEmpty else { return .fallback }
        let targetID = (result.conversationID ?? task.conversationID).flatMap(UUID.init(uuidString:))
        let hintLevel = (result.hintTier ?? task.hintTier).flatMap(AIHintTier.init(rawValue:))
        let model = result.cli ?? "Mac"

        if let targetID, let session = homeConversation, session.id == targetID {
            if session.running { return .busy }
            return session.appendRelayTurn(prompt: prompt, answer: markdown, taskID: result.taskID,
                                           completedAt: result.completedAt, model: model,
                                           hintTier: hintLevel) ? .current : .busy
        }

        if let targetID {
            if homeIndex == nil { homeIndex = try? homeChats.loadIndex() }
            if let draft = try? homeChats.load(targetID),
               let profile = settings.profiles.first(where: { $0.id == draft.profileID }) ?? settings.profile(forImage: false),
               let key = try? key(for: profile) {
                var record = draft.record
                if let last = record.versions.indices.last, record.versions[last].status == .generating {
                    record.versions[last].status = .interrupted
                    record.versions[last].issue = "上次回答已中断。已收到的内容仍可查看，可继续当前回答。"
                }
                let session = AIConversation(title: record.title, profile: profile, key: key,
                                             system: record.system, initial: record.initial,
                                             restored: record, hintLevel: hintLevel)
                if session.running { return .busy }
                track(session, autoSave: false, home: true)
                guard session.appendRelayTurn(prompt: prompt, answer: markdown, taskID: result.taskID,
                                              completedAt: result.completedAt, model: model,
                                              hintTier: hintLevel) else { return .busy }
                return .stored
            }
        }

        guard let profile = settings.profile(forImage: false), let key = try? key(for: profile) else {
            return .fallback
        }
        var rawMessages: [AssistantRelayMessage] = []
        for item in task.history ?? [] {
            let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            rawMessages.append(.init(role: item.role == "assistant" ? "assistant" : "user", text: text))
        }
        rawMessages.append(.init(role: "user", text: prompt))
        while let first = rawMessages.first, first.role != "user" { rawMessages.removeFirst() }
        guard let first = rawMessages.first else { return .fallback }
        let firstText = first.text
        let document = task.document ?? ""
        let providedTitle = task.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fallbackTitle = String(firstText.replacingOccurrences(of: "\n", with: " ").prefix(60))
        let title = providedTitle.isEmpty ? fallbackTitle : providedTitle
        let material = AIMaterial(title: title.isEmpty ? "Mac 接力" : title, text: firstText,
                                   document: document, question: firstText)
        let context = AIContextBuilder.build(settings: settings, material: material, action: .home,
                                             includeDocument: !document.isEmpty,
                                             learningMemory: learningMemory,
                                             socratic: settings.socraticExplanations, hintLevel: nil)
        guard let initial = try? material.message(includeDocument: !document.isEmpty) else { return .fallback }
        var record = StudyRecord(material: material, initial: initial, system: context.system, action: .home)
        record.id = targetID ?? UUID()
        record.createdAt = result.completedAt
        record.updatedAt = result.completedAt
        var input: [AIMessage] = []
        for item in rawMessages.dropFirst() {
            input.append(AIMessage(role: item.role == "assistant" ? .assistant : .user, text: item.text))
        }
        var version = StudyVersion(input: input, model: model, service: "Mac 接力", stage: nil)
        version.date = result.completedAt
        version.answer = markdown
        version.status = .complete
        version.hintLevel = hintLevel
        version.relayTaskID = result.taskID
        record.versions = [version]
        let session = AIConversation(title: record.title, profile: profile, key: key,
                                     system: record.system, initial: record.initial,
                                     actionTitle: "问 AI", material: material, action: .home,
                                     socratic: settings.socraticExplanations,
                                     citationSources: context.citations, restored: record,
                                     hintLevel: hintLevel)
        let draft = AIConversationDraft(profileID: profile.id, record: session.record)
        if targetID == nil || homeConversation == nil {
            if homeIndex == nil { homeIndex = try? homeChats.loadIndex() }
            if homeIndex == nil { homeIndex = HomeChatStore.Index() }
            homeConversation = session
            homeIndex?.selected = session.id
            track(session, autoSave: false, home: true)
            homePendingDrafts[session.id] = draft
            flushHomeConversation()
            return .rebuilt
        } else {
            do {
                var index = try homeIndex ?? homeChats.loadIndex()
                try homeChats.save(draft, in: &index)
                try homeChats.select(index)
                homeIndex = index
                homeHistory = index.entries
                return .stored
            } catch {
                self.issue = "无法保存 Mac 回答：" + error.localizedDescription
                return .fallback
            }
        }
    }

    func flushHomeConversation() {
        guard !homePendingDrafts.isEmpty else { return }
        do {
            var index = try homeIndex ?? homeChats.loadIndex()
            for draft in homePendingDrafts.values { try homeChats.save(draft, in: &index) }
            try homeChats.select(index)
            homeIndex = index
            homeHistory = index.entries
            homePendingDrafts.removeAll()
        } catch { issue = "无法保存问 AI 会话：" + error.localizedDescription }
    }

    func taskRecord(_ destination: AssistantTaskDestination) -> StudyRecord? {
        if let session = runningConversations[destination.id], session.record.versions.last?.id == destination.resultID { return session.record }
        if let id = destination.resultID,
           let draft = try? AssistantResultStore.shared.load(AIConversationDraft.self, id: id) { return draft.record }
        return study.record(destination.id)
    }

    func taskConversation(_ destination: AssistantTaskDestination) throws -> AIConversation? {
        if let running = runningConversations[destination.id] { return running }
        guard let id = destination.resultID else { return nil }
        if let interrupted = interruptedConversations[id] { return interrupted }
        if homeConversation?.id == destination.id { return homeConversation }
        let draft: AIConversationDraft
        if destination.kind == .ask, let latest = try? homeChats.load(destination.id) {
            draft = latest
        } else {
            draft = try AssistantResultStore.shared.load(AIConversationDraft.self, id: id)
        }
        guard let profile = settings.profiles.first(where: { $0.id == draft.profileID }) else { return nil }
        var record = draft.record
        if let index = record.versions.indices.last, record.versions[index].status == .generating {
            record.versions[index].status = .interrupted
            record.versions[index].issue = "上次回答已中断。已收到的内容仍可查看，可继续当前回答。"
        }
        let session = AIConversation(title: record.title, profile: profile, key: try key(for: profile), system: record.system,
            initial: record.initial, restored: record,
            selectedVersionID: record.versions.contains(where: { $0.id == id }) ? id : nil)
        let home = destination.kind == .ask
        if home, homeIndex == nil { homeIndex = try homeChats.loadIndex() }
        track(session, autoSave: destination.kind == .explanation, home: home)
        if session.currentVersion?.status == .interrupted { interruptedConversations[id] = session }
        return session
    }

    func resumeTask(_ destination: AssistantTaskDestination) throws -> Bool {
        guard runningConversations[destination.id] == nil else { return false }
        let archived = destination.kind == .ask ? try? homeChats.load(destination.id).record.versions.last : nil
        let newer = homeConversation?.id == destination.id ? homeConversation?.record.versions.last :
            archived ?? study.record(destination.id)?.versions.last
        guard newer == nil || newer?.id == destination.resultID else {
            throw AIError.generation("此会话已开始新一轮，请在原会话查看进度。")
        }
        if let id = destination.resultID,
           let version = taskRecord(destination)?.versions.first(where: { $0.id == id }),
           version.status == .complete {
            return AssistantBackgroundTasks.shared.completeSavedResult(id)
        }
        guard let session = try taskConversation(destination) else { throw AIError.configuration }
        return session.resumeInterrupted()
    }

    func flushTaskConversations() {
        for id in Array(pendingConversationDrafts.keys) { _ = persistConversation(id) }
    }

    private func persistConversation(_ id: UUID) -> Bool {
        conversationSaveTasks.removeValue(forKey: id)?.cancel()
        guard let draft = pendingConversationDrafts[id] else { return true }
        do {
            try AssistantResultStore.shared.save(draft, id: id)
            pendingConversationDrafts[id] = nil
            return true
        } catch {
            issue = "无法保存 AI 任务对话：" + error.localizedDescription
            return false
        }
    }

    func monthlyUsage(now: Date = Date()) -> Double {
        let calendar = Calendar.current
        guard let start = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) else { return 0 }
        return usage.total(since: start, until: calendar.date(byAdding: .month, value: 1, to: start))
    }

    func recordUsage(_ value: AIUsage, profile: AIProfile, sessionID: UUID, versionID: UUID) {
        guard !usage.entries.contains(where: { $0.versionID == versionID }) else { return }
        var ledger = usage
        ledger.append(AIUsageEntry(profileID: profile.id, model: profile.modelID, service: profile.name, sessionID: sessionID.uuidString, versionID: versionID, usage: value))
        do { try usageStore.save(ledger); usage = ledger }
        catch { issue = "无法保存 AI 用量：" + error.localizedDescription }
    }

    func key(for profile: AIProfile) throws -> String {
        guard let data = try KeychainStore.read(service: Self.keyService, account: profile.id.uuidString), let key = String(data: data, encoding: .utf8), !key.isEmpty else { throw AIError.missingKey }
        return key
    }

    func save(_ profile: AIProfile, key: String, asTextDefault:Bool = false) throws {
        _ = try profile.endpoint()
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AIError.missingKey }
        var updated = settings
        if let index = updated.profiles.firstIndex(where: { $0.id == profile.id }) { updated.profiles[index] = profile }
        else { updated.profiles.append(profile) }
        if updated.textProfileID == nil || asTextDefault { updated.textProfileID = profile.id }
        if !profile.supportsImages && updated.imageProfileID == profile.id { updated.imageProfileID = nil }
        let previous = try KeychainStore.read(service: Self.keyService, account: profile.id.uuidString)
        try KeychainStore.save(Data(key.trimmingCharacters(in: .whitespacesAndNewlines).utf8), service: Self.keyService, account: profile.id.uuidString)
        var saved = updated; saved.updatedAt = Date()
        do { try store.save(saved); settings = saved; issue = nil }
        catch {
            try KeychainStore.save(previous, service: Self.keyService, account: profile.id.uuidString)
            throw error
        }
    }

    func update(_ updated: AISettings) {
        var saved = updated; saved.updatedAt = Date()
        do { try store.save(saved); settings = saved; issue = nil }
        catch { issue = error.localizedDescription }
    }

    var explanationMode: ExplanationPromptMode {
        settings.explanationMode ?? .system
    }

    func useExplanationMode(_ mode: ExplanationPromptMode) {
        var updated = settings
        updated.explanationMode = mode
        update(updated)
    }

    func remove(_ profile: AIProfile) {
        do {
            var updated = settings
            updated.profiles.removeAll { $0.id == profile.id }
            if updated.textProfileID == profile.id { updated.textProfileID = nil }
            if updated.imageProfileID == profile.id { updated.imageProfileID = nil }
            if updated.suggestionProfileID == profile.id { updated.suggestionProfileID = nil }
            try store.save(updated)
            settings = updated
            try KeychainStore.save(nil, service: Self.keyService, account: profile.id.uuidString)
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    func conversation(for material: AIMaterial, action:AISelectionAction = .explain, includeDocument:Bool = true, autoSave:Bool = true,
                      temporary: Bool = false, comment: String = "", reasoning: AIReasoning? = nil,
                      compact: Bool = false, hintLevel: AIHintTier? = nil) throws -> AIConversation {
        guard let profile = settings.profile(forImage: material.image != nil) else {
            throw material.image == nil ? AIError.configuration : AIError.imageUnsupported
        }
        let level = hintLevel ?? action.hintTier
        let context = AIContextBuilder.build(settings: settings, material: material, action: action,
                                             includeDocument: includeDocument, learningMemory: learningMemory,
                                             socratic: settings.socraticExplanations, compact: compact, hintLevel: level)
        let citations = context.citations
        let system = context.system
        let session=AIConversation(title:material.title,profile:profile,key:try key(for:profile),system:system,initial:try material.message(includeDocument:includeDocument, comment: comment),actionTitle:action.title,material:material,action:action,socratic:settings.socraticExplanations,citationSources:citations,reasoning:reasoning,hintLevel:level)
        session.supportsInteractiveChoices = true
        if !temporary { track(session,autoSave:autoSave) }
        return session
    }
    func resume(_ record:StudyRecord,profile:AIProfile,versionID:UUID?=nil) throws -> AIConversation {
        let session=AIConversation(title:record.title,profile:profile,key:try key(for:profile),system:record.system,initial:record.initial,restored:record,selectedVersionID:versionID)
        track(session,autoSave:true)
        return session
    }
    private func track(_ session: AIConversation, autoSave: Bool = true, home: Bool = false) {
        session.supportsInteractiveChoices = true
        var activeVersion: UUID?
        var attempt: UUID?
        session.onUpdate = { [weak self, weak session] record in
            guard let self, let session, let version = session.currentVersion else { return }
            self.study.receive(record, automatic: self.settings.autoSaveExplanations && autoSave)
            let draft = AIConversationDraft(profileID: session.profile.id, record: record)
            if home {
                self.homePendingDrafts[record.id] = draft
            }
            if version.status == .generating {
                self.pendingConversationDrafts[version.id] = draft
                if activeVersion != version.id {
                    activeVersion = version.id
                    self.runningConversations[record.id] = session
                    self.interruptedConversations = self.interruptedConversations.filter { $0.value.id != record.id }
                    let saved = self.persistConversation(version.id)
                    if home { self.flushHomeConversation() }
                    attempt = AssistantBackgroundTasks.shared.begin(version.id,
                        destination: .init(kind: home ? .ask : .explanation, id: record.id, resultID: version.id),
                        detail: record.title, recoverable: saved, cancel: { [weak session] in session?.stop() }) { [weak session] in
                        session?.interrupt("系统暂停了后台任务，已保留收到的内容。")
                    }
                } else if self.conversationSaveTasks[version.id] == nil {
                    self.conversationSaveTasks[version.id] = Task { [weak self] in
                        do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
                        _ = self?.persistConversation(version.id)
                    }
                }
                AssistantBackgroundTasks.shared.progress(version.id, units: 5 + min(90, version.answer.utf8.count / 90))
            } else {
                if home { self.flushHomeConversation() }
                if activeVersion == version.id {
                    activeVersion = nil
                    self.pendingConversationDrafts[version.id] = draft
                    let saved = self.persistConversation(version.id)
                    self.runningConversations[record.id] = nil
                    if version.status == .interrupted, saved { self.interruptedConversations[version.id] = session }
                    AssistantBackgroundTasks.shared.finish(version.id, attempt: attempt, success: saved && version.status == .complete,
                        cancelled: version.status == .stopped, issue: saved ? version.issue : self.issue, error: session.interruption)
                    if version.status == .complete { self.scheduleConsolidationIfNeeded() }
                }
            }
        }
        session.onUsage={ [weak self, weak session] value, version in
            guard let self, let session else {return}
            self.recordUsage(value,profile:session.profile,sessionID:session.id,versionID:version.id)
        }
    }

}

@MainActor
final class AIInteraction: ObservableObject {
    @Published var invocation: AIInvocation?
    @Published var showSettings = false
    @Published var media: AIImageSource?
    func explain(_ material: AIMaterial, workspace: AIWorkspace) {
        begin(AISelectionCommand(action:.explain,load:{material}),workspace:workspace)
    }
    func resume(_ record:StudyRecord,profile:AIProfile,workspace:AIWorkspace,versionID:UUID?=nil) throws {
        if invocation?.conversation == nil { invocation?.cancel() }
        invocation=AIInvocation(conversation:try workspace.resume(record,profile:profile,versionID:versionID))
    }
    func begin(_ command:AISelectionCommand,workspace:AIWorkspace) {
        if invocation?.conversation == nil { invocation?.cancel() }
        let run=AIInvocation(action:command.action,askForContext:workspace.settings.askForContext,includeDocument:workspace.settings.includeDocumentByDefault, requestsComment: command.requestsComment, reasoning: command.reasoning, compact: command.compact)
        invocation=run
        run.prepare(load:command.load)
    }
}

