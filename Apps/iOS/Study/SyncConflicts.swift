import Foundation
import AICore
import PracticeCore

enum SyncConflictWinner: String, Codable, Equatable {
    case local, remote
}

struct SyncConflict: Codable, Equatable {
    var key: String
    var kind: String
    var localJSON: Data?
    var remoteJSON: Data?
    var winner: SyncConflictWinner
    var updatedAt: Date?

    var signature: String {
        StudySource.hash([key, winner.rawValue,
                           localJSON?.base64EncodedString() ?? "",
                           remoteJSON?.base64EncodedString() ?? ""].joined(separator: "|"))
    }
}

struct SyncConflictReport: Codable, Equatable {
    var target: String
    var detectedAt: Date
    var conflicts: [SyncConflict]
    var archivePath: String?

    var signature: String { conflicts.map(\.signature).sorted().joined(separator: "|") }
}

enum SyncConflictArchive {
    static func directory(root: URL? = nil) -> URL {
        let base = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("LearningReader/SyncConflicts", isDirectory: true)
    }

    @discardableResult
    static func save(_ report: SyncConflictReport, root: URL? = nil) throws -> URL {
        let folder = directory(root: root).appendingPathComponent(StudySource.hash(report.target), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let name = formatter.string(from: report.detectedAt).replacingOccurrences(of: ":", with: "-")
        let url = folder.appendingPathComponent(name + ".json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(report).write(to: url, options: .atomic)
        return url
    }
}

extension SyncPayload {
    /// Detects entities that both sides changed differently since the shared baseline.
    /// Resolution itself stays with `merged(with:)`; this only reports the loser.
    func conflicts(against remote: SyncPayload, baseline: SyncPayload?, merged: SyncPayload) -> [SyncConflict] {
        guard let baseline else { return [] }
        let localMap = entityMap()
        let remoteMap = remote.entityMap()
        let baselineMap = baseline.entityMap()
        let mergedMap = merged.entityMap()
        var result: [SyncConflict] = []
        for key in Set(localMap.keys).union(remoteMap.keys).sorted() {
            let localValue = localMap[key]
            let remoteValue = remoteMap[key]
            let baseValue = baselineMap[key]?.canonical
            let localCanonical = localValue?.canonical
            let remoteCanonical = remoteValue?.canonical
            guard localCanonical != baseValue, remoteCanonical != baseValue,
                  localCanonical != remoteCanonical else { continue }
            let winner = winner(local: localValue, remote: remoteValue, merged: mergedMap[key],
                                localTombstone: deletedKeys?[key], remoteTombstone: remote.deletedKeys?[key])
            let winnerValue = winner == .local ? localValue : remoteValue
            result.append(.init(
                key: key,
                kind: key.split(separator: ":", maxSplits: 1).first.map(String.init) ?? "entity",
                localJSON: localValue?.raw,
                remoteJSON: remoteValue?.raw,
                winner: winner,
                updatedAt: winnerValue?.updatedAt ?? mergedMap[key]?.updatedAt
                    ?? localValue?.updatedAt ?? remoteValue?.updatedAt
            ))
        }
        return result
    }

    private struct EntitySnapshot {
        let key: String
        let canonical: Data
        let raw: Data
        let updatedAt: Date?
    }

    private func entityMap() -> [String: EntitySnapshot] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var map: [String: EntitySnapshot] = [:]
        for item in annotations {
            let key = "annotation:" + item.id.uuidString
            guard let raw = try? encoder.encode(item),
                  let canonical = try? encoder.encode(canonicalAnnotation(item)) else { continue }
            map[key] = .init(key: key, canonical: canonical, raw: raw, updatedAt: item.updatedAt)
        }
        for record in studies {
            let key = "study:" + record.id.uuidString
            guard let raw = try? encoder.encode(record),
                  let canonical = try? encoder.encode(canonicalStudy(record)) else { continue }
            map[key] = .init(key: key, canonical: canonical, raw: raw, updatedAt: record.updatedAt)
        }
        for lesson in lessons {
            let key = "lesson:" + lesson.id.uuidString
            guard let raw = try? encoder.encode(lesson),
                  let canonical = try? encoder.encode(CanonicalLesson(lesson)) else { continue }
            map[key] = .init(key: key, canonical: canonical, raw: raw, updatedAt: lesson.updatedAt ?? lesson.date)
        }
        for chapter in journal.chapters {
            let key = "chapter:" + chapter.id.uuidString
            guard let raw = try? encoder.encode(chapter),
                  let canonical = try? encoder.encode(canonicalChapter(chapter)) else { continue }
            map[key] = .init(key: key, canonical: canonical, raw: raw, updatedAt: chapter.updatedAt)
        }
        return map
    }

    private func winner(local: EntitySnapshot?, remote: EntitySnapshot?, merged: EntitySnapshot?,
                        localTombstone: Date?, remoteTombstone: Date?) -> SyncConflictWinner {
        if let merged {
            if let local, merged.canonical == local.canonical { return .local }
            if let remote, merged.canonical == remote.canonical { return .remote }
        } else {
            if local == nil { return .local }
            if remote == nil { return .remote }
            return (localTombstone ?? .distantPast) >= (remoteTombstone ?? .distantPast) ? .local : .remote
        }
        let localDate = local?.updatedAt ?? .distantPast
        let remoteDate = remote?.updatedAt ?? .distantPast
        return localDate >= remoteDate ? .local : .remote
    }

    private func canonicalAnnotation(_ item: CourseAnnotation) -> CourseAnnotation { item }

    private func canonicalStudy(_ record: StudyRecord) -> StudyRecord {
        var copy = record
        copy.versions.sort { $0.id.uuidString < $1.id.uuidString }
        return copy
    }

    private func canonicalChapter(_ chapter: ChapterReview) -> ChapterReview { chapter }
}

private struct CanonicalLesson: Encodable {
    let id: UUID
    let title: String
    let source: LearningLocation?
    let date: Date
    let updatedAt: Date?
    let keywords: String
    let noteMarkdown: String?
    let attachments: [ClassroomAttachment]
    let drafts: [CanonicalDraft]
    let course: ClassroomInboxCourse?
    let notes: [ClassroomNote]?
    let receivedCaptures: [UUID]?

