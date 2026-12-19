import Foundation
import AICore
import LearningCore

struct PracticeSourceLabels {
    static func key(_ source:StudySource)->String{source.courseID+":"+source.kind+":"+source.path}
    static func fallback(_ source:StudySource)->String {
        let components=source.path.split(separator:"/").map(String.init)
        guard let last=components.last else{return "本地内容"}
        let file=(last as NSString).deletingPathExtension,parent=components.dropLast().joined(separator:"/")
        return parent.isEmpty ? file : file + "（" + parent + "）"
    }
    static func labels(snapshot:CourseSnapshot,courseID:String)throws->[String:String] {
        var labels:[String:String]=[:]
        if let data=snapshot.course.indices["index.json"] {
            for item in try CourseNavigationIndex(data:data).items {
                let source=StudySource(courseID:courseID,kind:item.target.kind.rawValue,path:item.target.path)
                labels[key(source)]=item.label + "（" + item.target.path + "）"
            }
        }
        if let toolbox=try? CourseToolbox.load(snapshot.course){for card in toolbox.cards{labels[key(.init(courseID:courseID,kind:"toolbox",path:card.id))]="工具箱：" + card.name + "（" + card.card + "）"}}
        return labels
    }
    static func displayNameFallback(_ source: StudySource) -> String {
        let components = source.path.split(separator: "/").map(String.init)
        guard let last = components.last else { return "本地内容" }
        return (last as NSString).deletingPathExtension
    }
    static func displayNames(snapshot:CourseSnapshot,courseID:String)throws->[String:String] {
        var names:[String:String]=[:]
        if let data=snapshot.course.indices["index.json"] {
            for item in try CourseNavigationIndex(data:data).items {
                let source=StudySource(courseID:courseID,kind:item.target.kind.rawValue,path:item.target.path)
                names[key(source)]=item.label
            }
        }
        if let toolbox=try? CourseToolbox.load(snapshot.course){for card in toolbox.cards{names[key(.init(courseID:courseID,kind:"toolbox",path:card.id))]=card.name}}
        return names
    }
}
