import Foundation

struct ClassroomAttachment:Codable,Identifiable,Equatable {
    enum Kind:String,Codable {case image,pdf,text,presentation}
    let id:UUID
    let name:String
    let filename:String
    let kind:Kind
    var selectedPages:[Int]? = nil
}
struct ClassroomDraft:Codable,Identifiable {
    var id=UUID()
    var text:String
    let sources:[ClassroomAttachment]
    var date=Date()
    var confirmed=false
    var keywords=""
    var model=""
}
struct ClassroomLesson:Codable,Identifiable {
    var id=UUID()
    var title:String
    var source:LearningLocation?
    var date=Date()
    var updatedAt:Date?
    var keywords=""
    var attachments:[ClassroomAttachment]=[]
    var drafts:[ClassroomDraft]=[]
}
extension ClassroomLesson {
    func merged(with other:ClassroomLesson)->ClassroomLesson {
        let selfIsNewer=(updatedAt ?? date)>=(other.updatedAt ?? other.date)
        let newer=selfIsNewer ? self:other
        var result=newer
        var draftsByID=Dictionary(uniqueKeysWithValues:other.drafts.map{($0.id,$0)})
        for draft in drafts where draftsByID[draft.id]==nil || selfIsNewer {draftsByID[draft.id]=draft}
        result.drafts=draftsByID.values.sorted{$0.date<$1.date}
        var attachmentsByID=Dictionary(uniqueKeysWithValues:other.attachments.map{($0.id,$0)})
        for attachment in attachments where attachmentsByID[attachment.id]==nil || selfIsNewer {attachmentsByID[attachment.id]=attachment}
        result.attachments=attachmentsByID.values.sorted{$0.name<$1.name}
        return result
    }
}

final class ClassroomStore {
    private struct Archive:Codable {var version=1;var lessons:[ClassroomLesson]=[]}
    private var archive:Archive
    let root:URL
    var lessons:[ClassroomLesson] {archive.lessons}
    init(root:URL)throws {
        self.root=root
        let url=root.appendingPathComponent("lessons.json")
        archive=FileManager.default.fileExists(atPath:url.path) ? try JSONDecoder().decode(Archive.self,from:Data(contentsOf:url)):Archive()
        guard archive.version==1 else{throw CocoaError(.fileReadCorruptFile)}
    }
    func file(_ attachment:ClassroomAttachment)throws->URL {
        guard attachment.filename==URL(fileURLWithPath:attachment.filename).lastPathComponent,!attachment.filename.contains("..") else{throw CocoaError(.fileReadCorruptFile)}
        return root.appendingPathComponent("assets").appendingPathComponent(attachment.filename)
    }
    func importData(_ data:Data,name:String,kind:ClassroomAttachment.Kind)throws->ClassroomAttachment {
        guard data.count<=50*1024*1024 else{throw CocoaError(.fileReadTooLarge)}
        let id=UUID(),ext=URL(fileURLWithPath:name).pathExtension.filter{$0.isLetter || $0.isNumber}
        let item=ClassroomAttachment(id:id,name:name,filename:id.uuidString+(ext.isEmpty ? "":"."+ext),kind:kind)
        let url=try file(item)
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try data.write(to:url,options:.atomic);return item
    }
    func trash(_ item:ClassroomAttachment)throws {
        let source=try file(item)
        let folder=root.appendingPathComponent("trash")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let destination=folder.appendingPathComponent(item.filename)
        if FileManager.default.fileExists(atPath:destination.path){try FileManager.default.removeItem(at:destination)}
        try FileManager.default.moveItem(at:source,to:destination)
    }
    func restore(_ item:ClassroomAttachment)throws {
        let source=root.appendingPathComponent("trash").appendingPathComponent(item.filename)
        let destination=try file(item)
        try FileManager.default.createDirectory(at:destination.deletingLastPathComponent(),withIntermediateDirectories:true)
        if FileManager.default.fileExists(atPath:destination.path){try FileManager.default.removeItem(at:destination)}
        try FileManager.default.moveItem(at:source,to:destination)
    }
    func save(_ lesson:ClassroomLesson)throws {
        var next=archive
        if let i=next.lessons.firstIndex(where:{$0.id==lesson.id}){next.lessons[i]=lesson}else{next.lessons.append(lesson)}
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        try JSONEncoder().encode(next).write(to:root.appendingPathComponent("lessons.json"),options:.atomic);archive=next
    }
    func delete(_ id:UUID)throws {
        var next=archive;next.lessons.removeAll{$0.id==id}
        try JSONEncoder().encode(next).write(to:root.appendingPathComponent("lessons.json"),options:.atomic);archive=next
    }
}
