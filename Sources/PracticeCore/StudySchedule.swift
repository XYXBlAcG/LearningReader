import Foundation

public struct StudySchedule: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case englishPractice, englishPaper, mathPractice, mathPaper

        public var id: Self { self }
        public var title: String {
            switch self {
            case .englishPractice: "英语练习"
            case .englishPaper: "英语试卷"
            case .mathPractice: "数学练习"
            case .mathPaper: "数学试卷"
            }
        }
        public var mathCountRange: ClosedRange<Int> { self == .mathPractice ? 1...10 : 3...10 }
        public var isEnglish: Bool { self == .englishPractice || self == .englishPaper }
    }

    public struct Occurrence: Equatable, Sendable {
        public let key: String
        public let date: Date
    }

    public var id: UUID
    public var courseID: String
    public var kind: Kind
    public var timeZoneID: String
    public var weekdays: Set<Int> = Set(1...7)
    public var hour = 20
    public var minute = 30
    public var enabled = true
    public var reminder = false
    public var activationDay: String? = nil
    public var scope = ""
    public var randomEnglishTheme: Bool?
    public var difficulty = "四级"
    public var count = 5
    public var englishCounts: [String: Int] = ["singleChoice": 4]
    public var englishOrganization: EnglishPaperOrganization?
    public var englishPersonalized: Bool?

    public init(courseID: String, kind: Kind, timeZoneID: String, id: UUID = UUID()) {
        self.courseID = courseID
        self.kind = kind
        self.timeZoneID = timeZoneID
        self.id = id
    }

    public var normalizedEnglishDifficulty: String {
        switch difficulty {
        case "适中": "四级"
        case "较难": "六级"
        default: difficulty
        }
    }

    public var isValid: Bool {
        let supported = Set(["singleChoice", "bankChoice", "textEntry", "translation", "writing", "readingResponse"])
        return !courseID.isEmpty && calendar != nil && (kind.isEnglish
            ? !englishCounts.isEmpty && englishCounts.allSatisfy { supported.contains($0.key) && (1...12).contains($0.value) }
                && englishCounts.values.reduce(0, +) <= 30
            : kind.mathCountRange.contains(count))
    }

    public func dayKey(_ date: Date) -> String? {
        calendar.map { key(date, calendar: $0) }
    }

    public func occurrence(at now: Date) -> Occurrence? {
        guard enabled, let calendar else { return nil }
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: calendar.startOfDay(for: now)),
                  weekdays.contains(calendar.component(.weekday, from: day)),
                  let date = time(on: day, calendar: calendar), date <= now else { continue }
            let dayKey = key(day, calendar: calendar)
            if let activationDay, dayKey < activationDay { return nil }
            return .init(key: dayKey, date: date)
        }
        return nil
    }

    public func nextDate(after now: Date) -> Date? {
        guard enabled, let calendar else { return nil }
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)),
                  weekdays.contains(calendar.component(.weekday, from: day)),
                  let date = time(on: day, calendar: calendar), date > now else { continue }
            return date
        }
        return nil
    }

    init(legacy: LegacyWeeklyPracticeTask) {
        self.init(courseID: legacy.courseID, kind: .mathPaper, timeZoneID: legacy.timeZoneID, id: legacy.id)
        weekdays = [legacy.schedule?.weekday ?? 1]
        hour = legacy.schedule?.hour ?? 0
        minute = legacy.schedule?.minute ?? 0
        enabled = legacy.enabled
        reminder = legacy.reminder == true
        count = legacy.count
        activationDay = legacy.firstWeek.flatMap { legacyDay($0) }
    }

    func legacyDay(_ week: String) -> String? {
        guard let calendar, let weekday = weekdays.first else { return nil }
        let fields = week.split(separator: "-").compactMap { Int($0) }
        guard fields.count == 3,
              let start = calendar.date(from: .init(year: fields[0], month: fields[1], day: fields[2])),
              let day = calendar.date(byAdding: .day, value: weekday - 1, to: start) else { return nil }
        return key(day, calendar: calendar)
    }

    private var calendar: Calendar? {
        guard let zone = TimeZone(identifier: timeZoneID), !weekdays.isEmpty,
              weekdays.isSubset(of: Set(1...7)), (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        var result = Calendar(identifier: .gregorian)
        result.timeZone = zone
        return result
    }

    private func time(on day: Date, calendar: Calendar) -> Date? {
        guard let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day,
                                       matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward),
              calendar.isDate(date, inSameDayAs: day) else { return nil }
        return date
    }

    private func key(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
