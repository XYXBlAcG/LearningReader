import Foundation
import AICore
import PracticeCore

struct SyncPayload: Codable {
    var schema = 1
    var updatedAt = Date()
    var courseKey = ""
    var deletedKeys:[String:Date]?
    var annotations: [CourseAnnotation] = []
    var studies: [StudyRecord] = []
    var lessons: [ClassroomLesson] = []
    var journal = LearningArchive()

    func merged(with remote: SyncPayload) -> SyncPayload {
        var result = self
        var annotations = Dictionary(uniqueKeysWithValues: remote.annotations.map { ($0.id, $0) })
        for item in self.annotations {
            if let old = annotations[item.id], old.updatedAt > item.updatedAt { continue }
            annotations[item.id] = item
        }
        result.annotations = annotations.values.sorted { $0.updatedAt > $1.updatedAt }

        var studies = Dictionary(uniqueKeysWithValues: remote.studies.map { ($0.id, $0) })
        for record in self.studies {
            guard let old = studies[record.id] else { studies[record.id] = record; continue }
            var merged = old.updatedAt > record.updatedAt ? old : record
            var versions = Dictionary(uniqueKeysWithValues: old.versions.map { ($0.id, $0) })
            for version in record.versions { if versions[version.id] == nil || record.updatedAt>=old.updatedAt { versions[version.id] = version } }
            merged.versions = versions.values.sorted { $0.date < $1.date }
            studies[record.id] = merged
        }
        result.studies = studies.values.sorted { $0.updatedAt > $1.updatedAt }

        var lessons = Dictionary(uniqueKeysWithValues: remote.lessons.map { ($0.id, $0) })
        for lesson in self.lessons {
            guard let old = lessons[lesson.id] else { lessons[lesson.id] = lesson; continue }
            lessons[lesson.id] = lesson.merged(with:old)
        }
        result.lessons = lessons.values.sorted { $0.date > $1.date }

        var events = Dictionary(uniqueKeysWithValues: remote.journal.events.map { ($0.id, $0) })
        for event in self.journal.events { events[event.id] = event }
        result.journal.events = events.values.sorted { $0.date < $1.date }
        var chapters = Dictionary(uniqueKeysWithValues: remote.journal.chapters.map { ($0.id, $0) })
        for chapter in self.journal.chapters {
            if let old = chapters[chapter.id], old.updatedAt > chapter.updatedAt { continue }
            chapters[chapter.id] = chapter
        }
        result.journal.chapters = chapters.values.sorted { $0.due < $1.due }
        result.journal.deviceID = self.journal.deviceID
        var deleted=remote.deletedKeys ?? [:]
        for (key,date) in deletedKeys ?? [:] {deleted[key]=max(date,deleted[key] ?? .distantPast)}
        func keep<T>(_ items:[T],key:(T)->String,updated:(T)->Date)->[T] {
            items.filter { item in
                let itemKey=key(item)
                guard let deletedAt=deleted[itemKey] else{return true}
                guard deletedAt > updated(item) else{deleted.removeValue(forKey:itemKey);return true}
                return false
            }
        }
        result.annotations=keep(result.annotations,key:{"annotation:"+$0.id.uuidString},updated:{$0.updatedAt})
        result.studies=keep(result.studies,key:{"study:"+$0.id.uuidString},updated:{$0.updatedAt})
        result.lessons=keep(result.lessons,key:{"lesson:"+$0.id.uuidString},updated:{$0.updatedAt ?? $0.date})
        result.journal.chapters=keep(result.journal.chapters,key:{"chapter:"+$0.id.uuidString},updated:{$0.updatedAt})
        result.deletedKeys=deleted
        result.updatedAt = Date()
        return result
    }
}

struct SyncFileRecord: Codable {
    var sha256: String
    var createdBy = "zhixu"
    var createdAt = Date()
}

struct SyncManifest: Codable {
    var schema = 1
    var files: [String: SyncFileRecord] = [:]
    var automaticTimeZoneID: String?
    var lastAutomaticDay: String?
    var lastBatchID: UUID?
}

extension SyncPayload {
    func comparisonData() throws -> Data {
        var value = self
        value.updatedAt = Date(timeIntervalSinceReferenceDate: 0)
        value.courseKey = ""
        value.deletedKeys = deletedKeys ?? [:]
        value.journal.deviceID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
        value.annotations.sort { $0.id.uuidString < $1.id.uuidString }
        value.studies.sort { $0.id.uuidString < $1.id.uuidString }
        for i in value.studies.indices { value.studies[i].versions.sort { $0.id.uuidString < $1.id.uuidString } }
        value.lessons.sort { $0.id.uuidString < $1.id.uuidString }
        for i in value.lessons.indices {
            value.lessons[i].drafts.sort { $0.id.uuidString < $1.id.uuidString }
            value.lessons[i].attachments.sort { $0.id.uuidString < $1.id.uuidString }
        }
        value.journal.events.sort { $0.id.uuidString < $1.id.uuidString }
        value.journal.chapters.sort { $0.id.uuidString < $1.id.uuidString }
        return try PersonalSyncEncoding.data(value)
    }
}

enum PersonalSyncEncoding {
    static func data<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }
}

enum SyncOwnershipError: LocalizedError {
    case external(String)
    var errorDescription: String? {
        switch self {
        case .external(let path): return "发现非知序创建的文件：\(path)。覆盖前需要确认。"
        }
    }
}
