import Foundation
import AICore

@MainActor final class AgentRunState {
    var created=0
    var deleted=0
    var bulkApproved=false
}

struct AgentToolInvocation {
    let taskID:UUID
    let callID:String
    let tool:String
    let arguments:[String:String]
}

@MainActor final class AgentToolbox {
    private typealias Handler = @MainActor (AgentToolInvocation) async -> AgentToolResult
    private let taskID:UUID
    private let handlers:[String:Handler]
    var toolCount:Int {handlers.count}
    init(taskID:UUID,notes:AgentNoteStore,state:AgentRunState,workspace:AgentToolWorkspace,context:@escaping @MainActor ()->AgentContext,setPhase:@escaping @MainActor (AgentPhase)->Void,readConversationTurn:@escaping @MainActor (UUID)throws->String={_ in throw AIError.generation("该任务没有此前会话记录")}) {
        self.taskID=taskID
        var handlers:[String:Handler]=[:]
        for definition in AgentToolDefinition.all {
            let name=definition.name
            switch definition.scope {
            case .context:
                if name=="read_tool_result" {
                    handlers[name]={inv in
                        do{return .ok(try context().readResult(id:inv.arguments["id"] ?? "",offset:Int(inv.arguments["offset"] ?? "0") ?? 0,limit:Int(inv.arguments["limit"] ?? "4000") ?? 4000))}
                        catch{return .error(error.localizedDescription)}
                    }
                }else if name=="read_conversation_turn" {
                    handlers[name]={inv in
                        do {
                            guard let id=UUID(uuidString:inv.arguments["taskID"] ?? "") else{throw AIError.generation("任务 ID 无效")}
                            let text=try readConversationTurn(id),offset=min(text.count,max(0,Int(inv.arguments["offset"] ?? "0") ?? 0)),limit=min(8000,max(1,Int(inv.arguments["limit"] ?? "4000") ?? 4000))
                            return Self.json(["taskID":id.uuidString,"offset":offset,"totalCharacters":text.count,"nextOffset":offset+limit<text.count ? offset+limit:NSNull(),"content":String(text.dropFirst(offset).prefix(limit))])
                        }catch{return .error(error.localizedDescription)}
                    }
                }else if name=="stage_output" {
                    handlers[name]={inv in
                        do{
                            let values:[String:String]
                            if let callID=inv.arguments["fromCallID"] {
                                guard let exchange=context().exchanges.first(where:{$0.id==callID}) else{throw AIError.generation("找不到本次任务的调用："+callID)}
                                values=exchange.arguments
                            }else{values=inv.arguments}
                            let title=values["title"] ?? "暂存产物"
                            let body:String
                            if let text=values["body"] {body=text}
                            else if let question=values["question"],let answer=values["answer"] {body=AgentExerciseMarkdown.render(title:title,question:question,answer:answer)}
                            else{throw AIError.generation("该调用没有可复用的 Markdown 或题目答案")}
                            let output=try workspace.staging.stage(id:AgentOperationID.uuid(taskID:inv.taskID,callID:inv.callID),title:title,body:body)
                            return Self.json(["id":output.id.uuidString,"artifactID":output.id.uuidString,"title":output.title,"fingerprint":output.fingerprint,"summary":"已暂存 · \(output.body.count) 字符"])
                        }catch{return .error(error.localizedDescription)}
                    }
                }else{
                    handlers[name]={_ in .error("上下文工具未实现："+name)}
                }
            case .notes:
                switch name {
                case "list_notes","search_notes":
                    let search=name=="search_notes"
                    handlers[name]={inv in
                        if let issue=notes.issue{return .error("读取失败："+issue)}
                        let items=search ? notes.search(inv.arguments["query"] ?? ""):notes.notes
                        let offset=Int(inv.arguments["offset"] ?? "0") ?? 0,limit=min(50,Int(inv.arguments["limit"] ?? "20") ?? 20)
                        return Self.json(["total":items.count,"items":items.dropFirst(offset).prefix(limit).map{["id":$0.id.uuidString,"title":$0.title]},"nextOffset":offset+limit<items.count ? offset+limit:NSNull()])
                    }
                case "read_note":
                    handlers[name]={inv in
                        guard let note=notes.find(inv.arguments["id"] ?? "") else{return .error("未找到笔记。")}
                        let offset=min(Int(inv.arguments["offset"] ?? "0") ?? 0,note.body.count),limit=min(8000,Int(inv.arguments["limit"] ?? "4000") ?? 4000)
                        return Self.json(["id":note.id.uuidString,"title":note.title,"totalCharacters":note.body.count,"offset":offset,"nextOffset":offset+limit<note.body.count ? offset+limit:NSNull(),"content":String(note.body.dropFirst(offset).prefix(limit))])
                    }
                case "create_note":
                    handlers[name]={inv in
                        let rawTitle=inv.arguments["title"] ?? ""
                        let title=rawTitle.isEmpty ? "未命名笔记":rawTitle
                        let body=inv.arguments["body"] ?? ""
                        let noteID=AgentOperationID.uuid(taskID:inv.taskID,callID:inv.callID)
                        if let existing=notes.notes.first(where:{$0.id==noteID || ($0.title==title && $0.body==body)}) {
                            return Self.json(["id":existing.id.uuidString,"title":existing.title,"operation":"created","duplicate":true])
                        }
                        if state.created >= 5 && !state.bulkApproved {
                            setPhase(.approval("批量创建笔记"))
                            let approved=await ApprovalCenter.shared.request(.init(kind:.bulkCreate,title:"批量创建笔记",detail:"当前运行已创建 \(state.created) 条笔记，是否继续创建更多？",count:state.created+1))
                            guard !Task.isCancelled else{return .error("任务已取消")}
                            guard approved else {
                                setPhase(.toolFailed("批量创建笔记","用户拒绝继续创建。"))
                                return .denied("用户拒绝继续创建笔记。")
                            }
                            state.bulkApproved=true
                        }
                        setPhase(.tool("创建笔记"))
                        guard let note=notes.create(id:noteID,title:title,body:body) else{return .error("保存失败："+(notes.issue ?? "未知原因"))}
                        state.created+=1
                        return Self.json(["id":note.id.uuidString,"title":note.title,"operation":"created"])
                    }
                case "update_note":
                    handlers[name]={inv in
                        guard let note=notes.find(inv.arguments["id"] ?? "") else{return .error("未找到笔记。")}
                        let detail="笔记：\(note.title)\n"+String((inv.arguments["body"] ?? inv.arguments["title"] ?? "").prefix(500))
                        setPhase(.approval("修改笔记"))
                        let approved=await ApprovalCenter.shared.request(.init(kind:.modify,title:"修改笔记",detail:detail,count:1))
                        guard !Task.isCancelled else{return .error("任务已取消")}
                        guard approved else {
                            setPhase(.toolFailed("修改笔记","用户拒绝修改。"))
                            return .denied("用户拒绝修改。")
                        }
                        setPhase(.tool("修改笔记"))
                        guard let updated=notes.update(id:note.id,title:inv.arguments["title"],body:inv.arguments["body"]) else{return .error("更新失败。")}
                        return Self.json(["id":updated.id.uuidString,"title":updated.title,"operation":"updated"])
                    }
                case "append_note":
                    handlers[name]={inv in
                        guard let note=notes.find(inv.arguments["id"] ?? "") else{return .error("未找到笔记。")}
                        let detail="笔记：\(note.title)\n追加：\(String((inv.arguments["text"] ?? "").prefix(500)))"
                        setPhase(.approval("追加笔记"))
                        let approved=await ApprovalCenter.shared.request(.init(kind:.modify,title:"追加笔记",detail:detail,count:1))
                        guard !Task.isCancelled else{return .error("任务已取消")}
                        guard approved else {
                            setPhase(.toolFailed("追加笔记","用户拒绝追加。"))
                            return .denied("用户拒绝追加。")
                        }
                        setPhase(.tool("追加笔记"))
                        let operationID=AgentOperationID.uuid(taskID:inv.taskID,callID:inv.callID).uuidString
                        guard let updated=notes.append(id:note.id,text:inv.arguments["text"] ?? "",operationID:operationID) else{return .error("追加失败。")}
                        return Self.json(["id":updated.id.uuidString,"title":updated.title,"operation":"appended"])
                    }
                case "delete_note":
                    handlers[name]={inv in
                        guard let note=notes.find(inv.arguments["id"] ?? "") else{return .error("未找到笔记。")}
                        setPhase(.approval("删除笔记"))
                        let approved=await ApprovalCenter.shared.request(.init(kind:.delete,title:"删除笔记",detail:note.title,count:state.deleted+1))
                        guard !Task.isCancelled else{return .error("任务已取消")}
                        guard approved else {
                            setPhase(.toolFailed("删除笔记","用户拒绝删除。"))
                            return .denied("用户拒绝删除。")
                        }
                        setPhase(.tool("删除笔记"))
                        guard notes.delete(note) else{return .error("删除失败："+(notes.issue ?? "未知原因"))}
                        state.deleted+=1
                        return Self.json(["id":note.id.uuidString,"title":note.title,"operation":"deleted"])
                    }
                default:
                    handlers[name]={_ in .error("笔记工具未实现："+name)}
                }
            case .workspace:
                handlers[name]={inv in
                    let operationID=AgentOperationID.uuid(taskID:inv.taskID,callID:inv.callID)
                    guard let result=await workspace.execute(tool:name,arguments:inv.arguments,operationID:operationID) else{return .error("工具未实现："+name)}
                    return result
                }
            }
        }
        self.handlers=handlers
    }
    func execute(tool:String,arguments:[String:String],callID:String) async -> AgentToolResult {
        do{try AgentToolDefinition.validate(name:tool,arguments:arguments)}
        catch{return .error(error.localizedDescription)}
        guard let handler=handlers[tool] else{return .error("未知工具："+tool)}
        return await handler(.init(taskID:taskID,callID:callID,tool:tool,arguments:arguments))
    }
    private static func json(_ value:Any)->AgentToolResult {
        do{return .ok(String(decoding:try JSONSerialization.data(withJSONObject:value,options:[.sortedKeys]),as:UTF8.self))}
        catch{return .error(error.localizedDescription)}
    }
}
