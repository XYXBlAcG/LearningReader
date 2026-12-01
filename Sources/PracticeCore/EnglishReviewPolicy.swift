import Foundation

public enum PracticeSubject: String, Sendable { case general, english }

public struct EnglishReviewSettings: Codable, Equatable, Sendable {
    public var dueLimit = 30
    public var newLimit = 8
    public init() {}
}

public enum EnglishReviewPolicy {
    public static let passesPerSession = 3

    public static func nextDay(after date: Date, calendar: Calendar = .current) -> Date {
        calendar.dateInterval(of: .day, for: date)?.end ?? date.addingTimeInterval(86_400)
    }

    public static func eligibleDate(for item: PracticeItem, calendar: Calendar = .current) -> Date {
        guard item.subject == .english, let last = item.reviews.last else { return item.card.due }
        return max(item.card.due, nextDay(after: last.date, calendar: calendar))
    }

    public static func studiedOnDay(_ item: PracticeItem, now: Date, calendar: Calendar = .current) -> Bool {
        item.reviews.last.map { calendar.isDate($0.date, inSameDayAs: now) } ?? false
    }

    public static func studyDays(items: [PracticeItem], calendar: Calendar = .current) -> Set<Date> {
        Set(items.flatMap { $0.reviews.map { calendar.startOfDay(for: $0.date) } })
    }

    public static func dailyStreak(items: [PracticeItem], now: Date, calendar: Calendar = .current) -> Int {
        dailyStreak(studyDays: studyDays(items: items, calendar: calendar), now: now, calendar: calendar)
    }

    static func dailyStreak(studyDays: Set<Date>, now: Date, calendar: Calendar = .current) -> Int {
        let today = calendar.startOfDay(for: now)
        let days = Set(studyDays.map { calendar.startOfDay(for: $0) })
        var cursor: Date
        if days.contains(today) {
            cursor = today
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), days.contains(yesterday) {
            cursor = yesterday
        } else {
            return 0
        }
        var streak = 0
        while days.contains(cursor) {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return streak
    }
}

public extension PracticeItem {
    var subject: PracticeSubject { kind == "vocabulary" ? .english : .general }
}

public enum PracticeReviewError: LocalizedError {
    case alreadyStudiedToday, notDue
    public var errorDescription: String? {
        switch self {
        case .alreadyStudiedToday: "这个词条今天已经完成，最早明天再复习。"
        case .notDue: "这个词条还未到复习时间。"
        }
    }
}
