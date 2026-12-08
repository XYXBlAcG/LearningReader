import SwiftUI
import LearningCore
import PracticeCore

struct HomeReviewSummary: Sendable {
    static let empty = Self(items: [], now: .distantPast)
    let due: [PracticeItem]
    let englishDue: Int
    let reviewedToday: Int
    let wordsToday: Int

    init(items: [PracticeItem], now: Date) {
        let day = Calendar.current.dateInterval(of: .day, for: now) ?? DateInterval(start: now, duration: 86_400)
        due = items.filter { !$0.isRemoved && $0.subject == .general && $0.scheduled && $0.card.due < day.end }.sorted { $0.card.due < $1.card.due }
        englishDue = items.filter { !$0.isRemoved && $0.subject == .english && $0.scheduled && !$0.reviews.isEmpty && EnglishReviewPolicy.eligibleDate(for: $0) <= now }.count
        reviewedToday = items.reduce(0) { total, item in
            total + item.reviews.count { day.contains($0.date) }
        }
        wordsToday = items.count { item in
            item.subject == .english && item.reviews.count == 1 && item.reviews.first.map { day.contains($0.date) } == true
        }
    }
}

struct HomeReadingSummary: Sendable {
    static let empty = Self(archive: .init(), courseID: nil, now: .distantPast)
    let latest: LearningLocation?
    let chapters: [ChapterReview]

    init(archive: LearningArchive, courseID: String?, now: Date) {
        let day = Calendar.current.dateInterval(of: .day, for: now) ?? DateInterval(start: now, duration: 86_400)
        latest = archive.events.lazy.filter {
            $0.kind == .opened && (courseID == nil || $0.source.courseID == courseID)
        }.max { $0.date < $1.date }?.source
        chapters = archive.chapters.filter { $0.due < day.end }.sorted { $0.due < $1.due }
    }
}

@MainActor
struct HomeDashboard {
    let review: HomeReviewSummary
    let reading: HomeReadingSummary
    let currentDocumentTitle: String?
    let currentDocumentCourse: String?
    let recentLocation: LearningLocation?
    let hasCourse: Bool
    let sessionCurrent: UUID?
    var due: [PracticeItem] { review.due }
    var chapters: [ChapterReview] { reading.chapters }

    init(review: HomeReviewSummary, reading: HomeReadingSummary, sessionCurrent: UUID?, model: ReaderModel, reader: ReaderController) {
        self.review = review
        self.reading = reading
        self.sessionCurrent = sessionCurrent
        let course = model.selected
        hasCourse = course != nil
        recentLocation = reading.latest.flatMap { course == nil || $0.courseID == course?.id ? $0 : nil }
        if let state = reader.state, state.hasDocument, reader.loadedSourceID == course?.id {
            currentDocumentTitle = state.title
            currentDocumentCourse = course?.title
        } else if let latest = recentLocation {
            currentDocumentTitle = latest.title
            currentDocumentCourse = "继续阅读"
        } else {
            currentDocumentTitle = course.map { "继续“\($0.title)”" }
            currentDocumentCourse = course == nil ? nil : "打开最近课程"
        }
    }


    func context(model: ReaderModel, reader: ReaderController) -> HomeAIContext? {
        if let course = model.selected, reader.loadedSourceID == course.id,
           let state = reader.state, state.hasDocument, let kind = state.documentKind {
            return HomeAIContext(snapshot: model.snapshot, location: .init(course: course, kind: kind, path: state.path, title: state.title))
        }
        return recentLocation.flatMap { HomeAIContext(snapshot: model.snapshot, location: $0) }
    }

    var firstDueID: UUID? { due.first?.id }

    var reviewAction: UUID? { sessionCurrent ?? firstDueID }
}

struct HomeActions {
    let onContinue: () -> Void
    let onReview: (UUID) -> Void
    let onCourses: () -> Void
    let onDestination: (HomeDestination) -> Void
    let onChapter: (ChapterReview) -> Void
}
