import Foundation
import AICore
import LearningCore

/// iCloud Drive folder transport for personal data.
///
/// Each device writes only `.zhixu/devices/<deviceID>.json`; every device reads
/// all files and merges them with `SyncPayload.merged`. This avoids the
/// read-modify-write race a single shared file would have without git's CAS.
struct ICloudSyncConfiguration: Codable, Equatable {
    var bookmark: Data
    var folderName: String
    var identity: String
    var automatic: Bool

    init(bookmark: Data, folderName: String, identity: String, automatic: Bool = true) {
        self.bookmark = bookmark
        self.folderName = folderName
        self.identity = identity
        self.automatic = automatic
    }

    static func identity(for url: URL) -> String {
        "icloud:" + StudySource.hash(url.standardizedFileURL.resolvingSymlinksInPath().path)
    }
}

enum ICloudSyncStore {
    static let directory = ".zhixu/devices"

    static func deviceID(defaults: UserDefaults = .standard) -> String {
        if let value = defaults.string(forKey: "personalSyncDeviceID"), !value.isEmpty { return value }
        let value = UUID().uuidString.lowercased()
        defaults.set(value, forKey: "personalSyncDeviceID")
        return value
    }

    static func deviceDirectory(in root: URL) -> URL {
        root.appendingPathComponent(directory, isDirectory: true)
    }

    /// Returns every readable device payload plus any unresolved conflict
    /// versions, so a conflicted iCloud file is merged instead of ignored.
    static func readPayloads(in root: URL) throws -> [SyncPayload] {
        let directory = deviceDirectory(in: root)
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var payloads: [SyncPayload] = []
        for url in files {
            var coordinationError: NSError?
            var decodingError: Error?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { target in
                do { payloads.append(try SyncDecoding.payload(Data(contentsOf: target))) }
                catch { decodingError = error }
            }
            if let decodingError { throw decodingError }
            for version in NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? [] {
                guard let data = try? Data(contentsOf: version.url),
                      let value = try? SyncDecoding.payload(data) else { continue }
                payloads.append(value)
            }
        }
        return payloads
    }

    static func write(_ payload: SyncPayload, deviceID: String, in root: URL) throws {
        let directory = deviceDirectory(in: root)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(deviceID + ".json")
        let data = try PersonalSyncEncoding.data(payload)
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { target in
            do { try data.write(to: target, options: .atomic) }
            catch { writeError = error }
        }
        if let coordinationError { throw coordinationError }
        if let writeError { throw writeError }
        try? NSFileVersion.removeOtherVersionsOfItem(at: url)    }
}
