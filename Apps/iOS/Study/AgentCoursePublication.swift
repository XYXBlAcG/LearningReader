import Foundation
import LearningCore

struct AgentCourseTarget {
    let source:CourseSource
    let path:String
    var repositoryPath:String{source.configuration.root.isEmpty ? path:source.configuration.root+"/"+path}
    var description:String {
        "本地课程：\(source.title)\n目标：\(path)\n仅保存到本机，不提交 GitHub"
    }
}
struct AgentCoursePublication:Encodable {
    let courseID:String
    let path:String
    let revision:String?
    let duplicate:Bool
    let refreshIssue:String?
}
