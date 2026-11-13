import SwiftUI
import AICore

@MainActor
final class AIWorkspace: ObservableObject {
    static let keyService = "chatgpt.nice114514.MathLearning.ai"
    @Published private(set) var settings = AISettings()
    @Published private(set) var usage = AIUsageLedger()
    @Published var issue: String?
    let study=StudyWorkspace()
    let annotations=AnnotationWorkspace()
    let practice=PracticeWorkspace()
    private let store: AISettingsStore
    private let usageStore: AIUsageLedgerStore

    init() {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LearningReader/AI")
        store = AISettingsStore(url: root.appendingPathComponent("settings.json"))
        usageStore = AIUsageLedgerStore(url: root.appendingPathComponent("usage.json"))
        do { settings = try store.load() }
        catch { issue = "无法读取 AI 设置：" + error.localizedDescription }
        do { usage = try usageStore.load() }
        catch { issue = "无法读取 AI 用量：" + error.localizedDescription }
    }

    func monthlyUsage(now: Date = Date()) -> Double {
        let calendar = Calendar.current
        guard let start = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) else { return 0 }
        return usage.total(since: start, until: calendar.date(byAdding: .month, value: 1, to: start))
    }

    private func recordUsage(_ value: AIUsage, profile: AIProfile, sessionID: UUID, version: StudyVersion) {
        guard !usage.entries.contains(where: { $0.versionID == version.id }) else { return }
        var ledger = usage
        ledger.append(AIUsageEntry(profileID: profile.id, model: profile.modelID, service: profile.name, sessionID: sessionID.uuidString, versionID: version.id, usage: value))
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

    func remove(_ profile: AIProfile) {
        do {
            var updated = settings
            updated.profiles.removeAll { $0.id == profile.id }
            if updated.textProfileID == profile.id { updated.textProfileID = nil }
            if updated.imageProfileID == profile.id { updated.imageProfileID = nil }
            try store.save(updated)
            settings = updated
            try KeychainStore.save(nil, service: Self.keyService, account: profile.id.uuidString)
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    func conversation(for material: AIMaterial, action:AISelectionAction = .explain, includeDocument:Bool = true, autoSave:Bool = true) throws -> AIConversation {
        guard let profile = settings.profile(forImage: material.image != nil) else {
            throw material.image == nil ? AIError.configuration : AIError.imageUnsupported
        }
        let citations=AICitationBuilder.sources(for:material)
        let system=AIPrompts.system(settings:settings,image:material.image != nil,action:action,socratic:settings.socraticExplanations)+(citations.isEmpty ? "":"\n\n"+AICitationBuilder.instruction(citations))
        let session=AIConversation(title:material.title,profile:profile,key:try key(for:profile),system:system,initial:try material.message(includeDocument:includeDocument),actionTitle:action.title,material:material,action:action,socratic:settings.socraticExplanations,citationSources:citations)
        track(session,autoSave:autoSave)
        return session
    }
    func resume(_ record:StudyRecord,profile:AIProfile,versionID:UUID?=nil) throws -> AIConversation {
        let session=AIConversation(title:record.title,profile:profile,key:try key(for:profile),system:record.system,initial:record.initial,restored:record,selectedVersionID:versionID)
        track(session,autoSave:true)
        return session
    }
    private func track(_ session:AIConversation,autoSave:Bool = true) {
        session.onUpdate={ [weak self] record in
            guard let self else {return}
            self.study.receive(record,automatic:self.settings.autoSaveExplanations && autoSave)
        }
        session.onUsage={ [weak self, weak session] value, version in
            guard let self, let session else {return}
            self.recordUsage(value,profile:session.profile,sessionID:session.id,version:version)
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
        invocation?.cancel()
        invocation=AIInvocation(conversation:try workspace.resume(record,profile:profile,versionID:versionID))
    }
    func begin(_ command:AISelectionCommand,workspace:AIWorkspace) {
        invocation?.cancel()
        let run=AIInvocation(action:command.action,askForContext:workspace.settings.askForContext,includeDocument:workspace.settings.includeDocumentByDefault)
        invocation=run
        run.prepare(load:command.load)
    }
}

