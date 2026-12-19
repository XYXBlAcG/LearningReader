import Foundation
import Combine

public struct AIChatTurn: Equatable, Sendable {
    public let id: String
    public let role: AIMessage.Role
    public let text: String

    public static func thread(question: String, input: [AIMessage], answer: String) -> [Self] {
        let initial = Self(id: "initial", role: .user, text: question)
        let history = input.enumerated().map { index, message in
            Self(id: "turn-" + String(index), role: message.role, text: message.displayMarkdown())
        }
        let current = Self(id: "turn-" + String(input.count), role: .assistant, text: answer)
        return [initial] + history + (answer.isEmpty ? [] : [current])
    }
}

@MainActor
public final class AIConversation:ObservableObject,Identifiable {
    @Published public private(set) var thinking=false
    @Published public private(set) var thoughtCompleted=false
    @Published public private(set) var record:StudyRecord
    public let id:UUID
    public var title:String { record.title }
    public var actionTitle:String { record.action.title }
    public let profile:AIProfile
    public var messages:[AIMessage] { [record.initial]+(current?.input ?? []) }
    public var answer:String { current?.answer ?? "" }
    public var running:Bool { current?.status == .generating }
    public private(set) var interruption: Error?
    public var issue:String? { current?.issue }
    public var transcript:String {current?.transcript ?? ""}
    public var chatTurns: [AIChatTurn] { AIChatTurn.thread(question: record.initial.displayMarkdown(fallback: record.question), input: current?.input ?? [], answer: answer) }
    public let socratic:Bool
    public let initialHintLevel: AIHintTier?
    public let citationSources:[AICitationSource]
    public var canContinueHint:Bool {!running && !answer.isEmpty && current?.stage == .hint}
    public var canRequestHint:Bool {!running && !answer.isEmpty}
    public var currentHintLevel: AIHintTier? {current?.hintLevel}
    public var citations:[AICitationSource] {current?.citations ?? []}
    public var currentVersion: StudyVersion? { current }
    private var selectedVersionID:UUID?
    private var currentIndex:Int? {if let selectedVersionID {return record.versions.firstIndex{$0.id==selectedVersionID}};return record.versions.indices.last}
    private var current:StudyVersion? {currentIndex.map{record.versions[$0]}}
    public var supportsInteractiveChoices = false
    public var reasoningOverride: AIReasoning?
    public var onUpdate:((StudyRecord)->Void)?
    public var onUsage:((AIUsage,StudyVersion)->Void)?
    private let client:AIClient
    private let key:String
    private var task:Task<Void,Never>?
    private var generation=UUID()

    public init(title:String,profile:AIProfile,key:String,system:String,initial:AIMessage,actionTitle:String="讲一讲",client:AIClient=AIClient(),material:AIMaterial?=nil,action:AISelectionAction?=nil,socratic:Bool=false,citationSources:[AICitationSource]=[],restored:StudyRecord?=nil,selectedVersionID:UUID?=nil,reasoning:AIReasoning?=nil,hintLevel:AIHintTier?=nil) {
        self.selectedVersionID=selectedVersionID
        self.client=client;self.profile=profile;self.key=key;self.socratic=socratic;self.reasoningOverride=reasoning
        let incomingSystem = system.isEmpty ? (restored?.system ?? "") : system
        let initialLevel = hintLevel
            ?? AIContextBuilder.detectedHintLevel(in: incomingSystem)
            ?? restored?.action.hintTier
            ?? restored?.versions.reversed().compactMap(\.hintLevel).first
        self.initialHintLevel = initialLevel
        var value=restored ?? StudyRecord(material:material ?? AIMaterial(title:title,text:title),initial:initial,system:incomingSystem,action:action ?? AISelectionAction(title:actionTitle,prompt:""))
        self.citationSources=value.citationSources ?? citationSources
        if !self.citationSources.isEmpty {value.citationSources=self.citationSources}
        record=value;id=value.id
        var baseSystem = AIContextBuilder.strippingHintInstruction(from: incomingSystem)
        if initialLevel != nil, value.action.hintTier != nil {
            baseSystem = AIContextBuilder.strippingPrompt(value.action.prompt, from: baseSystem)
        }
        record.system=baseSystem
    }
    public func stop() { endGeneration(status: .stopped, issue: nil) }

    public func interrupt(_ reason: String) { endGeneration(status: .interrupted, issue: reason) }

