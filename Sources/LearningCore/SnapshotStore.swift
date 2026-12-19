import Foundation
import CryptoKit
import ZIPFoundation

public struct CourseSnapshot: Identifiable, Sendable {
    public let revision: String
    public let root: URL
    public let course: IndexedCourse
    public let derived: URL
    public var id: String { root.path + ":" + revision }

    public func documentURL(path: String) throws -> URL {
        guard CoursePath.valid(path), course.documents.contains(where: { $0.path == path }) else { throw ReaderError.invalidPath }
        return try CoursePath.file(path, in: course.root)
    }

    public func resource(path: String) throws -> URL {
        guard let decoded = path.removingPercentEncoding else { throw ReaderError.invalidPath }
        let relative = decoded.hasPrefix("/") ? String(decoded.dropFirst()) : decoded
        guard CoursePath.valid(relative) else { throw ReaderError.invalidPath }
        if relative == "reader/config.js" { return try CoursePath.file("config.js", in: derived) }
        if relative == "reader/document-paths.json" { return try CoursePath.file("document-paths.json", in: derived) }
        if relative.hasPrefix("reader/") { return try CoursePath.file(String(relative.dropFirst(7)), in: ReaderAssets.reader) }
        if ["content/index.json", "content/graph.json", "content/search-index.json", "content/glossary.json", "content/vocabulary.json"].contains(relative) { return try CoursePath.file(String(relative.dropFirst(8)), in: derived) }
        for kind in [DocumentKind.note, .exercise] {
            let prefix = "content/" + kind.rawValue + "/"
            if relative.hasPrefix(prefix) {
                let file = String(relative.dropFirst(prefix.count))
                guard course.documents.contains(where: { $0.kind == kind && $0.path == file }) else { throw ReaderError.invalidPath }
                return try CoursePath.file(file, in: course.root)
            }
        }
        if relative.hasPrefix("media/") {
            let file = String(relative.dropFirst(6))
            guard course.media.contains(file) else { throw ReaderError.invalidPath }
            return try CoursePath.file(file, in: course.root)
        }
        throw ReaderError.invalidPath
    }
}

public final class SnapshotStore: @unchecked Sendable {
    private static let installationLock = NSLock()
    private static let cacheFile = "IndexCache.plist"
    private static let localCacheFile = "IndexCache-local.plist"
    private static let derivedFiles = ["index.json", "graph.json", "search-index.json", "checkpoints.json", "glossary.json", "vocabulary.json", "document-paths.json", "config.js"]
    private static let legacyDerivedFiles = ["index.json", "graph.json", "search-index.json", "checkpoints.json", "glossary.json", "document-paths.json", "config.js"]
    public let directory: URL
    public init(directory: URL) { self.directory = directory }

    public func current() throws -> CourseSnapshot? {
        let pointer = directory.appendingPathComponent("current.json")
        guard FileManager.default.fileExists(atPath: pointer.path) else { return nil }
        let record = try JSONDecoder().decode(SnapshotRecord.self, from: Data(contentsOf: pointer))
        guard Self.validRevision(record.revision) else { throw ReaderError.invalidSnapshot }
        let root = directory.appendingPathComponent("versions/" + record.revision)
        let repository = root.appendingPathComponent("Repository")
        let derived = root.appendingPathComponent("Derived")
        let cacheURL = root.appendingPathComponent(Self.cacheFile)
        let course: IndexedCourse
        var rebuilt = false
        if let cache = try? Self.readCache(cacheURL), cache.revision == record.revision, cache.configuration == record.configuration, cache.course.indices["vocabulary.json"] != nil {
            course = Self.rebase(cache.course, root: repository)
        } else {
            course = try CourseIndexer.build(root: repository, configuration: record.configuration)
            rebuilt = true
            try Self.writeCache(CourseIndexCache(revision: record.revision, configuration: record.configuration, fingerprint: nil, course: course), to: cacheURL)
        }
        try Self.ensureDerived(course: course, to: derived, force: rebuilt)
        return CourseSnapshot(revision: record.revision, root: root, course: course, derived: derived)
    }

