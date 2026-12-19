import Foundation
import SwiftUI
import AICore

private actor AgentTextBuffer {
    private var text=""
    func update(_ value:String){text=value}
    func value()->String{text}
}

struct AgentRunSummary {
    let toolCalls:Int
    let failures:Int
    let inputTokens:Int
    let outputTokens:Int
    let totalTokens:Int
    let elapsed:TimeInterval
    var text:String {
        var parts:[String]=[]
        if toolCalls>0 {parts.append("\(toolCalls) 次工具调用")}
        if failures>0 {parts.append("\(failures) 次失败")}
        if totalTokens>0 {
            let usage=inputTokens>0 || outputTokens>0 ? "（\(inputTokens) 入 / \(outputTokens) 出）":""
            parts.append("\(totalTokens) tokens\(usage)")
        }
        if elapsed>0 {parts.append(String(format:"%.1f 秒",elapsed))}
        return parts.joined(separator: "，")
    }
}

struct AgentRequestDiagnostic:Codable,Identifiable {
    var id=UUID()
    let step:Int
    let attempt:Int
    let model:String
    let inputBytes:Int
    let startedAt:Date
    var firstThinkingAfter:TimeInterval?
    var firstTextAfter:TimeInterval?
    var lastKeepAliveAfter:TimeInterval?
    var connectedAfter:TimeInterval?
    var status:Int?
    var requestID:String?
    var elapsed:TimeInterval?
    var errorCode:Int?
    var stage:String?
    var outputBytes:Int?
    var formatError:String?
    var inputTokens:Int?
    var outputTokens:Int?
    var totalTokens:Int?
    var reasoningTokens:Int?
    var api:String?
    var endpointHost:String?
    var errorDomain:String?
}

private struct AgentCheckpoint:Codable {
    var context:AgentContext
    let profileID:UUID
    var system:String
    let startedAt:Date
    let model:String
    var spent=0
    var result:String?
    var invalidResponse:String?
    var diagnostics:[AgentRequestDiagnostic]=[]
    var priorTaskIDs:[UUID]?
    var milestones: [String]?
}

@MainActor final class AgentRunner:ObservableObject {
    @Published private(set) var running=false
    @Published private(set) var steps:[AgentStep]=[]
    @Published private(set) var result:String?
    @Published private(set) var phase:AgentPhase = .idle {
        didSet {
            if phase != oldValue { lastActivity = .now }
            guard let activityID else { return }
            if case .approval = phase { AssistantBackgroundTasks.shared.awaitingApproval(activityID, true) }
            else { AssistantBackgroundTasks.shared.awaitingApproval(activityID, false) }
        }
    }
    @Published private(set) var lastActivity = Date()
    @Published private(set) var milestones: [String] = []
    @Published private(set) var latestToolProgress: String?
    private var elapsed: TimeInterval = 0
    private var runStartedAt = Date()
    @Published private(set) var command=""
    @Published private(set) var diagnostics:[AgentRequestDiagnostic]=[]
    @Published private(set) var invalidResponse:String?
    @Published var issue:String?
    var canResume:Bool {checkpoint != nil && checkpoint?.result == nil && !running}
    var summary:AgentRunSummary {
        let toolCalls=steps.filter{$0.kind == .tool || $0.kind == .error}.count
        let failures=steps.filter{$0.kind == .error}.count
        let inputTokens=diagnostics.reduce(0){$0+($1.inputTokens ?? 0)}
        let outputTokens=diagnostics.reduce(0){$0+($1.outputTokens ?? 0)}
        let totalTokens=diagnostics.reduce(0){$0+($1.totalTokens ?? 0)}
        let duration=elapsed>0 ? elapsed:diagnostics.reduce(0){$0+($1.elapsed ?? 0)}
        return .init(toolCalls:toolCalls,failures:failures,inputTokens:inputTokens,outputTokens:outputTokens,totalTokens:totalTokens,elapsed:duration)
    }
    private let conversationID: UUID?
    private let continuesConversation:Bool
    private let client:AIClient
    private let checkpointURL:URL
    private let reportStore:AgentReportStore
    private var checkpoint:AgentCheckpoint?
    private var turnCache:[UUID:AgentCheckpoint]=[:]
    private var task:Task<Void,Never>?
    private var generation=UUID()
    private var activityID: UUID?
    private var requestStartedAt=Date()

