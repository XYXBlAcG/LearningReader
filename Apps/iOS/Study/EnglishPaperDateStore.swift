import Foundation

final class EnglishPaperDateStore: @unchecked Sendable {
    static let shared = EnglishPaperDateStore(
        url: URL.applicationSupportDirectory.appendingPathComponent("LearningReader/English/paper-dates.json"))

    private let url: URL
    private let lock = NSLock()
    private var dates: [String: Date]

    init(url: URL) {
        self.url = url
        dates = (try? JSONDecoder().decode([String: Date].self, from: Data(contentsOf: url))) ?? [:]
    }

    func date(for id: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return dates[id]
    }

    func resolved(_ id: String, fallback: Date?) -> Date? {
        lock.lock()
        if let known = dates[id] { lock.unlock(); return known }
        lock.unlock()
        guard let fallback else { return nil }
        record(id, date: fallback)
        return fallback
    }

    func record(_ id: String, date: Date) {
        lock.lock()
        let known = dates[id]
        if let known, known <= date { lock.unlock(); return }
        dates[id] = date
        let snapshot = dates
        lock.unlock()
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(snapshot).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {}
    }
}
