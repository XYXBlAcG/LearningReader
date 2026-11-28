import Foundation

public struct AgentStagedOutput:Codable,Identifiable,Sendable {
    public let id:UUID
    public let title:String
    public let body:String
    public let createdAt:Date
    public let exercise: AgentExerciseParts?
    public var fingerprint:String{StudySource.hash(body)}
}
public struct AgentStagingStore:Sendable {
    private static let lock=NSLock()
    public let root:URL
    public init(root:URL){self.root=root}
    public func stage(id:UUID,title:String,body:String,exercise: AgentExerciseParts? = nil)throws->AgentStagedOutput {
        try Self.lock.withLock {
            guard !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,!body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,body.utf8.count<=8*1024*1024 else{throw AIError.generation("暂存标题和正文不能为空，正文须小于 8 MB")}
            let url=root.appendingPathComponent(id.uuidString+".json")
            if FileManager.default.fileExists(atPath:url.path) {
                let old=try read(id)
                guard old.title == title, old.body == body, old.exercise == nil || exercise == nil || old.exercise == exercise else {
                    throw AIError.generation("此暂存 ID 已有不同内容，未覆盖")
                }
                if old.exercise == nil, let exercise {
                    let updated = AgentStagedOutput(id: id, title: title, body: body, createdAt: old.createdAt, exercise: exercise)
                    try JSONEncoder().encode(updated).write(to: url, options: .atomic)
                    return updated
                }
                return old
            }
            let output=AgentStagedOutput(id:id,title:title,body:body,createdAt:Date(),exercise:exercise)
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
            try JSONEncoder().encode(output).write(to:url,options:.atomic)
            return output
        }
    }
    public func read(_ id:UUID)throws->AgentStagedOutput{try JSONDecoder().decode(AgentStagedOutput.self,from:Data(contentsOf:root.appendingPathComponent(id.uuidString+".json")))}
    public func list()throws->[AgentStagedOutput] {
        guard FileManager.default.fileExists(atPath:root.path) else{return []}
        return try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil,options:.skipsHiddenFiles).filter{$0.pathExtension=="json"}.map{try JSONDecoder().decode(AgentStagedOutput.self,from:Data(contentsOf:$0))}.sorted{$0.createdAt>$1.createdAt}
    }
}

public enum AgentExerciseMarkdown {
    public static func render(title:String,question:String,answer:String)->String {"# \(title)\n\n\(question)\n\n## 参考答案\n\n\(answer)\n"}
}