    private func endGeneration(status: StudyStatus, issue: String?) {
        generation = UUID()
        task?.cancel()
        task = nil
        if running, let index = currentIndex {
            record.versions[index].status = status
            record.versions[index].issue = issue
            publish()
        }
    }
    @discardableResult
    public func resumeInterrupted() -> Bool {
        guard let index = currentIndex, record.versions[index].status == .interrupted else { return false }
        let version = record.versions[index]
        generate(input: version.input, stage: version.stage, resuming: index)
        return true
    }
    public func retry() {
        if resumeInterrupted() { return }
        let level = current?.hintLevel ?? initialHintLevel
        let stage = current?.stage ?? level.map { $0 == .full ? .full : .hint } ?? (socratic ? .hint : nil)
        generate(input:current?.input ?? [], stage:stage, hintLevel:level)
    }
    public func continueExplanation() {
        guard canContinueHint,let current else{return}
        let request="我已经思考过上面的提示。请给出完整、严谨的解答，包含必要推导、结论和易错点。"
        let input=current.input+[.init(role:.assistant,text:current.answer),.init(role:.user,text:request)]
        do{try AIInputBudget.validate([record.initial]+input);generate(input:input,stage:.full,hintLevel:.full)}
        catch {
            if let index=currentIndex {record.versions[index].issue=error.localizedDescription;publish()}
        }
    }

