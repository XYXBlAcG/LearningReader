import Foundation
import LearningCore

struct AgentCourseTarget {
    let source:CourseSource
    let path:String
    var repositoryPath:String{source.configuration.root.isEmpty ? path:source.configuration.root+"/"+path}
    var description:String {
        if let repository=source.repository{return "仓库：\(repository.fullName)\n分支：\(source.branch)\n目标：\(repositoryPath)"}
        return "本地课程：\(source.title)\n目标：\(path)"
    }
}
struct AgentCoursePublication:Encodable {
    let courseID:String
    let path:String
    let revision:String?
    let duplicate:Bool
    let refreshIssue:String?
}
