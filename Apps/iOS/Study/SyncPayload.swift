import Foundation
import AICore
import PracticeCore

struct SyncPayload: Codable {
    var schema = 1
    var updatedAt = Date()
    var courseKey = ""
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
            for version in record.versions { if versions[version.id] == nil { versions[version.id] = version } }
            merged.versions = versions.values.sorted { $0.date < $1.date }
            studies[record.id] = merged
        }
        result.studies = studies.values.sorted { $0.updatedAt > $1.updatedAt }

        var lessons = Dictionary(uniqueKeysWithValues: remote.lessons.map { ($0.id, $0) })
        for lesson in self.lessons {
            guard let old = lessons[lesson.id] else { lessons[lesson.id] = lesson; continue }
            var merged = old.date > lesson.date ? old : lesson
            var drafts = Dictionary(uniqueKeysWithValues: old.drafts.map { ($0.id, $0) })
            for draft in lesson.drafts { drafts[draft.id] = draft }
            merged.drafts = drafts.values.sorted { $0.date < $1.date }
            var attachments = Dictionary(uniqueKeysWithValues: old.attachments.map { ($0.id, $0) })
            for attachment in lesson.attachments { attachments[attachment.id] = attachment }
            merged.attachments = attachments.values.sorted { $0.name < $1.name }
            lessons[lesson.id] = merged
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
}

enum SyncOwnershipError: LocalizedError {
    case external(String)
    var errorDescription: String? {
        switch self {
        case .external(let path): return "发现非知序创建的文件：\(path)。覆盖前需要确认。"
        }
    }
}
