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
        let base=root.standardizedFileURL.resolvingSymlinksInPath()
        var target=base
        for part in path.split(separator:"/") {
            target.appendPathComponent(String(part))
            do {
                let attributes=try FileManager.default.attributesOfItem(atPath:target.path)
                guard attributes[.type] as? FileAttributeType != .typeSymbolicLink else{throw ReaderError.invalidPath}
            }catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {}
        }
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
}
