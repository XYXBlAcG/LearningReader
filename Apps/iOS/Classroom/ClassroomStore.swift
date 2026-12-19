import Foundation

struct ClassroomAttachment:Codable,Identifiable,Equatable,Sendable {
    typealias Kind = ClassroomCaptureKind
    let id:UUID
    let name:String
    let filename:String
    let kind:Kind
    var selectedPages:[Int]? = nil
    var capturedAt: Date? = nil

    var supportsAnalysis: Bool { kind != .presentation || kind.supportsPages(name: name) }
}
struct ClassroomDraft:Codable,Identifiable,Sendable {
    var id=UUID()
    var text:String
    let sources:[ClassroomAttachment]
    var date=Date()
    var confirmed=false
    var keywords=""
    var model=""
    var citedPages: [UUID: [Int]]? = nil
}
struct ClassroomNote: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let date: Date
    let text: String
}

struct ClassroomLesson:Codable,Identifiable,Sendable {
    var id=UUID()
    var title:String
    var source:LearningLocation?
    var date=Date()
    var updatedAt:Date?
    var keywords=""
    var noteMarkdown:String? = nil
    var attachments:[ClassroomAttachment]=[]
    var drafts:[ClassroomDraft]=[]
    var course: ClassroomInboxCourse? = nil
    var notes: [ClassroomNote]? = nil
    var receivedCaptures: Set<UUID>? = nil

    var combinedKeywords: String {
        ([keywords] + (notes ?? []).sorted { $0.date < $1.date }.map(\.text))
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n\n")
    }
    var confirmedDraft: ClassroomDraft? {
        drafts.filter(\.confirmed).max { $0.date < $1.date }
    }
    /// 正式笔记正文（Markdown）。旧课堂未显式保存过正文时，回退显示最新一份已确认整理稿。
    var resolvedNoteMarkdown: String {
        noteMarkdown ?? confirmedDraft?.text ?? ""
    }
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
        result.attachments = attachmentsByID.values.sorted { ($0.capturedAt ?? .distantPast, $0.name) < ($1.capturedAt ?? .distantPast, $1.name) }
        var notesByID = Dictionary(uniqueKeysWithValues: (other.notes ?? []).map { ($0.id, $0) })
        for note in notes ?? [] where notesByID[note.id] == nil || selfIsNewer { notesByID[note.id] = note }
        if !notesByID.isEmpty { result.notes = notesByID.values.sorted { $0.date < $1.date } }
        let received = (receivedCaptures ?? []).union(other.receivedCaptures ?? [])
        if !received.isEmpty { result.receivedCaptures = received }
        if result.noteMarkdown == nil { result.noteMarkdown = selfIsNewer ? other.noteMarkdown : self.noteMarkdown }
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
    func receive(_ packet: ClassroomInboxPacket, files: [ClassroomCaptureFile], in lesson: ClassroomLesson) throws -> ClassroomLesson {
        guard files.count == packet.files.count else { throw CocoaError(.fileReadCorruptFile) }
        if let imported = lessons.first(where: { $0.receivedCaptures?.contains(packet.id) == true }) { return imported }
        var result = lesson
        var copied: [URL] = []
        do {
            for (source, record) in zip(files, packet.files) {
                let attachment = ClassroomAttachment(id: record.id, name: record.name, filename: record.filename,
                                                     kind: record.kind, capturedAt: packet.date)
                let destination = try file(attachment)
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: destination.path) {
                    guard try Data(contentsOf: destination, options: .mappedIfSafe) == Data(contentsOf: source.url, options: .mappedIfSafe) else {
                        throw CocoaError(.fileWriteFileExists)
                    }
                } else {
                    try source.copy(to: destination)
                    copied.append(destination)
                }
                result.attachments.append(attachment)
            }
            if !packet.notes.isEmpty {
                result.notes = (result.notes ?? []) + [.init(id: packet.id, date: packet.date, text: packet.notes)]
            }
            result.receivedCaptures = (result.receivedCaptures ?? []).union([packet.id])
            result.updatedAt = .now
            try save(result)
            return result
        } catch {
            for file in copied { try? FileManager.default.removeItem(at: file) }
            throw error
        }
    }

    func referencedFile(_ item: ClassroomAttachment) throws -> URL {
        let original = try file(item)
        if FileManager.default.fileExists(atPath: original.path) { return original }
        let trashed = root.appendingPathComponent("trash").appendingPathComponent(item.filename)
        guard FileManager.default.fileExists(atPath: trashed.path) else { throw CocoaError(.fileNoSuchFile) }
        return trashed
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
