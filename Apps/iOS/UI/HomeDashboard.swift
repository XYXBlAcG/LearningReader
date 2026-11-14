import SwiftUI
import LearningCore
import PracticeCore

@MainActor
struct HomeDashboard {
    let day: DateInterval
    let due: [PracticeItem]
    let reviewed: Int
    let insight: LearningInsight
    let currentDocumentTitle: String?
    let currentDocumentCourse: String?
    let hasCourse: Bool
    let recentLocation: LearningLocation?
    let sessionCurrent: UUID?
    let chapters: [ChapterReview]
    let openedToday: [LearningEvent]

    init(practice: PracticeWorkspace, journal: LearningJournal, model: ReaderModel, reader: ReaderController, now: Date) {
        let interval = Calendar.current.dateInterval(of: .day, for: now) ?? DateInterval(start: now, duration: 86_400)
        day = interval
        due = interval.end > now ? practice.items.filter { $0.scheduled && $0.card.due < interval.end }.sorted { $0.card.due < $1.card.due } : []
        reviewed = practice.items.flatMap(\.reviews).filter { $0.date >= interval.start && $0.date < interval.end }.count
        insight = .make(items: practice.items, now: now)
        sessionCurrent = practice.session?.current
        hasCourse = model.selected != nil
        let latest = journal.archive.events
            .filter { $0.kind == .opened && (model.selected == nil || $0.source.courseID == model.selected?.id) }
            .max { $0.date < $1.date }?.source
        recentLocation = latest
        if let state = reader.state, state.hasDocument {
            currentDocumentTitle = state.title
            currentDocumentCourse = model.selected?.title
        } else if let latest {
            currentDocumentTitle = latest.title
            currentDocumentCourse = "继续阅读"
        } else {
            currentDocumentTitle = model.selected.map { "继续“\($0.title)”" }
            currentDocumentCourse = model.selected == nil ? nil : "打开最近课程"
        }
        chapters = journal.archive.chapters.filter { $0.due < interval.end }.sorted { $0.due < $1.due }
        openedToday = journal.archive.uniqueOpened(on: interval)
    }

    var dueQuestions: Int { due.filter { $0.kind == "question" }.count }
    var dueKnowledge: Int { due.count - dueQuestions }

    func candidate(_ topic: LearningInsight.Topic) -> PracticeItem? {
        due.first { $0.source?.path == topic.path && $0.source?.courseID == topic.courseID } ?? due.first
    }

    func conceptCandidate(_ concept: LearningInsight.Concept) -> PracticeItem? {
        due.first { item in
            item.kind == "knowledge" &&
            (item.title.isEmpty ? String(item.question.prefix(40)) : item.title).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == concept.id
        }
    }

    func context(model: ReaderModel, reader: ReaderController) -> HomeAIContext? {
        if let state = reader.state, state.hasDocument, let kind = state.documentKind,
           let snapshot = model.snapshot,
           let document = snapshot.course.documents.first(where: { $0.kind.rawValue == kind && $0.path == state.path }) {
            return HomeAIContext(title: state.title, document: document.source)
        }
        guard let recent = recentLocation, let snapshot = model.snapshot,
              let document = snapshot.course.documents.first(where: { $0.kind.rawValue == recent.kind && $0.path == recent.path }) else { return nil }
        return HomeAIContext(title: recent.title, document: document.source)
    }

    var firstDueID: UUID? { due.first?.id }

    var reviewAction: UUID? { sessionCurrent ?? firstDueID }
}

struct HomeActions {
    var onContinue: () -> Void = {}
    var onReview: (UUID) -> Void = { _ in }
    var onOpen: (LearningLocation) -> Void = { _ in }
    var onCourses: () -> Void = {}
    var onClassroom: () -> Void = {}
    var onSearch: () -> Void = {}
    var onPractice: (Int) -> Void = { _ in }
    var onPDF: () -> Void = {}
    var onAskAI: (() -> Void)?
    var onAgent: () -> Void = {}
    var onGlossary: () -> Void = {}
    var onChapter: (ChapterReview) -> Void = { _ in }
    var hasGlossary = false
}