    init(client:AIClient=AIClient(),checkpointURL:URL?=nil,reportStore:AgentReportStore?=nil,continuesConversation:Bool=false, conversationID: UUID? = nil){
        self.conversationID = conversationID
        self.continuesConversation=continuesConversation
        self.client=client
        self.checkpointURL=checkpointURL ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("LearningReader/AgentRuns/latest.json")
        self.reportStore=reportStore ?? .shared
        if FileManager.default.fileExists(atPath:self.checkpointURL.path) {
            do{
                let saved=try JSONDecoder().decode(AgentCheckpoint.self,from:Data(contentsOf:self.checkpointURL))
                guard !self.reportStore.isDeleted(saved.context.id),!self.reportStore.isArchived(saved.context.id) else{return}
                checkpoint=saved;command=saved.context.command;result=saved.result;diagnostics=saved.diagnostics;invalidResponse=saved.invalidResponse
                milestones = saved.milestones ?? []
                steps=saved.context.exchanges.map{.init(kind:$0.status == .ok ? .tool:$0.status == .denied ? .denied:.error,title:$0.tool,detail:$0.outcome.output,arguments:$0.arguments,summary:$0.summary)}
                if saved.result != nil {phase = .completed;saveReport(.completed,result:saved.result,issue:nil)}
                else {issue="上次任务已暂停，可以从断点继续。";phase = .failed(issue!)}
            }catch{issue="任务检查点读取失败，原文件已保留："+error.localizedDescription;phase = .failed(issue!)}
        }
    }
    func resumeTask(_ id: UUID?, ai: AIWorkspace) throws -> Bool {
        guard !running else { return false }
        guard let checkpoint, checkpoint.context.id == id else {
            throw AIError.generation("此会话的任务断点已更新。请打开 Agent 会话查看。")
        }
        if checkpoint.result != nil {
            return AssistantBackgroundTasks.shared.completeSavedResult(checkpoint.context.id)
        }
        guard let profile = ai.settings.profiles.first(where: { $0.id == checkpoint.profileID }) else {
            throw AIError.configuration
        }
        start(command: checkpoint.context.command, notes: .shared, profile: profile, key: try ai.key(for: profile),
              resume: true, rules: ai.settings.teachingRules + "\n" + ai.settings.formulaRules)
        return running
    }

