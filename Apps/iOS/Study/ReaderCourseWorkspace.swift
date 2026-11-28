import Foundation
import LearningCore

extension ReaderModel {
    func updateLocalEnglishPaper(courseID: String, path: String, markdown: String) async throws {
        guard let source = library.sources.first(where: { $0.id == courseID }), source.repository != nil else {
            throw ReaderError.invalidRepository
        }
        let workspace = courseWorkspace(source)
        try await BackgroundWork.run {
            guard let file = try workspace.files().first(where: { $0.path == path }) else {
                throw ReaderError.course("找不到保存过的本地草稿。")
            }
            try workspace.update(file, data: Data(markdown.utf8))
        }
        try await reloadLocalCourse(source)
    }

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
                let duplicate=try await BackgroundWork.run{try CourseFileWriter.create(data:data,path:target.path,root:courseRoot)}
                do {
                    let prepared=try await BackgroundWork.run{try store.openLocal(root:root,configuration:source.configuration)}
                    replaceLocalSnapshot(prepared,source:source)
                }catch{return .init(courseID:source.id,path:target.path,revision:nil,duplicate:duplicate,refreshIssue:error.localizedDescription)}
                return .init(courseID:source.id,path:target.path,revision:nil,duplicate:duplicate,refreshIssue:nil)
            }
        }else{
            let workspace=courseWorkspace(source)
            guard let base=try await BackgroundWork.run({try store.current()}) else{throw ReaderError.course("课程尚未缓存，请先下载课程")}
            duplicate=try await BackgroundWork.run{try workspace.create(data:data,path:target.path,base:base)}
            do {
                let prepared=try await BackgroundWork.run{try workspace.snapshot(base:base,configuration:source.configuration)}
                replaceLocalSnapshot(prepared,source:source)
            }catch{return .init(courseID:source.id,path:target.path,revision:nil,duplicate:duplicate,refreshIssue:error.localizedDescription)}
        }
        return .init(courseID:source.id,path:target.path,revision:nil,duplicate:duplicate,refreshIssue:nil)
    }
    func localCourseFiles(_ source:CourseSource)async throws->[CourseLocalFile] {
        if source.localPath==nil {let workspace=courseWorkspace(source);return try await BackgroundWork.run{try workspace.files()}}
        return try await withLocalRepository(source){root in
            let store=SnapshotStore(directory:sourceDirectory(source))
            return try await BackgroundWork.run {
                let snapshot=try store.openLocal(root:root,configuration:source.configuration)
                return try snapshot.course.documents.filter{$0.kind == .exercise}.map{document in
                    .init(path:document.path,data:try Data(contentsOf:CoursePath.file(document.path,in:snapshot.course.root)))
                }
            }
        }
    }
    func moveLocalCourseFile(_ file:CourseLocalFile,source:CourseSource,to path:String)async throws {
        let target=try await agentCourseTarget(courseID:source.id,path:path)
        if source.localPath != nil {
            try await mutateLocalFile(file,source:source,destination:target.path)
            return
        }else{
            let store=SnapshotStore(directory:sourceDirectory(source)),workspace=courseWorkspace(source)
            try await BackgroundWork.run {
                guard let base=try store.current() else{throw ReaderError.invalidSnapshot}
                try workspace.move(id:file.id,to:target.path,base:base)
            }
        }
        try await reloadLocalCourse(source)
    }
    func deleteLocalCourseFile(_ file:CourseLocalFile,source:CourseSource)async throws {
        if source.localPath != nil {
            try await mutateLocalFile(file,source:source,destination:nil)
            return
        }else{let workspace=courseWorkspace(source);try await BackgroundWork.run{try workspace.delete(id:file.id)}}
        try await reloadLocalCourse(source)
    }
    func reloadLocalCourse(_ source:CourseSource)async throws {
        let store=SnapshotStore(directory:sourceDirectory(source))
        if source.localPath != nil {
            try await withLocalRepository(source){root in
                let prepared=try await BackgroundWork.run{try store.openLocal(root:root,configuration:source.configuration)}
                replaceLocalSnapshot(prepared,source:source)
            }
        }else{
            let workspace=courseWorkspace(source)
            let prepared=try await BackgroundWork.run {
                guard let base=try store.current() else{throw ReaderError.invalidSnapshot}
                return try workspace.snapshot(base:base,configuration:source.configuration)
            }
            replaceLocalSnapshot(prepared,source:source)
        }
    }
    func submitLocalCourseFile(_ file:CourseLocalFile,source:CourseSource)async throws {
        guard let repository=source.repository else{throw ReaderError.invalidRepository}
        let workspace=courseWorkspace(source)
        guard try workspace.files().contains(where:{$0.id==file.id && $0.path==file.path && $0.data==file.data}) else{throw ReaderError.course("本地文件已变动，请重新打开")}
        let target=try await agentCourseTarget(courseID:source.id,path:file.path)
        let token=try await githubAccessToken()
        let client = GitHubSyncClient()
        if let expected = file.replaces {
            let remote = try await client.read(repository: repository, path: target.repositoryPath, branch: source.branch, token: token)
            if remote?.data != file.data {
                guard let remote, remote.data == expected else {
                    throw ReaderError.course("GitHub 上的文件已变动，请更新课程后核对两份内容。")
                }
                _ = try await client.write(repository: repository, path: target.repositoryPath, branch: source.branch,
                                           message: "知序：更新课程练习", data: file.data, sha: remote.sha, token: token)
            }
        } else {
            _ = try await client.create(repository: repository, path: target.repositoryPath, branch: source.branch,
                                        message: "知序：添加课程习题", data: file.data, token: token)
        }
        try workspace.markSubmitted(id:file.id,path:file.path,data:file.data)
    }
    private func withLocalRepository<Value>(_ source:CourseSource,operation:(URL)async throws->Value)async throws->Value {
        guard let path=source.localPath else{throw ReaderError.invalidPath}
        let root=try source.localBookmark.map{try CourseBookmark.resolve($0).url} ?? URL(fileURLWithPath:path)
        let scoped=root.startAccessingSecurityScopedResource();defer{if scoped{root.stopAccessingSecurityScopedResource()}}
        try CourseLocalAccess.ensureAvailable(root)
        return try await operation(root)
    }
    private func mutateLocalFile(_ file:CourseLocalFile,source:CourseSource,destination:String?)async throws {
        try await withLocalRepository(source){root in
            let store=SnapshotStore(directory:sourceDirectory(source))
            let prepared=try await BackgroundWork.run {
                let base=try store.openLocal(root:root,configuration:source.configuration)
                let original=try Data(contentsOf:CoursePath.file(file.path,in:base.course.root))
                if let destination{try CourseFileWriter.move(path:file.path,to:destination,root:base.course.root)}
                else{try CourseFileWriter.delete(path:file.path,root:base.course.root)}
                do{return try store.openLocal(root:root,configuration:source.configuration)}
                catch {
                    _=try CourseFileWriter.create(data:original,path:file.path,root:base.course.root)
                    if let destination,destination != file.path{try CourseFileWriter.delete(path:destination,root:base.course.root)}
                    throw error
                }
            }
            replaceLocalSnapshot(prepared,source:source)
        }
    }

}
