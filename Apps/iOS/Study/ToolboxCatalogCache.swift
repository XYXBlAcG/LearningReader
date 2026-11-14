import Foundation
import LearningCore

@MainActor final class ToolboxCatalogCache {
    static let shared=ToolboxCatalogCache()
    private var cached:[String:CourseToolbox]=[:]
    private var pending:[String:Task<CourseToolbox,Error>]=[:]
    func value(for snapshot:CourseSnapshot)->CourseToolbox?{cached[snapshot.id]}
    func catalog(_ snapshot:CourseSnapshot)async throws->CourseToolbox {
        if let value=cached[snapshot.id]{return value}
        if let task=pending[snapshot.id]{return try await task.value}
        let task=Task.detached(priority:.userInitiated){try CourseToolbox.load(snapshot.course)}
        pending[snapshot.id]=task
        do {
            let value=try await task.value
            pending[snapshot.id]=nil
            cached[snapshot.id]=value
            if cached.count>4{cached=cached.filter{$0.key==snapshot.id}}
            return value
        }catch{pending[snapshot.id]=nil;throw error}
    }
}
