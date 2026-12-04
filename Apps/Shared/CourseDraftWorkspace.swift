import Foundation
import LearningCore

extension ReaderModel {
    func courseWorkspace(_ source:CourseSource)->CourseWorkspace {
        CourseWorkspace(directory:sourceDirectory(source).appendingPathComponent("workspace"))
    }
    func agentCourseTarget(courseID:String,path:String)async throws->AgentCourseTarget {
        guard let source=library.sources.first(where:{$0.id==courseID}) else{throw ReaderError.course("课程不存在，请先列出课程")}
        let snapshot=try await agentSnapshot(courseID:courseID)
        try CourseFileWriter.validate(path:path,manifest:snapshot.course.manifest,excluding:source.configuration.excluding)
        return .init(source:source,path:path)
    }
    func saveAgentCourseFile(_ target:AgentCourseTarget,markdown:String)async throws->AgentCoursePublication {
        let source=target.source,data=Data(markdown.utf8),store=SnapshotStore(directory:sourceDirectory(target.source))
        let duplicate:Bool
        if source.localPath != nil {
            return try await withLocalRepository(source){root in
                let courseRoot=source.configuration.root.isEmpty ? root:try CoursePath.file(source.configuration.root,in:root)
                let duplicate=try await BackgroundWork.run {
                    let current = try store.openLocal(root: root, configuration: source.configuration)
                    try CourseFileWriter.validate(path: target.path, manifest: current.course.manifest, excluding: source.configuration.excluding)
                    return try CourseFileWriter.create(data: data, path: target.path, root: courseRoot)
                }
                do {
                    let prepared=try await BackgroundWork.run{try store.openLocal(root:root,configuration:source.configuration)}
                    replaceLocalSnapshot(prepared,source:source)
                }catch{return .init(courseID:source.id,path:target.path,revision:nil,duplicate:duplicate,refreshIssue:error.localizedDescription)}
                return .init(courseID:source.id,path:target.path,revision:nil,duplicate:duplicate,refreshIssue:nil)
            }
        }else{
            let workspace=courseWorkspace(source)
            guard let base=try await BackgroundWork.run({try store.current()}) else{throw ReaderError.course("课程尚未缓存，请先下载课程")}
            duplicate=try await BackgroundWork.run {
                try CourseFileWriter.validate(path: target.path, manifest: base.course.manifest, excluding: source.configuration.excluding)
                return try workspace.create(data: data, path: target.path, base: base)
            }
            do {
                let prepared=try await BackgroundWork.run{try workspace.snapshot(base:base,configuration:source.configuration)}
                replaceLocalSnapshot(prepared,source:source)
            }catch{return .init(courseID:source.id,path:target.path,revision:nil,duplicate:duplicate,refreshIssue:error.localizedDescription)}
        }
        return .init(courseID:source.id,path:target.path,revision:nil,duplicate:duplicate,refreshIssue:nil)
    }
    func withLocalRepository<Value>(_ source:CourseSource,operation:(URL)async throws->Value)async throws->Value {
        guard let path=source.localPath else{throw ReaderError.invalidPath}
        let root=try source.localBookmark.map{try CourseBookmark.resolve($0).url} ?? URL(fileURLWithPath:path)
        let scoped=root.startAccessingSecurityScopedResource();defer{if scoped{root.stopAccessingSecurityScopedResource()}}
        try CourseLocalAccess.ensureAvailable(root)
        return try await operation(root)
    }
}
