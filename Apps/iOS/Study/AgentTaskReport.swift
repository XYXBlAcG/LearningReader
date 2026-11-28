import Foundation
import Combine
import AICore

enum AgentTaskStatus:String,Codable {
    case completed, failed, cancelled

    var title:String {
        switch self {
        case .completed:return "已完成"
        case .failed:return "未完成"
        case .cancelled:return "已取消"
        }
    }
}

struct AgentArtifact:Codable,Identifiable {
    let id:UUID
    let kind:String
    let title:String
    let source:StudySource?
}

struct AgentTaskReport:Codable,Identifiable {
    let id:UUID
    let command:String
    let profileID:UUID
    let model:String
    let startedAt:Date
    let endedAt:Date
    let status:AgentTaskStatus
    let result:String?
    let issue:String?
    let steps:[AgentExchange]
    let diagnostics:[AgentRequestDiagnostic]
    let sources:[StudySource]
    let artifacts:[AgentArtifact]
    var archivedAt:Date?

    var toolCalls:Int {steps.count}
    var failures:Int {steps.filter{$0.status != .ok}.count}
    var totalTokens:Int {diagnostics.reduce(0){$0+($1.totalTokens ?? 0)}}
    var summary:String {
        var parts=["\(toolCalls) 次工具调用"]
        if failures>0 {parts.append("\(failures) 次失败")}
        if totalTokens>0 {parts.append("\(totalTokens) tokens")}
        return parts.joined(separator:" · ")
    }

    static func make(context:AgentContext,diagnostics:[AgentRequestDiagnostic],profileID:UUID,model:String,startedAt:Date,endedAt:Date,status:AgentTaskStatus,result:String?,issue:String?)->Self {
        .init(id:context.id,command:context.command,profileID:profileID,model:model,startedAt:startedAt,endedAt:endedAt,status:status,result:result,issue:issue,steps:context.exchanges,diagnostics:diagnostics,sources:sources(context.exchanges),artifacts:artifacts(context.exchanges))
    }

    private static func sources(_ steps:[AgentExchange])->[StudySource] {
        var result:[StudySource]=[],seen=Set<String>()
        for step in steps where step.tool=="read_file" {
            let courseID=step.arguments["courseID"] ?? "",path=step.arguments["path"] ?? ""
            guard !path.isEmpty,seen.insert(courseID+":"+path).inserted else{continue}
            result.append(StudySource(courseID:courseID,kind:step.arguments["kind"] ?? "note",path:path))
        }
        return result
    }

    private static func artifacts(_ steps:[AgentExchange])->[AgentArtifact] {
        var result:[UUID:AgentArtifact]=[:],order:[UUID]=[]
        for step in steps {
            guard let object=(try? JSONSerialization.jsonObject(with:Data(step.outcome.output.utf8))) as? [String:Any],let value=object["id"] as? String,let id=UUID(uuidString:value) else{continue}
            let kind:String,title:String
            switch step.tool {
            case AgentContentRequest.tool:
                if object["savedLocally"] as? Bool == true { kind = "course_exercise" }
                else if step.status == .ok { kind = object["kind"] as? String ?? step.arguments["kind"] ?? "staged" }
                else { kind = "staged" }
                title = object["title"] as? String ?? step.arguments["title"] ?? "暂存产物"
            case "create_note":kind="note";title=object["title"] as? String ?? step.arguments["title"] ?? "AI 笔记"
            case "create_exercise":kind="exercise";title=step.arguments["title"] ?? "习题草稿"
            case "create_flashcard":kind="flashcard";title=step.arguments["title"] ?? "闪卡草稿"
            case "stage_output","create_course_exercise","publish_staged_exercise":
                kind=(object["published"] as? Bool == true || object["savedLocally"] as? Bool == true) ? "course_exercise":"staged"
                title=object["title"] as? String ?? step.arguments["title"] ?? result[id]?.title ?? "暂存产物"
            default:continue
            }
            if result[id]?.kind=="course_exercise",kind=="staged" {continue}
            let path=object["targetPath"] as? String ?? step.arguments["sourcePath"] ?? ""
            let courseID=object["courseID"] as? String ?? step.arguments["courseID"] ?? ""
            let source=path.isEmpty ? nil:StudySource(courseID:courseID,kind:kind=="course_exercise" ? "exercise":kind,path:path)
            if result[id]==nil {order.append(id)}
            result[id] = .init(id:id,kind:kind,title:title,source:source)
        }
        return order.compactMap{result[$0]}
    }

}

