import SwiftUI
import LearningCore

enum LearningTab:String,CaseIterable,Identifiable {
    case home,catalog
    var id:String {rawValue}
    var title:String {switch self{case .home:return "首页";case .catalog:return "目录"}}
    var symbol:String {switch self{case .home:return "house";case .catalog:return "list.bullet"}}
}

extension LearningLocation {
    init(course:CourseSource,kind:String,path:String,title:String){
        let key=course.repositoryID.map{"github:\($0):\(course.branch):\(course.configuration.root)"} ?? "local:"+course.id
        self.init(courseKey:key,courseID:course.id,kind:kind,path:path,title:title)
    }
}
