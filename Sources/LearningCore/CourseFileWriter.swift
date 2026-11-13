import Foundation

public struct CourseFileWriteReceipt:Sendable {
    public let revision:String?
    public let duplicate:Bool
    public init(revision:String?,duplicate:Bool){self.revision=revision;self.duplicate=duplicate}
}

public enum CourseFileWriter {
    public static func validate(path:String,manifest:CourseManifest,excluding:[String])throws {
        guard CoursePath.valid(path),path.lowercased().hasSuffix(".md"),
              !path.split(separator:"/").contains(where:{$0.hasPrefix(".") || CourseIndexer.ignoredDirectories.contains(String($0))}) else{throw ReaderError.invalidPath}
        let sections=manifest.sections.filter{$0.kind == .exercise}
        guard sections.contains(where:{$0.path=="." || path.hasPrefix($0.path+"/")}) else{
            throw ReaderError.course("目标必须位于课程的练习分组："+sections.map(\.path).joined(separator:"、"))
        }
        guard !((manifest.exclude ?? [])+excluding).contains(where:{path==$0 || path.hasPrefix($0+"/")}) else{throw ReaderError.course("目标路径已被课程排除")}
    }
    public static func create(data:Data,path:String,root:URL)throws->Bool {
        guard CoursePath.valid(path),!data.isEmpty,data.count<=8*1024*1024 else{throw ReaderError.invalidPath}
        let target=try CoursePath.destination(path,in:root)
        if FileManager.default.fileExists(atPath:target.path) {
            guard try Data(contentsOf:target)==data else{throw ReaderError.course("目标文件已存在且内容不同，未覆盖："+path)}
            return true
        }
        try FileManager.default.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true)
        let temporary=target.deletingLastPathComponent().appendingPathComponent(".agent-"+UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:temporary)}
        try data.write(to:temporary,options:.atomic)
        try FileManager.default.moveItem(at:temporary,to:target)
        return false
    }
    public static func move(path:String,to destination:String,root:URL)throws {
        guard CoursePath.valid(destination) else{throw ReaderError.invalidPath}
        let source=try CoursePath.file(path,in:root)
        if path==destination{return}
        let data=try Data(contentsOf:source)
        guard !FileManager.default.fileExists(atPath:root.appendingPathComponent(destination).path) else{throw ReaderError.course("目标文件已存在")}
        _=try create(data:data,path:destination,root:root)
        do{try FileManager.default.removeItem(at:source)}catch{try? FileManager.default.removeItem(at:root.appendingPathComponent(destination));throw error}
    }
    public static func delete(path:String,root:URL)throws {
        try FileManager.default.removeItem(at:CoursePath.file(path,in:root))
    }

}
