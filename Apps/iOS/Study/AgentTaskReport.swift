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
        var result:[AgentArtifact]=[],seen=Set<UUID>()
        for step in steps {
            guard let object=(try? JSONSerialization.jsonObject(with:Data(step.outcome.output.utf8))) as? [String:Any],
                  let value=object["id"] as? String,let id=UUID(uuidString:value),seen.insert(id).inserted else{continue}
            let kind:String,title:String
            switch step.tool {
            case "create_note":
                kind="note";title=object["title"] as? String ?? step.arguments["title"] ?? "AI 笔记"
            case "create_exercise":
                kind="exercise";title=step.arguments["title"] ?? "习题草稿"
            case "create_flashcard":
                kind="flashcard";title=step.arguments["title"] ?? "闪卡草稿"
            default:
                continue
            }
            let path=step.arguments["path"] ?? ""
            let source=path.isEmpty ? nil:StudySource(courseID:step.arguments["courseID"] ?? "",kind:kind,path:path)
            result.append(.init(id:id,kind:kind,title:title,source:source))
        }
        return result
    }
}

@MainActor final class AgentReportStore:ObservableObject {
    static let shared=AgentReportStore()
    @Published private(set) var reports:[AgentTaskReport]=[]
    @Published private(set) var issue:String?
    private let root:URL
    private let limit=50
    init(root:URL?=nil) {
        let support=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        self.root=root ?? support.appendingPathComponent("LearningReader/AgentRuns/Reports",isDirectory:true)
        load()
    }
    func save(_ report:AgentTaskReport) {
        do {
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
            let data=try JSONEncoder().encode(report)
            try data.write(to:root.appendingPathComponent(report.id.uuidString+".json"),options:.atomic)
            if let index=reports.firstIndex(where:{$0.id==report.id}) {reports[index]=report}else{reports.append(report)}
            reports=trim(reports.sorted{$0.endedAt>$1.endedAt})
            issue=nil
        }catch{issue="任务历史保存失败："+error.localizedDescription}
    }
    private func load() {
        do {
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
            let files=try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil,options:[.skipsHiddenFiles])
            var loaded:[AgentTaskReport]=[],failed=false
            for file in files where file.pathExtension=="json" {
                do{loaded.append(try JSONDecoder().decode(AgentTaskReport.self,from:Data(contentsOf:file)))}
                catch{failed=true}
            }
            reports=trim(loaded.sorted{$0.endedAt>$1.endedAt})
            issue=failed ? "部分任务历史读取失败，原文件已保留。" : nil
        }catch{
            reports=[]
            issue="任务历史读取失败："+error.localizedDescription
        }
    }
    private func trim(_ values:[AgentTaskReport])->[AgentTaskReport] {
        guard values.count>limit else{return values}
        for report in values.dropFirst(limit){try? FileManager.default.removeItem(at:root.appendingPathComponent(report.id.uuidString+".json"))}
        return Array(values.prefix(limit))
    }
}
