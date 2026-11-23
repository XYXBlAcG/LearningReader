import Foundation
import Combine
import AICore

struct AgentConversation:Codable,Identifiable {
    let id:UUID
    var title:String
    var draft:String
    var updatedAt:Date
    var archivedAt:Date?
}

@MainActor final class AgentConversationStore:ObservableObject {
    static let shared=AgentConversationStore()
    private struct Library:Codable{var selectedID:UUID?;var conversations:[AgentConversation]=[]}
    @Published private(set) var conversations:[AgentConversation]=[]
    @Published private(set) var selectedID:UUID?
    @Published private(set) var issue:String?
    private let directory:URL
    private let reports:AgentReportStore
    private let makeClient:()->AIClient
    private var readable=true
    private var runners:[UUID:AgentRunner]=[:]
    private var subscriptions:[UUID:AnyCancellable]=[:]
    var selected:AgentConversation?{conversations.first{$0.id==selectedID}}
    var runningID:UUID?{runners.first{$0.value.running}?.key}
    var blocked:Bool{runningID != nil && runningID != selectedID}
    init(directory:URL?=nil,reports:AgentReportStore?=nil,makeClient:@escaping ()->AIClient={AIClient()}){
        self.directory=directory ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("LearningReader/AgentRuns/Conversations")
        self.reports=reports ?? .shared
        self.makeClient=makeClient
        do {
            let file=self.directory.appendingPathComponent("index.json")
            if FileManager.default.fileExists(atPath:file.path){
                let saved=try JSONDecoder().decode(Library.self,from:Data(contentsOf:file))
                guard Set(saved.conversations.map(\.id)).count==saved.conversations.count else{throw CocoaError(.fileReadCorruptFile)}
                conversations=saved.conversations;selectedID=saved.selectedID
            }else{
                let legacy=self.directory.deletingLastPathComponent().appendingPathComponent("latest.json")
                if directory==nil,FileManager.default.fileExists(atPath:legacy.path){
                    let id=UUID(),target=self.directory.appendingPathComponent(id.uuidString+"/latest.json")
                    try FileManager.default.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true)
                    let data=try Data(contentsOf:legacy)
                    let object=try JSONSerialization.jsonObject(with:data) as? [String:Any]
                    let command=(object?["context"] as? [String:Any])?["command"] as? String ?? "原有会话"
                    try data.write(to:target,options:.atomic)
                    if let taskID=(object?["context"] as? [String:Any])?["id"] as? String,UUID(uuidString:taskID) != nil{try data.write(to:target.deletingLastPathComponent().appendingPathComponent(taskID+".json"),options:.atomic)}
                    conversations=[.init(id:id,title:String(command.prefix(60)),draft:"",updatedAt:Date())];selectedID=id
                }
            }
            if selected==nil || selected?.archivedAt != nil{selectedID=conversations.first{$0.archivedAt==nil}?.id}
            if selectedID==nil{let conversation=AgentConversation(id:UUID(),title:"新会话",draft:"",updatedAt:Date());conversations.append(conversation);selectedID=conversation.id}
            try persist(conversations,selectedID:selectedID)
        }catch{readable=false;issue="会话读取失败，原文件已保留："+error.localizedDescription}
    }
    func runner(_ id:UUID)->AgentRunner {
        if let runner=runners[id]{return runner}
        let runner=AgentRunner(client:makeClient(),checkpointURL:directory.appendingPathComponent(id.uuidString+"/latest.json"),reportStore:reports,continuesConversation:true, conversationID:id)
        runners[id]=runner
        subscriptions[id]=runner.objectWillChange.sink{[weak self] _ in self?.objectWillChange.send()}
        return runner
    }
    func create(){
        let conversation=AgentConversation(id:UUID(),title:"新会话",draft:"",updatedAt:Date())
        commit([conversation]+conversations,selectedID:conversation.id)
    }
    func select(_ id:UUID){guard conversations.contains(where:{$0.id==id && $0.archivedAt==nil}) else{return};commit(conversations,selectedID:id)}
    func updateDraft(_ id:UUID,_ draft:String){
        guard let index=conversations.firstIndex(where:{$0.id==id}),conversations[index].draft != draft else{return}
        var next=conversations;next[index].draft=draft;next[index].updatedAt=Date();commit(next,selectedID:selectedID)
    }
    func rename(_ id:UUID,_ title:String){
        let title=title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !title.isEmpty,let index=conversations.firstIndex(where:{$0.id==id}) else{return}
        var next=conversations;next[index].title=title;next[index].updatedAt=Date();commit(next,selectedID:selectedID)
    }
    func archive(_ id:UUID,_ archived:Bool){
        guard runners[id]?.running != true else{issue="请先停止此会话中的任务，再归档。";return}
        guard let index=conversations.firstIndex(where:{$0.id==id}) else{return}
        var next=conversations;next[index].archivedAt=archived ? Date():nil
        var selected=selectedID
        if archived && selected==id{selected=next.first{$0.archivedAt==nil}?.id}
        if selected==nil{let fresh=AgentConversation(id:UUID(),title:"新会话",draft:"",updatedAt:Date());next.insert(fresh,at:0);selected=fresh.id}
        commit(next,selectedID:selected)
    }
    func delete(_ id:UUID){
        guard readable else{return}
        runners[id]?.stop()
        let folder=directory.appendingPathComponent(id.uuidString)
        do{
            if FileManager.default.fileExists(atPath:folder.path){
                for file in try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil) where file.pathExtension=="json" {
                    if let taskID=UUID(uuidString:file.deletingPathExtension().lastPathComponent),!reports.delete(taskID,checkpointURL:folder.appendingPathComponent("latest.json")){throw CocoaError(.fileWriteUnknown)}
                }
                try FileManager.default.removeItem(at:folder)
            }
            var next=conversations.filter{$0.id != id}
            var selected=selectedID==id ? next.first{$0.archivedAt==nil}?.id:selectedID
            if selected==nil{let fresh=AgentConversation(id:UUID(),title:"新会话",draft:"",updatedAt:Date());next.insert(fresh,at:0);selected=fresh.id}
            commit(next,selectedID:selected);runners[id]=nil;subscriptions[id]=nil
        }catch{issue="会话删除未完成："+error.localizedDescription}
    }
    private func commit(_ next:[AgentConversation],selectedID:UUID?){
        guard readable else{return}
        do{try persist(next,selectedID:selectedID);conversations=next;self.selectedID=selectedID;issue=nil}catch{issue="会话保存失败："+error.localizedDescription}
    }
    private func persist(_ next:[AgentConversation],selectedID:UUID?)throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        try JSONEncoder().encode(Library(selectedID:selectedID,conversations:next)).write(to:directory.appendingPathComponent("index.json"),options:.atomic)
    }
}