    init(_ lesson: ClassroomLesson) {
        id = lesson.id
        title = lesson.title
        source = lesson.source
        date = lesson.date
        updatedAt = lesson.updatedAt
        keywords = lesson.keywords
        noteMarkdown = lesson.noteMarkdown
        attachments = lesson.attachments.sorted { $0.id.uuidString < $1.id.uuidString }
        drafts = lesson.drafts.sorted { $0.id.uuidString < $1.id.uuidString }.map(CanonicalDraft.init)
        course = lesson.course
        notes = lesson.notes?.sorted { $0.id.uuidString < $1.id.uuidString }
        receivedCaptures = lesson.receivedCaptures?.sorted { $0.uuidString < $1.uuidString }
    }
}

private struct CanonicalDraft: Encodable {
    let id: UUID
    let text: String
    let sources: [ClassroomAttachment]
    let date: Date
    let confirmed: Bool
    let keywords: String
    let model: String
    let citedPages: [CanonicalCitedPages]?

    init(_ draft: ClassroomDraft) {
        id = draft.id
        text = draft.text
        sources = draft.sources.sorted { $0.id.uuidString < $1.id.uuidString }
        date = draft.date
        confirmed = draft.confirmed
        keywords = draft.keywords
        model = draft.model
        citedPages = draft.citedPages?.map { CanonicalCitedPages(id: $0.key, pages: $0.value) }
            .sorted { $0.id.uuidString < $1.id.uuidString }
    }
}

private struct CanonicalCitedPages: Encodable {
    let id: UUID
    let pages: [Int]
}