    private func generate(input:[AIMessage],stage:StudyStage?=nil,hintLevel:AIHintTier?=nil,overrideHintLevel:Bool=false,resuming:Int?=nil) {
        stop()
        thinking=false;thoughtCompleted=false
        interruption = nil
        let index = resuming ?? record.versions.count
        let effectiveHintLevel: AIHintTier?
        if overrideHintLevel {
            effectiveHintLevel = hintLevel
        } else if let hintLevel {
            effectiveHintLevel = hintLevel
        } else if let resuming {
            effectiveHintLevel = record.versions[resuming].hintLevel ?? initialHintLevel
        } else {
            effectiveHintLevel = current?.hintLevel
                ?? record.versions.reversed().compactMap(\.hintLevel).first
                ?? initialHintLevel
        }
        if resuming != nil {
            record.versions[index].status = .generating
            record.versions[index].issue = nil
            if record.versions[index].hintLevel == nil {
                record.versions[index].hintLevel = effectiveHintLevel
            }
        } else {
            selectedVersionID = nil
            var version = StudyVersion(input:input,model:profile.modelID,service:profile.name,stage:stage)
            version.hintLevel = effectiveHintLevel
            record.versions.append(version)
        }
        publish()
        let token=generation
        let interactive = supportsInteractiveChoices
        var system = AIContextBuilder.applyingHintLevel(effectiveHintLevel, to: record.system)
        if interactive { system += "\n\n" + AIPracticePrompts.interactiveChoices }
        let request=AIRequest(profile:profile,key:key,system:system,messages:[record.initial]+input,sessionID:id.uuidString,reasoning:reasoningOverride)
        task=Task { [weak self,client] in
            do {
                let usage = try await client.generate(request,onThinking:{ [weak self] text in
                    guard let target=self else {return}
                    await MainActor.run {
                        guard target.generation==token,!target.thoughtCompleted else {return}
                        target.thinking=true
                    }
                }) { [weak self] text in
                    guard let target=self else { return }
                    await MainActor.run {
                        guard target.generation==token else { return }
                        if !text.isEmpty && target.thinking {target.thinking=false;target.thoughtCompleted=true}
                        target.record.versions[index].answer=text;target.publish()
                    }
                }
                guard let self,self.generation==token else { return }
                let original = self.record.versions[index].answer
                let parsed = AIQuiz.parse(original, complete: true)
                let question = input.last?.text ?? request.messages.first?.text ?? ""
                let requested = question.contains(AIPracticePrompts.practiceQuestions) || question.contains(AIPracticePrompts.repairChoices)
                if interactive, parsed.invalid || (requested && parsed.quiz == nil) {
                    let messages = [AIMessage(role: .user, text: AIPracticePrompts.repairChoices + "\n\n" + original)]
                    let repair = AIRequest(profile: self.profile, key: self.key, system: AIPracticePrompts.interactiveChoices,
                                           messages: messages, sessionID: UUID().uuidString, reasoning: self.reasoningOverride)
                    let repaired = AIQuizRepairResponse()
                    let repairUsage = try? await client.generate(repair, onText: { await repaired.replace($0) })
                    guard self.generation == token else { return }
                    if let repairUsage { self.onUsage?(repairUsage, self.record.versions[index]) }
                    guard self.generation == token else { return }
                    let result = await repaired.text
                    if AIQuiz.parse(result, complete: true).quiz != nil {
                        self.record.versions[index].answer = (parsed.invalid && !parsed.body.isEmpty ? parsed.body + "\n\n" : "") + result
                    } else if requested && !parsed.invalid {
                        self.record.versions[index].answer = original + "\n\n" + AIQuiz.fence + "\n{}\n```"
                    }
                }
                self.record.versions[index].usage=usage
                let cited=AICitationBuilder.cited(in:self.record.versions[index].answer,self.citationSources)
                if !cited.isEmpty {self.record.versions[index].citations=cited}
                self.record.versions[index].status = .complete
                if let usage { self.onUsage?(usage,self.record.versions[index]) }
                self.task=nil;self.publish()
            } catch {
                guard let self,self.generation==token else { return }
                self.record.versions[index].status = .interrupted
                if !Task.isCancelled {
                    self.interruption = error
                    self.record.versions[index].issue = error.localizedDescription
                }
                self.task=nil;self.publish()
            }
        }
    }
    /// Appends a Mac relay answer as a normal assistant turn of this
    /// conversation. Idempotent by relay task ID; the turn is rendered and
    /// persisted through the regular `onUpdate` path.
    @discardableResult
    public func appendRelayTurn(prompt: String, answer: String, taskID: UUID,
                                completedAt: Date = Date(), model: String = "Mac",
                                hintTier: AIHintTier? = nil) -> Bool {
        let markdown = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let userText = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !markdown.isEmpty, !userText.isEmpty, !running else { return false }
        if record.versions.contains(where: { $0.relayTaskID == taskID }) { return true }
        let previous = current
        var input = previous?.input ?? []
        if let previous, !previous.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            input.append(.init(role: .assistant, text: previous.answer))
        }
        input.append(.init(role: .user, text: userText))
        var version = StudyVersion(input: input, model: model, service: "Mac 接力", stage: nil)
        version.date = completedAt
        version.answer = markdown
        version.status = .complete
        version.hintLevel = hintTier
        version.relayTaskID = taskID
        selectedVersionID = nil
        record.versions.append(version)
        publish()
        return true
    }

    public func studyItemsRequest() throws -> AIRequest {
        guard !running else { throw AIError.generation("请等待当前回答完成。") }
        let currentAnswer=current?.answer ?? ""
        guard !currentAnswer.isEmpty else { throw AIError.generation("当前还没有可整理的讲解。") }
        let instruction="请根据上面的对话生成复习题目和概念闪卡。只输出约定的 JSON。"
        var messages=[record.initial]+(current?.input ?? [])
        messages.append(.init(role:.assistant,text:currentAnswer))
        messages.append(.init(role:.user,text:instruction))
        try AIInputBudget.validate(messages)
        return AIRequest(profile:profile,key:key,system:record.system+"\n\n"+AIPrompts.studyItems,messages:messages,sessionID:id.uuidString,reasoning:reasoningOverride)
    }
    public func followUp(_ text:String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        do { try followUp(.init(role: .user, text: value)) }
        catch { if let index = currentIndex { record.versions[index].issue = error.localizedDescription; publish() } }
    }

    /// Sends a real user message with an explicitly selected hint tier. Passing
    /// `nil` for `hintLevel` clears the tier for this turn; the tier instruction
    /// lives only in the system prompt, never inside the user message.
    public func followUp(_ text: String, hintLevel: AIHintTier?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        do { try followUp(.init(role: .user, text: value), hintLevel: hintLevel) }
        catch { if let index = currentIndex { record.versions[index].issue = error.localizedDescription; publish() } }
    }

    public func followUp(_ message: AIMessage) throws {
        try performFollowUp(message, hintLevel: nil, overrideHintLevel: false)
    }

    public func followUp(_ message: AIMessage, hintLevel: AIHintTier?) throws {
        try performFollowUp(message, hintLevel: hintLevel, overrideHintLevel: true)
    }

    private func performFollowUp(_ message: AIMessage, hintLevel: AIHintTier?, overrideHintLevel: Bool) throws {
        guard !running, !message.text.isEmpty, !answer.isEmpty, message.role == .user else { return }
        guard message.image == nil || profile.supportsImages else { throw AIError.imageUnsupported }
        let input = (current?.input ?? []) + [.init(role: .assistant, text: answer), message]
        try AIInputBudget.validate([record.initial] + input)
        let stage: StudyStage? = overrideHintLevel
            ? hintLevel.map { $0 == .full ? .full : .hint }
            : current?.stage
        generate(input: input, stage: stage, hintLevel: hintLevel, overrideHintLevel: overrideHintLevel)
    }
    private func publish() { record.updatedAt=Date();onUpdate?(record) }
    deinit { task?.cancel() }
}


private actor AIQuizRepairResponse {
    private(set) var text = ""
    func replace(_ value: String) { text = value }
}
