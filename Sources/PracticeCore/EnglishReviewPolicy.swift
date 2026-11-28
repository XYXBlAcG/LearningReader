import Foundation

public enum PracticeSubject: String, Sendable { case general, english }

public struct EnglishReviewSettings: Codable, Equatable, Sendable {
    public var dueLimit = 30
    public var newLimit = 8
    public init() {}
}

public enum EnglishReviewPolicy {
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
