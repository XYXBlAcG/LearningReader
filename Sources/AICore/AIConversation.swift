import Foundation
import Combine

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
    public var issue:String? { current?.issue }
    public var transcript:String {current?.transcript ?? ""}
    public let socratic:Bool
    public let citationSources:[AICitationSource]
    public var canContinueHint:Bool {!running && !answer.isEmpty && current?.stage == .hint}
    public var citations:[AICitationSource] {current?.citations ?? []}
    private var selectedVersionID:UUID?
    private var currentIndex:Int? {if let selectedVersionID {return record.versions.firstIndex{$0.id==selectedVersionID}};return record.versions.indices.last}
    private var current:StudyVersion? {currentIndex.map{record.versions[$0]}}
    public var onUpdate:((StudyRecord)->Void)?
    public var onUsage:((AIUsage,StudyVersion)->Void)?
    private let client:AIClient
    private let key:String
    private var task:Task<Void,Never>?
    private var generation=UUID()

    public init(title:String,profile:AIProfile,key:String,system:String,initial:AIMessage,actionTitle:String="讲一讲",client:AIClient=AIClient(),material:AIMaterial?=nil,action:AISelectionAction?=nil,socratic:Bool=false,citationSources:[AICitationSource]=[],restored:StudyRecord?=nil,selectedVersionID:UUID?=nil) {
        self.selectedVersionID=selectedVersionID
        self.client=client;self.profile=profile;self.key=key;self.socratic=socratic
        var value=restored ?? StudyRecord(material:material ?? AIMaterial(title:title,text:title),initial:initial,system:system,action:action ?? AISelectionAction(title:actionTitle,prompt:""))
        self.citationSources=value.citationSources ?? citationSources
        if !self.citationSources.isEmpty {value.citationSources=self.citationSources}
        record=value;id=value.id
        record.system=system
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
    public func retry() {
        generate(input:current?.input ?? [], stage:current?.stage ?? (socratic ? .hint:nil))
    }
    public func continueExplanation() {
        guard canContinueHint,let current else{return}
        let request="我已经思考过上面的提示。请给出完整、严谨的解答，包含必要推导、结论和易错点。"
        let input=current.input+[.init(role:.assistant,text:current.answer),.init(role:.user,text:request)]
        do{try AIInputBudget.validate([record.initial]+input);generate(input:input,stage:.full)}
        catch {
            if let index=currentIndex {record.versions[index].issue=error.localizedDescription;publish()}
        }
    }
    private func generate(input:[AIMessage],stage:StudyStage?=nil) {
        stop()
        thinking=false;thoughtCompleted=false
        selectedVersionID=nil
        record.versions.append(.init(input:input,model:profile.modelID,service:profile.name,stage:stage))
        publish()
        let token=generation
        let request=AIRequest(profile:profile,key:key,system:record.system,messages:[record.initial]+input,sessionID:id.uuidString)
        task=Task { [weak self,client] in
            do {
                let usage = try await client.generate(request,onThinking:{ [weak self] in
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
                        target.record.versions[target.record.versions.count-1].answer=text;target.publish()
                    }
                }
                guard let self,self.generation==token else { return }
                self.record.versions[self.record.versions.count-1].usage=usage
                let cited=AICitationBuilder.cited(in:self.record.versions[self.record.versions.count-1].answer,self.citationSources)
                if !cited.isEmpty {self.record.versions[self.record.versions.count-1].citations=cited}
                self.record.versions[self.record.versions.count-1].status = .complete
                if let usage { self.onUsage?(usage,self.record.versions[self.record.versions.count-1]) }
                self.task=nil;self.publish()
            } catch {
                guard let self,self.generation==token else { return }
                self.record.versions[self.record.versions.count-1].status = .interrupted
                if !Task.isCancelled { self.record.versions[self.record.versions.count-1].issue=error.localizedDescription }
                self.task=nil;self.publish()
            }
        }
    }
    public func generateStudyItems() async throws -> String {
        guard !running else { throw AIError.generation("请等待当前回答完成。") }
        let currentAnswer=current?.answer ?? ""
        guard !currentAnswer.isEmpty else { throw AIError.generation("当前还没有可整理的讲解。") }
        let instruction="请根据上面的对话生成复习题目和概念闪卡。只输出约定的 JSON。"
        var messages=[record.initial]+(current?.input ?? [])
        messages.append(.init(role:.assistant,text:currentAnswer))
        messages.append(.init(role:.user,text:instruction))
        try AIInputBudget.validate(messages)
        let request=AIRequest(profile:profile,key:key,system:record.system+"\n\n"+AIPrompts.studyItems,messages:messages,sessionID:id.uuidString)
        let buffer=StudyItemBuffer()
        _ = try await client.generate(request) { text in await buffer.update(text) }
        let output=await buffer.value()
        guard !output.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw AIError.empty }
        return output
    }
    public func followUp(_ text:String) {
        let value=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !running,!value.isEmpty,!answer.isEmpty else { return }
        let input=(current?.input ?? [])+[.init(role:.assistant,text:answer),.init(role:.user,text:value)]
        do { try AIInputBudget.validate([record.initial]+input);generate(input:input,stage:current?.stage) }
        catch {
            if let index=currentIndex { record.versions[index].issue=error.localizedDescription;publish() }
        }
    }
    private func publish() { record.updatedAt=Date();onUpdate?(record) }
    deinit { task?.cancel() }
}


private actor StudyItemBuffer {
    private var text = ""
    func update(_ value: String) { text = value }
    func value() -> String { text }
}
