import Foundation
import CryptoKit

public struct CourseLocalFile:Codable,Identifiable,Sendable {
    public let id:UUID
    public var path:String
    public let data:Data
    public var submitted:Bool
    public var replaces: Data?
    public init(id:UUID=UUID(),path:String,data:Data,submitted:Bool=false,replaces:Data?=nil) {
        self.id=id;self.path=path;self.data=data;self.submitted=submitted;self.replaces=replaces
    }
}

public final class CourseWorkspace:@unchecked Sendable {
    private static let lock=NSRecursiveLock()
    public let directory:URL
    public init(directory:URL){self.directory=directory}
    private var recordsURL:URL{directory.appendingPathComponent("files.json")}

    public func files()throws->[CourseLocalFile] {
        Self.lock.lock();defer{Self.lock.unlock()}
        guard FileManager.default.fileExists(atPath:recordsURL.path) else{return []}
        let records=try JSONDecoder().decode([CourseLocalFile].self,from:Data(contentsOf:recordsURL))
        guard Set(records.map(\.id)).count==records.count,Set(records.map(\.path)).count==records.count,
              records.allSatisfy({CoursePath.valid($0.path)}) else{throw ReaderError.invalidSnapshot}
        return records.sorted{$0.path.localizedStandardCompare($1.path) == .orderedAscending}
    }
    public func create(data:Data,path:String,base:CourseSnapshot)throws->Bool {
        Self.lock.lock();defer{Self.lock.unlock()}
        guard CoursePath.valid(path),!data.isEmpty,data.count<=8*1024*1024 else{throw ReaderError.invalidPath}
        var records=try files()
        if let existing=records.first(where:{$0.path.caseInsensitiveCompare(path) == .orderedSame}) {
            guard existing.path==path,existing.data==data else{throw ReaderError.course("本地文件已存在且内容不同："+path)}
            return true
        }
        if base.course.documents.contains(where:{$0.path.caseInsensitiveCompare(path) == .orderedSame}) || FileManager.default.fileExists(atPath:base.course.root.appendingPathComponent(path).path) {
            throw ReaderError.course("课程中已存在该路径，请选择新文件名："+path)
        }
        _=try CoursePath.destination(path,in:base.course.root)
        let folded=path.lowercased()
        guard !records.contains(where:{folded.hasPrefix($0.path.lowercased()+"/") || $0.path.lowercased().hasPrefix(folded+"/")}) else{throw ReaderError.invalidPath}
        records.append(.init(path:path,data:data))
        try save(records)
        return false
    }
    public func update(_ file: CourseLocalFile, data: Data) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        guard !data.isEmpty, data.count <= 8 * 1024 * 1024 else { throw ReaderError.invalidPath }
        var records = try files()
        guard let index = records.firstIndex(where: { $0.id == file.id && $0.path == file.path && $0.data == file.data }) else {
            throw ReaderError.course("本地草稿发生变化，请重新打开。")
        }
        if data == file.data { return }
        guard !records[index].submitted else { throw ReaderError.course("试卷已提交，请创建新版本。") }
        records[index] = .init(id: file.id, path: file.path, data: data, replaces: records[index].replaces)
        try save(records)
    }

    public func stageRevision(data: Data, path: String, expected: Data, base: CourseSnapshot) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        guard CoursePath.valid(path), !data.isEmpty, data.count <= 8 * 1024 * 1024 else { throw ReaderError.invalidPath }
        var records = try files()
        if let index = records.firstIndex(where: { $0.path == path }) {
            let current = records[index]
            guard current.data == expected else { throw ReaderError.course("本地草稿已变动，请重新预览。") }
            if current.data != data {
                records[index] = .init(id: current.id, path: path, data: data, replaces: current.submitted ? current.data : current.replaces)
            }
        } else {
            let original = try Data(contentsOf: CoursePath.file(path, in: base.course.root))
            guard original == expected else { throw ReaderError.course("课程文件已变动，请重新预览。") }
            guard original != data else { return }
            records.append(.init(path: path, data: data, replaces: original))
        }
        try save(records)
    }

    public func move(id:UUID,to path:String,base:CourseSnapshot)throws {
        Self.lock.lock();defer{Self.lock.unlock()}
        guard CoursePath.valid(path) else{throw ReaderError.invalidPath}
        var records=try files()
        guard let index=records.firstIndex(where:{$0.id==id}) else{throw ReaderError.course("本地文件不存在")}
        if records[index].path==path{return}
        guard !records.contains(where:{$0.path.caseInsensitiveCompare(path) == .orderedSame}),!base.course.documents.contains(where:{$0.path.caseInsensitiveCompare(path) == .orderedSame}),!FileManager.default.fileExists(atPath:base.course.root.appendingPathComponent(path).path) else{throw ReaderError.course("目标文件已存在："+path)}
        _=try CoursePath.destination(path,in:base.course.root)
        let folded=path.lowercased()
        guard !records.contains(where:{$0.id != id && (folded.hasPrefix($0.path.lowercased()+"/") || $0.path.lowercased().hasPrefix(folded+"/"))}) else{throw ReaderError.invalidPath}
        guard records[index].replaces == nil || records[index].submitted else {
            throw ReaderError.course("此文件是现有课程内容的修订，请先完成提交或删除本地修订。")
        }
        records[index].path=path;records[index].submitted=false;records[index].replaces=nil
        try save(records)
    }
    public func delete(id:UUID)throws {
        Self.lock.lock();defer{Self.lock.unlock()}
        var records=try files()
        guard records.contains(where:{$0.id==id}) else{throw ReaderError.course("本地文件不存在")}
        records.removeAll{$0.id==id}
        try save(records)
    }
    public func markSubmitted(id:UUID,path:String,data:Data)throws {
        Self.lock.lock();defer{Self.lock.unlock()}
        var records=try files()
        guard let index=records.firstIndex(where:{$0.id==id}),records[index].path==path,records[index].data==data else{throw ReaderError.course("本地文件已变动，请重新检查提交状态")}
        records[index].submitted=true
        try save(records)
    }
    public func snapshot(base:CourseSnapshot,configuration:ImportConfiguration)throws->CourseSnapshot {
        Self.lock.lock();defer{Self.lock.unlock()}
        let records=try files()
        guard !records.isEmpty else{return base}
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        let identity=Data(base.revision.utf8)+(try encoder.encode(Dictionary(uniqueKeysWithValues:records.map{($0.path,$0.data)})))
        let fingerprint=SHA256.hash(data:identity).map{String(format:"%02x",$0)}.joined()
        let destination=directory.appendingPathComponent("views/"+fingerprint)
        let repository=destination.appendingPathComponent("Repository")
        let store=SnapshotStore(directory:destination)
        let config=ImportConfiguration(root:"",markdown:configuration.markdown,excluding:configuration.excluding)
        if !FileManager.default.fileExists(atPath:repository.path) {
            let staging=directory.appendingPathComponent("prepare-"+UUID().uuidString)
            defer{try? FileManager.default.removeItem(at:staging)}
            try FileManager.default.createDirectory(at:staging,withIntermediateDirectories:true)
            let prepared=staging.appendingPathComponent("Repository")
            try FileManager.default.copyItem(at:base.course.root,to:prepared)
            for record in records {
                let file=prepared.appendingPathComponent(record.path)
                if FileManager.default.fileExists(atPath:file.path) {_=try CoursePath.file(record.path,in:prepared);try FileManager.default.removeItem(at:file)}
                _=try CourseFileWriter.create(data:record.data,path:record.path,root:prepared)
            }
            _=try SnapshotStore(directory:staging).openLocal(root:prepared,configuration:config)
            try FileManager.default.createDirectory(at:destination.deletingLastPathComponent(),withIntermediateDirectories:true)
            try FileManager.default.moveItem(at:staging,to:destination)
        }
        let views=try FileManager.default.contentsOfDirectory(at:destination.deletingLastPathComponent(),includingPropertiesForKeys:[.creationDateKey])
        let recent=views.filter{$0 != destination}.sorted{left,right in
            ((try? left.resourceValues(forKeys:[.creationDateKey]).creationDate) ?? .distantPast) > ((try? right.resourceValues(forKeys:[.creationDateKey]).creationDate) ?? .distantPast)
        }
        for old in recent.dropFirst(){try? FileManager.default.removeItem(at:old)}
        let snapshot=try store.openLocal(root:repository,configuration:config)
        return .init(revision:base.revision,root:destination,course:snapshot.course,derived:snapshot.derived)
    }
    private func save(_ records:[CourseLocalFile])throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        try JSONEncoder().encode(records).write(to:recordsURL,options:.atomic)
    }
}