@MainActor final class AgentReportStore:ObservableObject {
    static let shared=AgentReportStore()
    @Published private(set) var reports:[AgentTaskReport]=[]
    @Published private(set) var issue:String?
    private let root:URL
    private let checkpointDirectory:URL
    init(root:URL?=nil,checkpointDirectory:URL?=nil) {
        let support=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        self.root=root ?? support.appendingPathComponent("LearningReader/AgentRuns/Reports",isDirectory:true)
        self.checkpointDirectory=checkpointDirectory ?? (root==nil ? self.root.deletingLastPathComponent():self.root.appendingPathComponent("Checkpoints"))
        load()
    }
    func isArchived(_ id:UUID)->Bool{reports.first(where:{$0.id==id})?.archivedAt != nil}
    func isDeleted(_ id:UUID)->Bool{FileManager.default.fileExists(atPath:root.appendingPathComponent("Deleted/"+id.uuidString).path)}
    func save(_ report:AgentTaskReport) {
        guard !isDeleted(report.id) else{return}
        var report=report
        report.archivedAt=reports.first(where:{$0.id==report.id})?.archivedAt ?? report.archivedAt
        do{try commit(report);issue=nil}catch{issue="任务历史保存失败："+error.localizedDescription}
    }
    @discardableResult func setArchived(_ id:UUID,_ archived:Bool)->Bool {
        guard var report=reports.first(where:{$0.id==id}) else{return false}
        report.archivedAt=archived ? Date():nil
        do{try commit(report);issue=nil;return true}catch{issue="归档保存失败："+error.localizedDescription;return false}
    }
    @discardableResult func delete(_ id:UUID,checkpointURL:URL?=nil)->Bool {
        do{
            let marker=root.appendingPathComponent("Deleted/"+id.uuidString)
            try FileManager.default.createDirectory(at:marker.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data().write(to:marker,options:.atomic)
            var files=[root.appendingPathComponent(id.uuidString+".json"),checkpointDirectory.appendingPathComponent(id.uuidString+".json")]
            let latestURLs=Set([checkpointURL ?? checkpointDirectory.appendingPathComponent("latest.json"),checkpointDirectory.appendingPathComponent("latest.json")])
            if let checkpointURL{files.append(checkpointURL.deletingLastPathComponent().appendingPathComponent(id.uuidString+".json"))}
            for latest in latestURLs where FileManager.default.fileExists(atPath:latest.path) {
                let object=try JSONSerialization.jsonObject(with:Data(contentsOf:latest)) as? [String:Any]
                if ((object?["context"] as? [String:Any])?["id"] as? String)?.lowercased()==id.uuidString.lowercased(){files.append(latest)}
            }
            for file in files where FileManager.default.fileExists(atPath:file.path){try FileManager.default.removeItem(at:file)}
            reports.removeAll{$0.id==id};issue=nil;return true
        }catch{issue="任务删除未完成："+error.localizedDescription;return false}
    }
    private func commit(_ report:AgentTaskReport)throws {
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        try JSONEncoder().encode(report).write(to:root.appendingPathComponent(report.id.uuidString+".json"),options:.atomic)
        if let index=reports.firstIndex(where:{$0.id==report.id}){reports[index]=report}else{reports.append(report)}
        reports.sort{$0.endedAt>$1.endedAt}
    }
    private func load() {
        do{
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
            let files=try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)
            var loaded:[AgentTaskReport]=[],failed=false
            for file in files where file.pathExtension=="json" {
                do{
                    let report=try JSONDecoder().decode(AgentTaskReport.self,from:Data(contentsOf:file))
                    if !isDeleted(report.id){loaded.append(report)}
                }catch{failed=true}
            }
            reports=loaded.sorted{$0.endedAt>$1.endedAt}
            issue=failed ? "部分任务历史读取失败，原文件已保留。":nil
        }catch{reports=[];issue="任务历史读取失败："+error.localizedDescription}
    }
}