    public func install(archive: URL, revision: String, configuration: ImportConfiguration) throws -> CourseSnapshot {
        Self.installationLock.lock()
        defer { Self.installationLock.unlock() }
        try Task.checkCancellation()
        guard Self.validRevision(revision) else { throw ReaderError.invalidSnapshot }
        let zip = try Archive(url: archive, accessMode: .read)
        var roots = Set<String>(), names = Set<String>(), total: UInt64 = 0
        for entry in zip {
            let path = entry.type == .directory ? String(entry.path.dropLast()) : entry.path
            guard CoursePath.valid(path), entry.type != .symlink, names.insert(entry.path).inserted, names.count <= 50_000 else { throw ReaderError.invalidSnapshot }
            roots.insert(String(path.split(separator: "/")[0]))
            total += UInt64(entry.uncompressedSize)
            guard total <= 512 * 1024 * 1024 else { throw ReaderError.course("解压后课程超过 512 MB，请选择较小的课程仓库。") }
        }
        guard roots.count == 1, let rootName = roots.first else { throw ReaderError.invalidSnapshot }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let staging = directory.appendingPathComponent("staging-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: staging) }
        try FileManager.default.unzipItem(at: archive, to: staging)
        let repository = staging.appendingPathComponent(rootName)
        let course = try CourseIndexer.build(root: repository, configuration: configuration)
        let derived = staging.appendingPathComponent("Derived")
        try Self.writeDerived(course: course, to: derived)
        let versions = directory.appendingPathComponent("versions")
        try FileManager.default.createDirectory(at: versions, withIntermediateDirectories: true)
        let destination = versions.appendingPathComponent(revision)
        let previous = try current()?.revision
        if !FileManager.default.fileExists(atPath: destination.path) {
            let prepared = staging.appendingPathComponent("prepared")
            try FileManager.default.createDirectory(at: prepared, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: repository, to: prepared.appendingPathComponent("Repository"))
            try FileManager.default.moveItem(at: derived, to: prepared.appendingPathComponent("Derived"))
            try FileManager.default.moveItem(at: prepared, to: destination)
        }
        let record = SnapshotRecord(revision: revision, configuration: configuration)
        try Task.checkCancellation()
        try Self.writeCache(CourseIndexCache(revision: revision, configuration: configuration, fingerprint: nil, course: course), to: destination.appendingPathComponent(Self.cacheFile))
        try JSONEncoder().encode(record).write(to: directory.appendingPathComponent("current.json"), options: .atomic)
        let keep = Set([revision, previous].compactMap { $0 })
        for cached in try FileManager.default.contentsOfDirectory(at: versions, includingPropertiesForKeys: nil) where Self.validRevision(cached.lastPathComponent) && !keep.contains(cached.lastPathComponent) {
            try? FileManager.default.removeItem(at: cached)
        }
        guard let installed = try current() else { throw ReaderError.invalidSnapshot }
        return installed
    }

    public func openLocal(root: URL, configuration: ImportConfiguration) throws -> CourseSnapshot {
        Self.installationLock.lock()
        defer { Self.installationLock.unlock() }
        try Task.checkCancellation()
        let fingerprint = try Self.sourceFingerprint(root: root, configuration: configuration)
        let cacheURL = directory.appendingPathComponent(Self.localCacheFile)
        let course: IndexedCourse
        var rebuilt = false
        if let cache = try? Self.readCache(cacheURL), cache.fingerprint == fingerprint, cache.course.indices["vocabulary.json"] != nil {
            course = Self.rebase(cache.course, root: root)
        } else {
            course = try CourseIndexer.build(root: root, configuration: configuration)
            rebuilt = true
            try Self.writeCache(CourseIndexCache(revision: "", configuration: configuration, fingerprint: fingerprint, course: course), to: cacheURL)
        }
        try Task.checkCancellation()
        let derived = directory.appendingPathComponent("local-derived")
        try Self.ensureDerived(course: course, to: derived, force: rebuilt)
        return .init(revision: fingerprint, root: root, course: course, derived: derived)
    }

    public func cachedLocal(root: URL, configuration: ImportConfiguration) -> CourseSnapshot? {
        let derived = directory.appendingPathComponent("local-derived")
        guard let cache = try? Self.readCache(directory.appendingPathComponent(Self.localCacheFile)),
              cache.configuration == configuration,
              let fingerprint = cache.fingerprint,
              Self.legacyDerivedFiles.allSatisfy({ FileManager.default.fileExists(atPath: derived.appendingPathComponent($0).path) })
        else { return nil }
        var course = Self.rebase(cache.course, root: root)
        let legacy = course.indices["vocabulary.json"] == nil
        let empty = CourseVocabulary.emptyData()
        if course.indices["vocabulary.json"] == nil {
            var indices = course.indices
            indices["vocabulary.json"] = empty
            course = IndexedCourse(manifest: course.manifest, root: course.root, documents: course.documents, indices: indices, unresolved: course.unresolved, media: course.media, redirects: course.redirects)
        }
        let vocabularyURL = derived.appendingPathComponent("vocabulary.json")
        if !FileManager.default.fileExists(atPath: vocabularyURL.path) {
            try? FileManager.default.createDirectory(at: derived, withIntermediateDirectories: true)
            try? (course.indices["vocabulary.json"] ?? empty).write(to: vocabularyURL, options: .atomic)
        }
        return .init(revision: legacy ? fingerprint + ":legacy-vocabulary" : fingerprint, root: root, course: course, derived: derived)
    }

    private struct CourseIndexCache: Codable {
        let revision: String
        let configuration: ImportConfiguration
        let fingerprint: String?
        let course: IndexedCourse
    }

    private static func readCache(_ url: URL) throws -> CourseIndexCache {
        let data = try Data(contentsOf: url)
        return try PropertyListDecoder().decode(CourseIndexCache.self, from: data)
    }

    private static func writeCache(_ cache: CourseIndexCache, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(cache).write(to: url, options: .atomic)
    }

    private static func sourceFingerprint(root: URL, configuration: ImportConfiguration) throws -> String {
        let canonical = root.standardizedFileURL.resolvingSymlinksInPath()
        let prefix = canonical.path + "/"
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(at: canonical, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { throw ReaderError.missingContent }
        var hasher = SHA256()
        hasher.update(data: Data(configuration.root.utf8))
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: keys)
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(prefix) else { continue }
            let relative = String(path.dropFirst(prefix.count))
            if values.isSymbolicLink == true || CourseIndexer.ignoredDirectories.contains(url.lastPathComponent) || configuration.excluding.contains(where: { relative == $0 || relative.hasPrefix($0 + "/") }) {
                if values.isDirectory == true { enumerator.skipDescendants() }
                continue
            }
            guard values.isRegularFile == true else { continue }
            let size = values.fileSize ?? 0
            let modified = values.contentModificationDate?.timeIntervalSince1970 ?? 0
            hasher.update(data: Data((relative + "\u{0}" + String(size) + "\u{0}" + String(modified) + "\n").utf8))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func rebase(_ course: IndexedCourse, root: URL) -> IndexedCourse {
        IndexedCourse(manifest: course.manifest, root: root, documents: course.documents, indices: course.indices, unresolved: course.unresolved, media: course.media, redirects: course.redirects)
    }

    private static func ensureDerived(course: IndexedCourse, to directory: URL, force: Bool) throws {
        if !force && derivedFiles.allSatisfy({ FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }) { return }
        try writeDerived(course: course, to: directory)
    }

    private static func validRevision(_ value: String) -> Bool { value.range(of: "^[0-9a-f]{40}$", options: .regularExpression) != nil }

    private static func writeDerived(course: IndexedCourse, to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, data) in course.indices { try data.write(to: directory.appendingPathComponent(name), options: .atomic) }
        try course.redirects.write(to: directory.appendingPathComponent("document-paths.json"), options: .atomic)
        let config: [String: Any] = ["title": course.manifest.title, "entry": course.manifest.entry, "sections": course.manifest.sections.map { ["kind": $0.kind.rawValue, "path": $0.path, "title": $0.title] }]
        let json = try JSONSerialization.data(withJSONObject: config, options: [.sortedKeys])
        let script = "window.READER_DATA_MODE='static';window.COURSE=" + String(decoding: json, as: UTF8.self) + ";"
        try Data(script.utf8).write(to: directory.appendingPathComponent("config.js"), options: .atomic)
    }
}

private struct SnapshotRecord: Codable {
    let revision: String
    let configuration: ImportConfiguration
}

public struct CourseLibrary: Codable, Sendable {
    public var sources: [CourseSource] = []
    public var selectedID: String?
    public init() {}
    public static func read(at url: URL) throws -> Self {
        guard FileManager.default.fileExists(atPath: url.path) else { return .init() }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
    public func save(at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}
