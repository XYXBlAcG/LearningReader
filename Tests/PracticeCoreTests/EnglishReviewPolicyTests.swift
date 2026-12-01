import XCTest
@testable import PracticeCore

final class EnglishReviewPolicyTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    private func day(_ offset: Int) -> Date {
        let today = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        return calendar.date(byAdding: .day, value: offset, to: today)!
    }

    private func noon(_ offset: Int, minutes: Int = 720) -> Date {
        day(offset).addingTimeInterval(TimeInterval(minutes * 60))
    }

    func testStreakCountsConsecutiveDaysEndingToday() {
        let days: Set<Date> = [day(-2), day(-1), day(0)]
        XCTAssertEqual(EnglishReviewPolicy.dailyStreak(studyDays: days, now: noon(0), calendar: calendar), 3)
    }

    func testStreakKeepsYesterdayRunUntilTodayEnds() {
        let days: Set<Date> = [day(-3), day(-2), day(-1)]
        XCTAssertEqual(EnglishReviewPolicy.dailyStreak(studyDays: days, now: noon(0), calendar: calendar), 3)
        XCTAssertEqual(EnglishReviewPolicy.dailyStreak(studyDays: days, now: noon(0, minutes: 30), calendar: calendar), 3)
    }

    func testStreakBreaksAfterFullDayWithoutStudy() {
        let days: Set<Date> = [day(-3), day(-2)]
        XCTAssertEqual(EnglishReviewPolicy.dailyStreak(studyDays: days, now: noon(0), calendar: calendar), 0)
    }

    func testStreakIgnoresFutureDays() {
        let days: Set<Date> = [day(-1), day(1), day(2)]
        XCTAssertEqual(EnglishReviewPolicy.dailyStreak(studyDays: days, now: noon(0), calendar: calendar), 1)
    }

    func testStreakIsZeroWithoutStudyDays() {
        XCTAssertEqual(EnglishReviewPolicy.dailyStreak(studyDays: [], now: noon(0), calendar: calendar), 0)
    }

    func testVocabularyConfidenceUsesRecallWording() {
        XCTAssertEqual(ReviewConfidence.forgotten.title(for: .english), "不认识")
        XCTAssertEqual(ReviewConfidence.uncertain.title(for: .english), "模糊")
        XCTAssertEqual(ReviewConfidence.remembered.title(for: .english), "认识")
        XCTAssertEqual(ReviewConfidence.forgotten.title(for: .general), "不会")
        XCTAssertEqual(ReviewConfidence.remembered.title(for: .general), "掌握")
        XCTAssertEqual(ReviewConfidence.uncertain.title(for: .general), "模糊")
    }
}
