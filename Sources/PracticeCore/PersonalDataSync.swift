import Foundation
import AICore

/// Cross-device payload shared by the macOS iCloud transport. The encoded shape is
/// compatible with the iOS `SyncPayload`: iOS-only classroom/journal keys are
/// ignored when reading and emitted as empty defaults when writing.
public struct PortableSyncPayload: Codable, Sendable {
    public var schema = 1
    public var updatedAt = Date()
    public var courseKey = ""
    public var deletedKeys: [String: Date]?
    public var annotations: [CourseAnnotation] = []
    public var studies: [StudyRecord] = []

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case schema, updatedAt, courseKey, deletedKeys, annotations, studies, lessons, journal
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schema = try values.decodeIfPresent(Int.self, forKey: .schema) ?? 1
        guard schema == 1 else { throw CocoaError(.fileReadCorruptFile) }
        updatedAt = try values.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        courseKey = try values.decodeIfPresent(String.self, forKey: .courseKey) ?? ""
        deletedKeys = try values.decodeIfPresent([String: Date].self, forKey: .deletedKeys)
        annotations = try values.decodeIfPresent([CourseAnnotation].self, forKey: .annotations) ?? []
        studies = try values.decodeIfPresent([StudyRecord].self, forKey: .studies) ?? []
        guard Set(annotations.map(\.id)).count == annotations.count,
              Set(studies.map(\.id)).count == studies.count,
              studies.allSatisfy({ Set($0.versions.map(\.id)).count == $0.versions.count })
        else { throw CocoaError(.fileReadCorruptFile) }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(schema, forKey: .schema)
        try values.encode(updatedAt, forKey: .updatedAt)
        try values.encode(courseKey, forKey: .courseKey)
        try values.encodeIfPresent(deletedKeys, forKey: .deletedKeys)
        try values.encode(annotations, forKey: .annotations)
        try values.encode(studies, forKey: .studies)
        try values.encode([String](), forKey: .lessons)
        try values.encode(PortableSyncJournalStub(), forKey: .journal)
    }
}

private struct PortableSyncJournalStub: Encodable {
    var version = 1
    var deviceID = UUID()
    var events: [String] = []
    var chapters: [String] = []
}

public extension PortableSyncPayload {
    var liveKeys: Set<String> {
        Set(annotations.map { "annotation:" + $0.id.uuidString } + studies.map { "study:" + $0.id.uuidString })
    }

    func recordingDeletions(since baseline: PortableSyncPayload?) -> PortableSyncPayload {
        var next = self
        var deleted = deletedKeys ?? [:]
        for key in (baseline?.liveKeys ?? []).subtracting(liveKeys) { deleted[key] = Date() }
        next.deletedKeys = deleted
        return next
    }

    func merged(with remote: PortableSyncPayload) -> PortableSyncPayload {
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
            for version in record.versions {
                if versions[version.id] == nil || record.updatedAt >= old.updatedAt { versions[version.id] = version }
            }
            merged.versions = versions.values.sorted { $0.date < $1.date }
            studies[record.id] = merged
        }
        result.studies = studies.values.sorted { $0.updatedAt > $1.updatedAt }

        var deleted = remote.deletedKeys ?? [:]
        for (key, date) in deletedKeys ?? [:] { deleted[key] = max(date, deleted[key] ?? .distantPast) }
        func keep<T>(_ items: [T], key: (T) -> String, updated: (T) -> Date) -> [T] {
            items.filter { item in
                let itemKey = key(item)
                guard let deletedAt = deleted[itemKey] else { return true }
                guard deletedAt > updated(item) else { deleted.removeValue(forKey: itemKey); return true }
                return false
            }
        }
        result.annotations = keep(result.annotations, key: { "annotation:" + $0.id.uuidString }, updated: { $0.updatedAt })
        result.studies = keep(result.studies, key: { "study:" + $0.id.uuidString }, updated: { $0.updatedAt })
        result.deletedKeys = deleted
        result.updatedAt = Date()
        return result
    }

    func comparisonData() throws -> Data {
        var value = self
        value.updatedAt = Date(timeIntervalSinceReferenceDate: 0)
        value.courseKey = ""
        value.deletedKeys = deletedKeys ?? [:]
        value.annotations.sort { $0.id.uuidString < $1.id.uuidString }
        value.studies.sort { $0.id.uuidString < $1.id.uuidString }
        for index in value.studies.indices {
            value.studies[index].versions.sort { $0.id.uuidString < $1.id.uuidString }
        }
        return try PersonalDataSyncEncoding.data(value)
    }
}

public enum PersonalDataSyncEncoding {
    public static func data<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }
}

public enum PortableSyncDecoding {
    public static func payload(_ data: Data?) throws -> PortableSyncPayload {
        guard let data else { return PortableSyncPayload() }
        return try JSONDecoder().decode(PortableSyncPayload.self, from: data)
    }
}

public struct PersonalDataSyncConfiguration: Codable, Equatable, Sendable {
    public var bookmark: Data
    public var folderName: String
    public var identity: String
    public var automatic: Bool

    public init(bookmark: Data, folderName: String, identity: String, automatic: Bool = true) {
        self.bookmark = bookmark
        self.folderName = folderName
        self.identity = identity
        self.automatic = automatic
    }

    public static func identity(for url: URL) -> String {
        "icloud:" + StudySource.hash(url.standardizedFileURL.resolvingSymlinksInPath().path)
    }
}

public enum PortableICloudSyncStore {
    public static let directory = ".zhixu/devices"

    public static func deviceDirectory(in root: URL) -> URL {
        root.appendingPathComponent(directory, isDirectory: true)
    }

    /// Reads every device payload plus unresolved iCloud conflict versions so a
    /// conflicted file is merged instead of silently ignored.
    public static func readPayloads(in root: URL) throws -> [PortableSyncPayload] {
        let directory = deviceDirectory(in: root)
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var payloads: [PortableSyncPayload] = []
        for url in files {
            var coordinationError: NSError?
            var decodingError: Error?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { target in
                do { payloads.append(try PortableSyncDecoding.payload(Data(contentsOf: target))) }
                catch { decodingError = error }
            }
            if let decodingError { throw decodingError }
            for version in NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? [] {
                guard let data = try? Data(contentsOf: version.url),
                      let value = try? PortableSyncDecoding.payload(data) else { continue }
                payloads.append(value)
            }
        }
        return payloads
    }

    public static func write(_ payload: PortableSyncPayload, deviceID: String, in root: URL) throws {
        let directory = deviceDirectory(in: root)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(deviceID + ".json")
        let data = try PersonalDataSyncEncoding.data(payload)
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { target in
            do { try data.write(to: target, options: .atomic) }
            catch { writeError = error }
        }
        if let coordinationError { throw coordinationError }
        if let writeError { throw writeError }
        try? NSFileVersion.removeOtherVersionsOfItem(at: url)
    }
}

public struct PortableSyncBaselineStore {
    public let root: URL

    public init(root: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LearningReader/SyncBaselines")) {
        self.root = root
    }

    public func load(_ key: String) throws -> PortableSyncPayload? {
        let url = root.appendingPathComponent(key + ".json")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try PortableSyncDecoding.payload(Data(contentsOf: url))
    }

    public func save(_ payload: PortableSyncPayload, key: String) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(payload).write(to: root.appendingPathComponent(key + ".json"), options: .atomic)
    }
}
