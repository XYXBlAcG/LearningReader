import Foundation

enum SyncDecoding {
    static func payload(_ data:Data?)throws->SyncPayload {
        guard let data else{return SyncPayload()}
        let value=try JSONDecoder().decode(SyncPayload.self,from:data)
        guard value.schema==1 else{throw CocoaError(.fileReadCorruptFile)}
        for ids in [value.annotations.map(\.id),value.studies.map(\.id),value.lessons.map(\.id),value.journal.events.map(\.id),value.journal.chapters.map(\.id)] {
            guard Set(ids).count==ids.count else{throw CocoaError(.fileReadCorruptFile)}
        }
        for lesson in value.lessons {guard Set(lesson.drafts.map(\.id)).count==lesson.drafts.count,Set(lesson.attachments.map(\.id)).count==lesson.attachments.count else{throw CocoaError(.fileReadCorruptFile)}}
        for study in value.studies {guard Set(study.versions.map(\.id)).count==study.versions.count else{throw CocoaError(.fileReadCorruptFile)}}
        return value
    }
    static func manifest(_ data:Data?)throws->SyncManifest {
        guard let data else{return SyncManifest()}
        let value=try JSONDecoder().decode(SyncManifest.self,from:data)
        guard value.schema==1 else{throw CocoaError(.fileReadCorruptFile)};return value
    }
}
extension SyncPayload {
    var liveKeys:Set<String>{Set(annotations.map{"annotation:"+$0.id.uuidString}+studies.map{"study:"+$0.id.uuidString}+lessons.map{"lesson:"+$0.id.uuidString}+journal.chapters.map{"chapter:"+$0.id.uuidString})}
    func recordingDeletions(since baseline:SyncPayload?)->SyncPayload {
        var next=self,deleted=deletedKeys ?? [:]
        for key in (baseline?.liveKeys ?? []).subtracting(liveKeys){deleted[key]=Date()}
        next.deletedKeys=deleted;return next
    }
}
struct SyncBaselineStore {
    let root:URL
    init(root:URL=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("LearningReader/SyncBaselines")){self.root=root}
    func load(_ key:String)throws->SyncPayload? {let url=root.appendingPathComponent(key+".json");return FileManager.default.fileExists(atPath:url.path) ? try SyncDecoding.payload(Data(contentsOf:url)):nil}
    func save(_ payload:SyncPayload,key:String)throws {try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);try JSONEncoder().encode(payload).write(to:root.appendingPathComponent(key+".json"),options:.atomic)}
}
