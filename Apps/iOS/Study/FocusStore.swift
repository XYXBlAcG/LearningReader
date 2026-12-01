import Foundation
import SwiftUI

struct FocusSession: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case reading, review, random, free
        var title: String {
            switch self {
            case .reading: "阅读"
            case .review: "复习"
            case .random: "探索"
            case .free: "自由专注"
            }
        }
    }

    var id = UUID()
    var kind: Kind
    var title: String
    var plannedSeconds: Int
    var startedAt: Date
    var endedAt: Date?
    var activeSeconds = 0
    var interruptions = 0
    var completed = false
    var runningSince: Date?
}

struct FocusSummary: Equatable, Sendable {
    let todayMinutes: Int
    let weekMinutes: Int
    let streakDays: Int
    let hasActive: Bool

    var subtitle: String {
        if hasActive { return "专注进行中，回到专注页继续" }
        if weekMinutes <= 0 { return "25 分钟沉浸学习，减少切换" }
        return "本周 \(weekMinutes) 分钟 · 连续 \(streakDays) 天"
    }
}

@MainActor
final class FocusStore: ObservableObject {
    @Published private(set) var active: FocusSession?
    @Published private(set) var sessions: [FocusSession] = []
    @Published private(set) var issue: String?
    private var archive: Archive
    private let url: URL

    private struct Archive: Codable {
        var version = 1
        var sessions: [FocusSession] = []
        var active: FocusSession?
    }

    init(root: URL = URL.applicationSupportDirectory.appendingPathComponent("LearningReader/Focus"), now: Date = Date()) {
        url = root.appendingPathComponent("sessions.json")
        if let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder().decode(Archive.self, from: data), saved.version == 1 {
            archive = saved
        } else {
            archive = Archive()
        }
        sessions = archive.sessions
        if var session = archive.active {
            if let running = session.runningSince {
                let gap = max(0, now.timeIntervalSince(running))
                session.activeSeconds = min(session.plannedSeconds, session.activeSeconds + Int(gap))
                session.interruptions += gap > 30 ? 1 : 0
                session.runningSince = nil
            }
            archive.active = session
            active = session
            save()
        }
    }

    func start(kind: FocusSession.Kind = .free, title: String, plannedMinutes: Int, now: Date = Date()) {
        let planned = max(60, plannedMinutes * 60)
        let session = FocusSession(kind: kind, title: title, plannedSeconds: planned, startedAt: now, runningSince: now)
        archive.active = session
        active = session
        save()
    }

    func elapsed(now: Date = Date()) -> Int {
        guard let session = active else { return 0 }
        var value = session.activeSeconds
        if let running = session.runningSince {
            value += max(0, Int(now.timeIntervalSince(running)))
        }
        return min(max(0, value), session.plannedSeconds)
    }

    func pause(now: Date = Date()) {
        guard var session = active, session.runningSince != nil else { return }
        session.activeSeconds = elapsed(now: now)
        session.runningSince = nil
        update(session)
    }

    func resume(now: Date = Date()) {
        guard var session = active, session.runningSince == nil, session.endedAt == nil else { return }
        session.runningSince = now
        update(session)
    }

    func recordInterruption(now: Date = Date()) {
        guard var session = active, session.runningSince != nil else { return }
        session.activeSeconds = elapsed(now: now)
        session.runningSince = nil
        session.interruptions += 1
        update(session)
    }

    func finish(completed: Bool? = nil, now: Date = Date()) {
        guard var session = active else { return }
        let actual = elapsed(now: now)
        session.activeSeconds = actual
        session.runningSince = nil
        session.endedAt = now
        session.completed = completed ?? (actual >= session.plannedSeconds)
        archive.sessions.append(session)
        archive.active = nil
        sessions = archive.sessions
        active = nil
        save()
    }

    func discardActive() {
        archive.active = nil
        active = nil
        save()
    }

    func summary(now: Date = Date(), calendar: Calendar = .current) -> FocusSummary {
        let finished = sessions.filter { $0.endedAt != nil }
        let today = calendar.startOfDay(for: now)
        let week = calendar.dateInterval(of: .weekOfYear, for: now)
        let todaySeconds = finished.filter { session in
            guard let end = session.endedAt else { return false }
            return calendar.isDate(end, inSameDayAs: today)
        }.reduce(0) { $0 + $1.activeSeconds }
        let weekSeconds = finished.filter { session in
            guard let end = session.endedAt else { return false }
            return week.map { $0.contains(end) } ?? false
        }.reduce(0) { $0 + $1.activeSeconds }
        return FocusSummary(todayMinutes: todaySeconds / 60, weekMinutes: weekSeconds / 60,
                            streakDays: streak(now: now, calendar: calendar), hasActive: active != nil)
    }

    private func streak(now: Date, calendar: Calendar) -> Int {
        let days = Set(sessions.compactMap { session -> Date? in
            guard let end = session.endedAt, session.activeSeconds >= 60 else { return nil }
            return calendar.startOfDay(for: end)
        })
        guard !days.isEmpty else { return 0 }
        let today = calendar.startOfDay(for: now)
        var cursor = days.contains(today)
            ? today
            : calendar.date(byAdding: .day, value: -1, to: today).flatMap { days.contains($0) ? $0 : nil }
        var count = 0
        while let day = cursor, days.contains(day) {
            count += 1
            cursor = calendar.date(byAdding: .day, value: -1, to: day)
        }
        return count
    }

    private func update(_ session: FocusSession) {
        archive.active = session
        active = session
        save()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(archive).write(to: url, options: .atomic)
            issue = nil
        } catch {
            issue = "专注记录保存失败：" + error.localizedDescription
        }
    }
}