    func run(command:String,notes:AgentNoteStore,ai:AIWorkspace,resume:Bool=false){
        guard !running else{return}
        do{
            if resume {
                _ = try resumeTask(checkpoint?.context.id, ai: ai)
                return
            }
            guard let profile=ai.settings.profile(forImage:false) else{throw AIError.configuration}
            start(command:command,notes:notes,profile:profile,key:try ai.key(for:profile),resume:resume,rules:ai.settings.teachingRules+"\n"+ai.settings.formulaRules)
        }catch{issue=error.localizedDescription;phase = .failed(issue!)}
    }
    func start(command:String,notes:AgentNoteStore,profile:AIProfile,key:String,resume:Bool=false,rules:String=""){
        guard !running,!command.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return}
        if resume {
            guard let savedCheckpoint=checkpoint,savedCheckpoint.profileID==profile.id,savedCheckpoint.result==nil else{issue="请使用原模型配置恢复未完成的任务。";phase = .failed(issue!);return}
            checkpoint?.spent=0
            checkpoint?.system=rules+"\n\n"+AgentPrompts.system
        }else{
            if let checkpoint{turnCache[checkpoint.context.id]=checkpoint}
            let prior=continuesConversation ? ((checkpoint?.priorTaskIDs ?? [])+(checkpoint.map{[$0.context.id]} ?? [])):[]
            checkpoint=AgentCheckpoint(context:AgentContext(command:command),profileID:profile.id,system:rules+"\n\n"+AgentPrompts.system,startedAt:Date(),model:profile.modelID)
            checkpoint?.priorTaskIDs=prior
            steps=[];diagnostics=[];invalidResponse=nil;milestones=[];latestToolProgress=nil
        }
        guard let saved=checkpoint else{return}
        self.command = saved.context.command
        result = nil; issue = nil; running = true; phase = .preparing; elapsed = 0
        lastActivity = .now; runStartedAt = .now
        generation = UUID()
        let token = generation
        let lease: UUID?
        if let conversationID {
            activityID = saved.context.id
            lease = AssistantBackgroundTasks.shared.begin(saved.context.id, destination: .init(kind: .agent, id: conversationID, resultID: saved.context.id),
                detail: saved.context.command, recoverable: true, cancel: { [weak self] in self?.stop() }) { [weak self] in
                self?.issue = "系统暂停了后台任务，可从断点继续。"
                self?.stop()
            }
        } else { lease = nil }
        task=Task{@MainActor in
            var failure: Error?
            defer {
                if generation == token {
                    running = false
                    task = nil
                    elapsed = Date().timeIntervalSince(runStartedAt)
                    activityID = nil
                    AssistantBackgroundTasks.shared.finish(saved.context.id, attempt: lease, success: result != nil, cancelled: Task.isCancelled, issue: issue, error: failure)
                }
            }
            do{
                try persist()
                let state=AgentRunState()
                state.created = saved.context.exchanges.count { exchange in
                    let call = AgentContentRequest.canonicalToolCall(.init(tool: exchange.tool, arguments: exchange.arguments))
                    return call.tool == AgentContentRequest.tool && call.arguments["kind"] == "note" && exchange.status == .ok
                }
                state.deleted=saved.context.exchanges.filter{$0.tool=="delete_note" && $0.status == .ok}.count
                let toolbox=AgentToolbox(taskID:saved.context.id,notes:notes,state:state,workspace:.shared,context:{
                    self.checkpoint?.context.id==saved.context.id ? self.checkpoint!.context:saved.context
                },setPhase:{[weak self] phase in guard let self,self.generation==token else{return};self.phase=phase},readConversationTurn:{id in try self.readConversationTurn(id,allowed:saved.priorTaskIDs ?? [])})
                var turn=diagnostics.map(\.step).max() ?? 0
                var repairs = 0
                while let context=checkpoint?.context {
                    guard (checkpoint?.spent ?? 0)<AgentLimits.toolCalls else{throw AIError.generation("已达到本次运行 \(AgentLimits.toolCalls) 次工具调用上限，可从断点继续。")}
                    try Task.checkCancellation()
                    turn+=1
                    let step=turn
                    let messages=try context.messages(system:saved.system,maximumBytes:AgentContext.inputBudget(profile:profile),history:try conversationMessages())
                    let request=AIRequest(profile:profile,key:key,system:saved.system,messages:messages,sessionID:context.id.uuidString,responseFormat:[.chatCompletions,.responses].contains(profile.api) ? .jsonObject:.text)
                    let output=try await generate(request,step:step,token:token)
                    try Task.checkCancellation();guard generation==token else{return}
                    phase = .parsing(step)
                    let inspected: (action: AgentAction?, issues: [AgentCallIssue], errorCode: String?)
                    do {
                        let parsed = try AgentAction.inspect(output)
                        inspected = (parsed.action, parsed.issues, nil)
                    } catch {
                        inspected = (nil, [.init(path: "$", message: error.localizedDescription)], (error as? AgentActionError)?.rawValue)
                    }
                    if inspected.issues.isEmpty {
                        invalidResponse = nil
                        checkpoint?.invalidResponse = nil
                    } else {
                        repairs += 1
                        checkpoint?.spent += 1
                        invalidResponse = output
                        checkpoint?.invalidResponse = output
                        if !diagnostics.isEmpty {
                            diagnostics[diagnostics.count-1].stage = "action_decode"
                            diagnostics[diagnostics.count-1].formatError = inspected.errorCode ?? inspected.issues.first?.path
                        }
                        for issue in inspected.issues {
                            let id = checkpoint?.context.recordRepair(issue) ?? ""
                            steps.append(.init(kind: .error, title: "修复工具调用", detail: "\(id) \(issue.path)：\(issue.message)"))
                        }
                        try persist()
                    }
                    if inspected.action == nil {
                        guard repairs <= 2 else { throw AIError.generation("Agent 动作解析失败：已尝试两次自动修复。可查看原文并从断点继续。") }
                        continue
                    }
                    guard let action = inspected.action else { throw AIError.configuration }
                    if action.done==true {
                        let message=action.message ?? "已完成"
                        checkpoint?.result=message;try persist();saveReport(.completed,result:message,issue:nil);result=message;phase = .completed;return
                    }
                    if let message = action.message?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !message.isEmpty, message.count <= 2400, !milestones.contains(message), milestones.count < 12 {
                        milestones.append(message)
                        checkpoint?.milestones = milestones
                        try persist()
                    }
                    var skipRest=false
                    for proposed in action.calls {
                        var call = proposed
                        if (checkpoint?.spent ?? 0)>=AgentLimits.toolCalls {
                            try recordSkipped(call,"本次运行工具预算已用完，未执行。")
                            try Task.checkCancellation();guard generation==token else{return}
                            continue
                        }
                        if skipRest {
                            try recordSkipped(call,"本次运行未执行：前一个写入未成功。")
                            try Task.checkCancellation();guard generation==token else{return}
                            continue
                        }
                        let toolName = AgentContentRequest.canonicalToolCall(call).tool
                        phase = .tool(toolName)
                        let callID="call_\((checkpoint?.context.exchanges.count ?? 0)+1)"
                        let approval = conversationID.map { id in
                            ApprovalCenter.AgentRequest(conversationID: id, onPrompt: { [weak self] title in
                                guard let self, self.generation == token else { return }
                                self.phase = .approval(title)
                            }, onResolved: { [weak self] approved in
                                guard let self, self.generation == token else { return }
                                self.phase = approved ? .tool(toolName) : .toolDenied(toolName, "用户拒绝了本次操作。")
                            })
                        }
                        let outcome: AgentToolResult
                        do {
                            if let current = checkpoint?.context { call = try current.resolveRepair(proposed) }
                            if let previous = checkpoint?.context.writeAlreadyResolved(call, skipCompleted: resume || repairs > 0 || call.repairID != nil) {
                                outcome = previous == .denied ? .denied("此前已拒绝此操作，未再次执行。") : .ok("此前已成功执行此操作，未重复写入。")
                            } else {
                                let invocation = call
                                outcome = await ApprovalCenter.$agentRequest.withValue(approval) {
                                    await toolbox.execute(tool: invocation.tool, arguments: invocation.arguments, callID: callID)
                                }
                            }
                        } catch {
                            outcome = .error(error.localizedDescription)
                        }
                        guard generation==token else{return}
                        checkpoint?.context.append(id: callID, tool: call.tool, arguments: call.arguments, outcome: outcome, repairID: call.repairID)
                        guard let exchange=checkpoint?.context.exchanges.last else{throw AIError.configuration}
                        let kind:AgentStep.Kind
                        switch outcome.status {
                        case .ok:
                            kind = .tool
                            phase = .toolDone(call.tool)
                            if let summary = exchange.presentationSummary { latestToolProgress = summary }
                        case .denied:
                            kind = .denied
                            phase = .toolDenied(call.tool,outcome.output)
                        case .error:
                            kind = .error
                            phase = .toolFailed(call.tool,outcome.output)
                        }
                        steps.append(.init(kind:kind,title:call.tool,detail:outcome.output,arguments:call.arguments,summary:exchange.summary))
                        checkpoint?.spent += 1
                        if let activityID { AssistantBackgroundTasks.shared.progress(activityID, units: (checkpoint?.spent ?? 0) * 100 / AgentLimits.toolCalls) }
                        try persist()
                        try Task.checkCancellation();guard generation==token else{return}
                        if AgentToolDefinition.all.first(where:{$0.name==call.tool})?.effect == .write,outcome.status != .ok {skipRest=true}
                    }
                    if !inspected.issues.isEmpty && repairs > 2 {
                        throw AIError.generation("Agent 动作解析失败：已尝试两次自动修复。可查看原文并从断点继续。")
                    }
                }
                throw AIError.configuration
            }catch{
                guard generation==token else{return}
                if Task.isCancelled || error is CancellationError {
                    (phase,issue)=(.cancelled,nil)
                    saveReport(.cancelled,result:result,issue:nil)
                }else{
                    failure = error
                    var message=friendly(error)
                    do{try persist()}catch{message+="\n任务记录保存失败："+error.localizedDescription}
                    issue=message;phase = .failed(message)
                    saveReport(.failed,result:result,issue:message)
                }
            }
        }
    }
    private func loadTurn(_ id:UUID)throws->AgentCheckpoint {
        if let saved=turnCache[id]{return saved}
        let saved=try JSONDecoder().decode(AgentCheckpoint.self,from:Data(contentsOf:checkpointURL.deletingLastPathComponent().appendingPathComponent(id.uuidString+".json")))
        turnCache[id]=saved
        return saved
    }
    var previousTurns:[(id:UUID,command:String,result:String?)] {
        (checkpoint?.priorTaskIDs ?? []).compactMap{id in
            guard !reportStore.isDeleted(id),let saved=try? loadTurn(id) else{return nil}
            return (id,saved.context.command,saved.result)
        }
    }
    private func readConversationTurn(_ id:UUID,allowed:[UUID])throws->String {
        guard allowed.contains(id),!reportStore.isDeleted(id) else{throw AIError.generation("只能读取本会话此前的任务")}
        let saved=try loadTurn(id)
        let steps=try JSONSerialization.jsonObject(with:JSONEncoder().encode(saved.context.exchanges))
        let data=try JSONSerialization.data(withJSONObject:["taskID":id.uuidString,"user":saved.context.command,"result":saved.result ?? "未完成","steps":steps],options:[.sortedKeys])
        return String(decoding:data,as:UTF8.self)
    }
    private func conversationMessages()throws->[AIMessage] {
        var messages:[AIMessage]=[]
        for id in (checkpoint?.priorTaskIDs ?? []).suffix(6) where !reportStore.isDeleted(id) {
            let saved=try loadTurn(id)
            let metadata=saved.context.exchanges.suffix(12).map{exchange in ["tool":exchange.tool,"arguments":exchange.arguments.filter{!["body","question","answer","text"].contains($0.key)}.mapValues{String($0.prefix(300))},"summary":String(exchange.summary.prefix(600))] as [String:Any]}
            let content=try JSONSerialization.data(withJSONObject:["previousTaskID":id.uuidString,"user":String(saved.context.command.prefix(2500)),"result":String((saved.result ?? "此前任务未完成；未完成操作不可当作已执行。").prefix(4000)),"toolReferences":metadata],options:[.sortedKeys])
            messages.append(.init(role:.user,text:"本会话之前的记录（已执行内容不要重复写入）：\n"+String(decoding:content,as:UTF8.self)))
        }
        return messages
    }
    private func generate(_ request:AIRequest,step:Int,token:UUID)async throws->String {
        for attempt in 0...1 {
            try Task.checkCancellation()
            requestStartedAt = .now
            phase=attempt==0 ? .connecting(step):.retrying(step)
            let index=diagnostics.count
            diagnostics.append(.init(step:step,attempt:attempt+1,model:request.profile.modelID,inputBytes:request.system.utf8.count+request.messages.reduce(0){$0+$1.text.utf8.count},startedAt:requestStartedAt))
            diagnostics[index].stage="connecting"
            diagnostics[index].api=request.profile.api.rawValue
            diagnostics[index].endpointHost=URL(string:request.profile.baseURL)?.host
            let buffer=AgentTextBuffer()
            do{
                let usage=try await client.generate(request,onThinking:{_ in await MainActor.run{[weak self] in guard let self,self.generation==token else{return};self.diagnostics[index].stage="thinking";self.diagnostics[index].firstThinkingAfter=self.diagnostics[index].firstThinkingAfter ?? Date().timeIntervalSince(self.requestStartedAt);if self.phase != .thinking(step) { self.phase = .thinking(step) }}},onConnection:{event in
                    await MainActor.run{[weak self] in
                        guard let self,self.generation==token else{return}
                        switch event {
                        case .connected(let status,let requestID):
                            self.diagnostics[index].stage="connected";self.diagnostics[index].status=status;self.diagnostics[index].requestID=requestID
                            self.diagnostics[index].connectedAfter=Date().timeIntervalSince(self.requestStartedAt)
                            self.phase = .waiting(step)
                        case .keepAlive:self.diagnostics[index].lastKeepAliveAfter=Date().timeIntervalSince(self.requestStartedAt)
                        }
                    }
                },onText:{text in
                    await buffer.update(text)
                    guard !text.isEmpty else { return }
                    await MainActor.run { [weak self] in
                        guard let self, self.generation == token else { return }
                        if self.phase != .receiving(step) {
                            self.diagnostics[index].stage = "receiving"
                            self.diagnostics[index].firstTextAfter = Date().timeIntervalSince(self.requestStartedAt)
                            self.phase = .receiving(step)
                        } else if Date().timeIntervalSince(self.lastActivity) >= 5 { self.lastActivity = .now }
                    }
                })
                guard generation==token else{throw CancellationError()}
                diagnostics[index].elapsed=Date().timeIntervalSince(requestStartedAt)
                diagnostics[index].inputTokens=usage?.inputTokens
                diagnostics[index].outputTokens=usage?.outputTokens
                diagnostics[index].totalTokens=usage?.totalTokens
                diagnostics[index].reasoningTokens=usage?.reasoningTokens
                let output=await buffer.value()
                diagnostics[index].stage="response_complete";diagnostics[index].outputBytes=output.utf8.count
                return output
            }catch{
                guard generation==token else{throw CancellationError()}
                diagnostics[index].elapsed=Date().timeIntervalSince(requestStartedAt);diagnostics[index].errorCode=(error as NSError).code;diagnostics[index].errorDomain=(error as NSError).domain
                guard AgentRetryPolicy.permits(error,attempt:attempt) else{throw error}
                phase = .retrying(step)
                try await Task.sleep(for:.seconds(2))
            }
        }
        throw AIError.incomplete
    }
    private func saveReport(_ status:AgentTaskStatus,result:String?,issue:String?) {
        guard let saved=checkpoint else{return}
        reportStore.save(.make(context:saved.context,diagnostics:diagnostics,profileID:saved.profileID,model:saved.model,startedAt:saved.startedAt,endedAt:Date(),status:status,result:result,issue:issue))
    }
    private func recordSkipped(_ original:AgentToolCall,_ message:String)throws {
        let call = AgentContentRequest.canonicalToolCall(original)
        let skipped=AgentToolResult.error(message)
        let callID="call_\((checkpoint?.context.exchanges.count ?? 0)+1)"
        checkpoint?.context.append(id:callID,tool:call.tool,arguments:call.arguments,outcome:skipped)
        guard let exchange=checkpoint?.context.exchanges.last else{throw AIError.configuration}
        steps.append(.init(kind:.error,title:call.tool,detail:message,arguments:call.arguments,summary:exchange.summary))
        phase = .toolFailed(call.tool,message)
        try persist()
    }
    private func persist()throws {
        try FileManager.default.createDirectory(at:checkpointURL.deletingLastPathComponent(),withIntermediateDirectories:true)
        guard var saved=checkpoint else{return}
        guard !reportStore.isDeleted(saved.context.id) else{throw CancellationError()}
        saved.diagnostics=diagnostics
        let data=try JSONEncoder().encode(saved)
        try data.write(to:checkpointURL.deletingLastPathComponent().appendingPathComponent(saved.context.id.uuidString+".json"),options:.atomic)
        try data.write(to:checkpointURL,options:.atomic)
    }
    func archiveConversation() {
        guard let id=checkpoint?.context.id else{return}
        stop()
        guard reportStore.setArchived(id,true) else{issue=reportStore.issue;return}
        dismissConversation(id)
    }
    func clearConversation() {
        guard let id=checkpoint?.context.id else{return}
        stop()
        guard reportStore.delete(id,checkpointURL:checkpointURL) else{issue=reportStore.issue;return}
        dismissConversation(id)
    }
    func dismissConversation(_ id:UUID) {
        guard checkpoint?.context.id==id else{return}
        stop();checkpoint=nil;steps=[];diagnostics=[];command="";result=nil;invalidResponse=nil;issue=nil;elapsed=0;milestones=[];latestToolProgress=nil;phase = .idle
    }
    func stop(){
        if running {
            elapsed = Date().timeIntervalSince(runStartedAt)
            saveReport(.cancelled,result:result,issue:nil)
        }
        if let activityID { AssistantBackgroundTasks.shared.finish(activityID, success: false, cancelled: true); self.activityID = nil }
        generation=UUID();task?.cancel();task=nil;running=false;phase = .cancelled
    }
    private func friendly(_ error: Error) -> String {
        if let url = error as? URLError {
            switch url.code {
            case .timedOut: return "网络请求超时，请检查网络或 API 地址后重试。"
            case .notConnectedToInternet: return "当前没有网络连接，请连接网络后重试。"
            case .cannotConnectToHost, .cannotFindHost: return "无法连接 AI 服务，请检查 API 地址和网络。"
            case .networkConnectionLost: return "连接在收到完整响应前中断（-1005）。请切换网络或检查代理后从断点继续。"
            case .secureConnectionFailed: return "HTTPS/TLS 安全连接建立失败（-1200）。请检查当前网络与代理后重试。"
            default: return "网络错误：\(url.localizedDescription)"
            }
        }
        if let ai = error as? AIError { return ai.errorDescription ?? ai.localizedDescription }
        return error.localizedDescription
    }
}

extension AgentExchange {
    var presentationSummary: String? {
        guard status == .ok,
              let object = (try? JSONSerialization.jsonObject(with: Data(outcome.output.utf8))) as? [String: Any] else { return nil }
        switch tool {
        case "search_course", "list_files":
            return (object["total"] as? Int).map { "找到 \($0) 项课程内容" }
        case "list_user_data":
            return (object["total"] as? Int).map { "找到 \($0) 条学习资料" }
        case "read_file":
            let path = object["path"] as? String ?? arguments["path"] ?? ""
            return path.isEmpty ? nil : "已读取 " + URL(fileURLWithPath: path).lastPathComponent
        case "stage_output":
            return (object["title"] as? String).map { "已暂存「" + $0 + "」" }
        case AgentContentRequest.tool:
            return object["summary"] as? String
        default:
            return nil
        }
    }
}
