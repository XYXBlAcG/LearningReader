import Foundation

public enum CourseBookmark {
    public static func make(for url: URL) throws -> Data {
        #if os(iOS)
        try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        #else
        try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        #endif
    }

    public static func resolve(_ data: Data) throws -> (url: URL, isStale: Bool) {
        var stale = false
        #if os(iOS)
        let url = try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
        #else
        let url = try URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale)
        #endif
        return (url, stale)
    }
}

public enum CourseLocalAccess {
    public static func ensureAvailable(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        guard values.isUbiquitousItem == true else { return }
        if values.ubiquitousItemDownloadingStatus != .current && values.ubiquitousItemDownloadingStatus != .downloaded {
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            throw ReaderError.course("iCloud 文件正在下载，请稍后点击刷新。")
        }
    }
}
