import Foundation
import SwiftUI

struct FocusSession: Codable, Identifiable, Equatable, Sendable {
    enum Mode: String, CaseIterable, Codable, Sendable {
        case timer, inApp

        var title: String {
            self == .inApp ? "在知序内学习" : "留在计时页"
        }
    }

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
    var selectedMode: Mode?
    var mode: Mode { selectedMode ?? .timer }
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
    @Published private(set) var latestResult: FocusSession?
    private var archive: Archive
    private let url: URL
    private var clock: Task<Void, Never>?

    private struct Archive: Codable {
        var version = 1
        var sessions: [FocusSession] = []
        var active: FocusSession?
        var checkpointAt: Date?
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
                let gap = max(0, min(now, archive.checkpointAt ?? running).timeIntervalSince(running))
                session.activeSeconds = min(session.plannedSeconds, session.activeSeconds + Int(gap))
                if session.activeSeconds < session.plannedSeconds { session.interruptions += 1 }
                session.runningSince = nil
            }
            archive.active = session
            archive.checkpointAt = nil
            active = session
            if session.activeSeconds >= session.plannedSeconds {
                finish(completed: true, now: now)
            } else {
                save()
            }
        }
    }

    @discardableResult
    func start(kind: FocusSession.Kind = .free, title: String, plannedMinutes: Int,
               mode: FocusSession.Mode = .timer, now: Date = Date()) -> Bool {
        guard active == nil else { return false }
        let planned = max(60, plannedMinutes * 60)
        let session = FocusSession(kind: kind, title: title, plannedSeconds: planned, startedAt: now,
                                   runningSince: now, selectedMode: mode)
        latestResult = nil
        update(session)
        return true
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
        archive.checkpointAt = nil
        clock?.cancel()
        clock = nil
        sessions = archive.sessions
        active = nil
        latestResult = session
        save()
    }

    func finishIfDue(now: Date = Date()) {
        guard let session = active, elapsed(now: now) >= session.plannedSeconds else { return }
        finish(completed: true, now: now)
    }

    func enterBackground(now: Date = Date()) {
        finishIfDue(now: now)
        recordInterruption(now: now)
    }

    func checkpoint(now: Date = Date()) {
        guard let running = active?.runningSince, now >= running else { return }
        archive.checkpointAt = now
        save()
    }

    private func runClock() async {
        finishIfDue()
        guard let initial = active, let running = initial.runningSince else { return }
        while !Task.isCancelled, active?.id == initial.id, active?.runningSince == running {
            let remaining = max(0, initial.plannedSeconds - elapsed())
            if remaining == 0 {
                finishIfDue()
                return
            }
            do { try await Task.sleep(for: .seconds(min(15, remaining))) }
            catch { return }
            guard !Task.isCancelled, active?.id == initial.id, active?.runningSince == running else { return }
            finishIfDue()
            checkpoint()
        }
    }

    func dismissResult() { latestResult = nil }

    func discardActive() {
        archive.active = nil
        archive.checkpointAt = nil
        clock?.cancel()
        clock = nil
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
        archive.checkpointAt = session.runningSince
        active = session
        save()
        clock?.cancel()
        clock = session.runningSince == nil ? nil : Task { [weak self] in await self?.runClock() }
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
