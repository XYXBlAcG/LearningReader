import CryptoKit
import Foundation
import LearningCore

struct EnglishAudioAsset: Equatable, Sendable {
    let url: URL
    let sha256: String
    let bytes: Int
}

/// Device-local audio files. Papers only reference clips; a clip is resolved from
/// this overlay first, then from a course-relative path when a course root is available.
final class EnglishAudioLibrary: @unchecked Sendable {
    static let shared = EnglishAudioLibrary(directory: URL.applicationSupportDirectory
        .appendingPathComponent("LearningReader/EnglishAudio", isDirectory: true))

    static let extensions: Set<String> = ["mp3", "m4a", "aac", "wav", "caf", "aiff", "aif"]
    static let maximumBytes = 64 * 1024 * 1024

    let directory: URL
    private let fileManager: FileManager

    init(directory: URL, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
    }

    func resolve(_ clip: EnglishPaper.AudioClip, paperID: String, courseRoot: URL?) -> URL? {
        if let local = localURL(paperID: paperID, clipID: clip.id) { return local }
        guard let path = clip.path, let courseRoot,
              let url = try? CoursePath.file(path, in: courseRoot),
              fileManager.fileExists(atPath: url.path) else { return nil }
        return url
    }

    func localURL(paperID: String, clipID: String) -> URL? {
        guard let folder = folder(paperID: paperID),
              let files = try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return nil
        }
        let token = Self.token(for: clipID)
        return files.first {
            $0.deletingPathExtension().lastPathComponent == token && Self.extensions.contains($0.pathExtension.lowercased())
        }
    }

    func localAudioURL(paperID: String) -> URL? {
        guard let folder = folder(paperID: paperID),
              let files = try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return nil
        }
        return files
            .filter { Self.extensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .first
    }

    /// Links an already imported recording into another paper's folder so papers that
    /// share one listening track do not store duplicate audio files.
    func shareAudio(from source: URL, paperID: String, clipID: String) throws -> EnglishAudioAsset {
        guard Self.component(paperID), Self.component(clipID) else { throw ReaderError.invalidPath }
        let extensionName = source.pathExtension.lowercased()
        guard Self.extensions.contains(extensionName) else {
            throw ReaderError.course("请选择 MP3、M4A、AAC、WAV、CAF 或 AIFF 音频。")
        }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size > 0, size <= Self.maximumBytes else {
            throw ReaderError.course("音频不可读取，或超过 64 MB。")
        }
        let folder = directory.appendingPathComponent(paperID, isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(Self.token(for: clipID) + "." + extensionName)
        if source.standardizedFileURL == destination.standardizedFileURL {
            return EnglishAudioAsset(url: destination, sha256: "", bytes: size)
        }
        for file in (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            if file.deletingPathExtension().lastPathComponent == Self.token(for: clipID) {
                try? fileManager.removeItem(at: file)
            }
        }
        do {
            try fileManager.linkItem(at: source, to: destination)
            try? Self.excludeFromBackup(destination)
        } catch {
            return try importAudio(from: source, paperID: paperID, clipID: clipID)
        }
        return EnglishAudioAsset(url: destination, sha256: "", bytes: size)
    }

    func importAudio(from source: URL, paperID: String, clipID: String) throws -> EnglishAudioAsset {
        guard Self.component(paperID), Self.component(clipID) else { throw ReaderError.invalidPath }
        let extensionName = source.pathExtension.lowercased()
        guard Self.extensions.contains(extensionName) else {
            throw ReaderError.course("请选择 MP3、M4A、AAC、WAV、CAF 或 AIFF 音频。")
        }
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size > 0, size <= Self.maximumBytes else {
            throw ReaderError.course("音频不可读取，或超过 64 MB。")
        }
        let data = try Data(contentsOf: source, options: .mappedIfSafe)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let folder = directory.appendingPathComponent(paperID, isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(Self.token(for: clipID) + "." + extensionName)
        for file in (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            if file.deletingPathExtension().lastPathComponent == Self.token(for: clipID) {
                try? fileManager.removeItem(at: file)
            }
        }
        try data.write(to: destination, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        try? Self.excludeFromBackup(destination)
        return EnglishAudioAsset(url: destination, sha256: digest, bytes: data.count)
    }

    func removeAudio(paperID: String, clipID: String) {
        guard let url = localURL(paperID: paperID, clipID: clipID) else { return }
        try? fileManager.removeItem(at: url)
    }

    func cleanup(validPaperIDs: Set<String>) {
        guard let folders = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
        for folder in folders where !validPaperIDs.contains(folder.lastPathComponent) {
            try? fileManager.removeItem(at: folder)
        }
    }

    func storageBytes() -> Int {
        guard let files = try? fileManager.subpathsOfDirectory(atPath: directory.path) else { return 0 }
        return files.reduce(0) { total, path in
            let url = directory.appendingPathComponent(path)
            return total + ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    private func folder(paperID: String) -> URL? {
        guard Self.component(paperID) else { return nil }
        let url = directory.appendingPathComponent(paperID, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        return url
    }

    private static func component(_ value: String) -> Bool {
        !value.isEmpty && !value.contains("/") && !value.contains("\\") && value != "." && value != ".."
    }

    private static func token(for clipID: String) -> String {
        SHA256.hash(data: Data(clipID.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func excludeFromBackup(_ url: URL) throws {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = url
        try mutable.setResourceValues(values)
    }
}
