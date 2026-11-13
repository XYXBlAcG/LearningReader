import Foundation
import AICore

@MainActor final class AgentRunState {
    var created=0
    var deleted=0
    var bulkApproved=false
}

@MainActor final class AgentToolbox {
    private typealias Handler = @MainActor ([String:String]) async -> AgentToolResult
    private let handlers:[String:Handler]
    var toolCount:Int {handlers.count}
    init(notes:AgentNoteStore,state:AgentRunState,workspace:AgentToolWorkspace,readResult:@escaping @MainActor (String,Int,Int)throws->String,setPhase:@escaping @MainActor (AgentPhase)->Void) {
        var handlers:[String:Handler]=[:]
        for definition in AgentToolDefinition.all {
            let name=definition.name
            switch definition.scope {
            case .context:
                if name=="read_tool_result" {
                    handlers[name]={args in
                        do{return .ok(try readResult(args["id"] ?? "",Int(args["offset"] ?? "0") ?? 0,Int(args["limit"] ?? "4000") ?? 4000))}
                        catch{return .error(error.localizedDescription)}
                    }
                }else{
                    handlers[name]={_ in .error("上下文工具未实现："+name)}
                }
            case .notes:
                switch name {
                case "list_notes","search_notes":
                    let search=name=="search_notes"
                    handlers[name]={args in
                        if let issue=notes.issue{return .error("读取失败："+issue)}
                        let items=search ? notes.search(args["query"] ?? ""):notes.notes
                        let offset=Int(args["offset"] ?? "0") ?? 0,limit=min(50,Int(args["limit"] ?? "20") ?? 20)
                        return Self.json(["total":items.count,"items":items.dropFirst(offset).prefix(limit).map{["id":$0.id.uuidString,"title":$0.title]},"nextOffset":offset+limit<items.count ? offset+limit:NSNull()])
                    }
                case "read_note":
                    handlers[name]={args in
                        guard let note=notes.find(args["id"] ?? "") else{return .error("未找到笔记。")}
                        let offset=min(Int(args["offset"] ?? "0") ?? 0,note.body.count),limit=min(8000,Int(args["limit"] ?? "4000") ?? 4000)
                        return Self.json(["id":note.id.uuidString,"title":note.title,"totalCharacters":note.body.count,"offset":offset,"nextOffset":offset+limit<note.body.count ? offset+limit:NSNull(),"content":String(note.body.dropFirst(offset).prefix(limit))])
                    }
                case "create_note":
                    handlers[name]={args in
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
                        guard let note=notes.create(title:args["title"] ?? "未命名笔记",body:args["body"] ?? "") else{return .error("保存失败："+(notes.issue ?? "未知原因"))}
                        state.created+=1
                        return Self.json(["id":note.id.uuidString,"title":note.title,"operation":"created"])
                    }
                case "update_note":
                    handlers[name]={args in
                        guard let note=notes.find(args["id"] ?? "") else{return .error("未找到笔记。")}
                        let detail="笔记：\(note.title)\n"+String((args["body"] ?? args["title"] ?? "").prefix(500))
                        setPhase(.approval("修改笔记"))
                        let approved=await ApprovalCenter.shared.request(.init(kind:.modify,title:"修改笔记",detail:detail,count:1))
                        guard !Task.isCancelled else{return .error("任务已取消")}
                        guard approved else {
                            setPhase(.toolFailed("修改笔记","用户拒绝修改。"))
                            return .denied("用户拒绝修改。")
                        }
                        setPhase(.tool("修改笔记"))
                        guard let updated=notes.update(id:note.id,title:args["title"],body:args["body"]) else{return .error("更新失败。")}
                        return Self.json(["id":updated.id.uuidString,"title":updated.title,"operation":"updated"])
                    }
                case "append_note":
                    handlers[name]={args in
                        guard let note=notes.find(args["id"] ?? "") else{return .error("未找到笔记。")}
                        let detail="笔记：\(note.title)\n追加：\(String((args["text"] ?? "").prefix(500)))"
                        setPhase(.approval("追加笔记"))
                        let approved=await ApprovalCenter.shared.request(.init(kind:.modify,title:"追加笔记",detail:detail,count:1))
                        guard !Task.isCancelled else{return .error("任务已取消")}
                        guard approved else {
                            setPhase(.toolFailed("追加笔记","用户拒绝追加。"))
                            return .denied("用户拒绝追加。")
                        }
                        setPhase(.tool("追加笔记"))
                        guard let updated=notes.append(id:note.id,text:args["text"] ?? "") else{return .error("追加失败。")}
                        return Self.json(["id":updated.id.uuidString,"title":updated.title,"operation":"appended"])
                    }
                case "delete_note":
                    handlers[name]={args in
                        guard let note=notes.find(args["id"] ?? "") else{return .error("未找到笔记。")}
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
                handlers[name]={args in
                    guard let result=await workspace.execute(tool:name,arguments:args) else{return .error("工具未实现："+name)}
                    return result
                }
            }
        }
        self.handlers=handlers
    }
    func execute(tool:String,arguments:[String:String]) async -> AgentToolResult {
        do{try AgentToolDefinition.validate(name:tool,arguments:arguments)}
        catch{return .error(error.localizedDescription)}
        guard let handler=handlers[tool] else{return .error("未知工具："+tool)}
        return await handler(arguments)
    }
    private static func json(_ value:Any)->AgentToolResult {
        do{return .ok(String(decoding:try JSONSerialization.data(withJSONObject:value,options:[.sortedKeys]),as:UTF8.self))}
        catch{return .error(error.localizedDescription)}
    }
}
