import Foundation
import LearningCore
import AICore
import PracticeCore

enum ChapterRecordIdentity {
    static func questionKey(for record: QuestionAssessment) -> String {
        record.reference.basis?.questionKey ?? record.reference.questionKey
    }

    static func identity(kind: String, path: String, anchor: String, fallback: String) -> String {
        anchor.isEmpty ? fallback : [kind, path, anchor].joined(separator: ":")
    }

    static func isWeak(_ item: PracticeItem) -> Bool {
        let last = item.reviews.last
        return item.mistake || last?.grade == 1 || last?.evidence?.resultCorrect == false
    }
}

struct ChapterLearningMap {
    enum ReadingState: String {
        case unread, reading, read

        var title: String {
            switch self {
            case .unread: "未读"
            case .reading: "在读"
            case .read: "看过"
            }
        }
    }

    enum DetailKind: String, CaseIterable {
        case classroom, annotation, study, aiChat, weekly, assessment, practice, favorite, mistake, doubt

        var title: String {
            switch self {
            case .classroom: "课堂"
            case .annotation: "批注与笔记"
            case .study: "AI 讲解"
            case .aiChat: "问 AI 讨论"
            case .weekly: "试卷与变式"
            case .assessment: "作答自评"
            case .practice: "练习与错题"
            case .favorite: "收藏"
            case .mistake: "错题"
            case .doubt: "疑问"
            }
        }

        var symbol: String {
            switch self {
            case .classroom: "person.2.wave.2"
            case .annotation: "highlighter"
            case .study: "book.pages"
            case .aiChat: "bubble.left.and.bubble.right"
            case .weekly: "doc.text.magnifyingglass"
            case .assessment: "checkmark.seal"
            case .practice: "rectangle.stack"
            case .favorite: "star"
            case .mistake: "exclamationmark.triangle"
            case .doubt: "questionmark.bubble"
            }
        }
    }

    enum Route: Equatable {
        case document(ReaderDocumentTarget)
        case study(UUID)
        case annotation(UUID)
        case practice(UUID)
        case weekly(UUID)
        case classroom(UUID)
        case homeChat(UUID)
        case assessment(QuestionAssessmentReference)

        var key: String {
            switch self {
            case .document(let target): "document:" + target.id
            case .study(let id): "study:" + id.uuidString
            case .annotation(let id): "annotation:" + id.uuidString
            case .practice(let id): "practice:" + id.uuidString
            case .weekly(let id): "weekly:" + id.uuidString
            case .classroom(let id): "classroom:" + id.uuidString
            case .homeChat(let id): "chat:" + id.uuidString
            case .assessment(let reference): "assessment:" + reference.questionKey
            }
        }
    }

    struct Document: Identifiable {
        let kind: DocumentKind
        let path: String
        let title: String
        let state: ReadingState
        let doubtCount: Int
        let weakCount: Int
        let attemptedCount: Int
        var id: String { kind.rawValue + ":" + path }
        var target: ReaderDocumentTarget { .init(kind: kind, path: path) }
    }

    struct Detail: Identifiable {
        let id: String
        let kind: DetailKind
        let title: String
        let subtitle: String?
        let date: Date?
        let route: Route
    }

    let scope: CourseChapterScope
    let documents: [Document]
    let details: [Detail]
    let weakDetails: [Detail]
    let doubtDetails: [Detail]
    let doubtCount: Int
    let weakCount: Int
    let attemptedCount: Int
    let questionTotal: Int?

    init(courseID: String, courseKey: String, scope: CourseChapterScope,
         readerTarget: ReaderDocumentTarget?, journal: LearningArchive,
         assessments: QuestionAssessmentArchive, practiceItems: [PracticeItem],
         annotations: [CourseAnnotation], studies: [StudySummary],
         lessons: [ClassroomLesson], weeklyRuns: [WeeklyPracticeRun],
         homeChats: [HomeChatStore.Entry], questionTotal: Int? = nil) {
        self.scope = scope
        self.questionTotal = questionTotal
        func courseMatches(_ id: String, _ key: String) -> Bool {
            if id == courseID || id == courseKey { return true }
            if !key.isEmpty, key == courseKey || key == courseID { return true }
            return false
        }
        func inScope(_ path: String) -> Bool {
            scope.documents.contains { $0.path == path }
        }
        func scopeDocument(forPath path: String, kind: String? = nil) -> CourseChapterDocument? {
            if let kind, let match = scope.documents.first(where: { $0.path == path && $0.kind.rawValue == kind }) { return match }
            return scope.documents.first { $0.path == path }
        }
        func identity(kind: String, path: String, anchor: String, fallback: String) -> String {
            ChapterRecordIdentity.identity(kind: kind, path: path, anchor: anchor, fallback: fallback)
        }

        var readKeys = Set<String>()
        for event in journal.events where event.kind == .opened || event.kind == .chapterReviewed {
            let source = event.source
            guard courseMatches(source.courseID, source.courseKey),
                  scope.contains(kind: DocumentKind(rawValue: source.kind) ?? .note, path: source.path) else { continue }
            readKeys.insert(source.kind + ":" + source.path)
        }

        var doubtKeys = Set<String>()
        var doubtByDocument: [String: Set<String>] = [:]
        var weakByDocument: [String: Set<String>] = [:]
        var attemptByDocument: [String: Set<String>] = [:]
        var detailByID: [String: Detail] = [:]
        var weakDetailByKey: [String: Detail] = [:]
        var doubtDetailByKey: [String: Detail] = [:]

        @discardableResult
        func addDetail(_ kind: DetailKind, title: String, subtitle: String?, date: Date?,
                       route: Route, id customID: String? = nil) -> Detail {
            let id = customID ?? (kind.rawValue + ":" + route.key)
            let detail = Detail(id: id, kind: kind, title: title, subtitle: subtitle, date: date, route: route)
            detailByID[id] = detail
            return detail
        }
        func addDoubt(_ key: String, path: String) {
            doubtKeys.insert(key)
            if let document = scopeDocument(forPath: path) { doubtByDocument[document.id, default: []].insert(key) }
        }

        var attemptKeys = Set<String>()
        var weakKeys = Set<String>()
        var latestRecordsByQuestion: [String: QuestionAssessment] = [:]
        for record in assessments.records where courseMatches(record.reference.source.courseID, record.reference.source.courseKey) {
            let key = ChapterRecordIdentity.questionKey(for: record)
            if let current = latestRecordsByQuestion[key] {
                if record.date > current.date || (record.date == current.date && record.updatedAt > current.updatedAt) {
                    latestRecordsByQuestion[key] = record
                }
            } else {
                latestRecordsByQuestion[key] = record
            }
        }
        for (key, record) in latestRecordsByQuestion {
            let path = record.reference.basis?.path ?? record.reference.source.path
            guard inScope(path) else { continue }
            let documentKind = scopeDocument(forPath: path, kind: record.reference.source.kind)?.kind.rawValue
                ?? scopeDocument(forPath: path)?.kind.rawValue ?? record.reference.source.kind
            let identityKey = identity(kind: documentKind, path: path, anchor: record.reference.source.anchor, fallback: key)
            attemptKeys.insert(identityKey)
            if let document = scopeDocument(forPath: path, kind: record.reference.source.kind) ?? scopeDocument(forPath: path) {
                attemptByDocument[document.id, default: []].insert(identityKey)
            }
            guard record.mastery != .independent else { continue }
            weakKeys.insert(identityKey)
            if let document = scopeDocument(forPath: path, kind: record.reference.source.kind) ?? scopeDocument(forPath: path) {
                weakByDocument[document.id, default: []].insert(identityKey)
            }
            let obstacle = record.obstacle.map { "，" + $0.title } ?? ""
            let detail = addDetail(.assessment, title: record.reference.title,
                                   subtitle: record.mastery.title + obstacle, date: record.updatedAt,
                                   route: .assessment(record.reference))
            weakDetailByKey[identityKey] = detail
        }

        for item in practiceItems where !item.isRemoved && item.subject == .general {
            guard let source = item.source, courseMatches(source.courseID, source.courseKey),
                  inScope(source.path) else { continue }
            let identityKey = identity(kind: source.kind, path: source.path, anchor: source.anchor,
                                       fallback: "practice:" + item.id.uuidString)
            attemptKeys.insert(identityKey)
            let document = scopeDocument(forPath: source.path, kind: source.kind) ?? scopeDocument(forPath: source.path)
            if let document { attemptByDocument[document.id, default: []].insert(identityKey) }
            let last = item.reviews.last
            if ChapterRecordIdentity.isWeak(item) {
                weakKeys.insert(identityKey)
                if let document { weakByDocument[document.id, default: []].insert(identityKey) }
                let detail = addDetail(.mistake, title: item.title,
                                       subtitle: item.reviews.last?.evidence?.error ?? "最近一次复习标记为不会",
                                       date: last?.date ?? item.createdAt, route: .practice(item.id))
                weakDetailByKey[identityKey] = detail
            }
            if item.favorite {
                addDetail(.favorite, title: item.title, subtitle: "收藏题",
                          date: item.createdAt, route: .practice(item.id))
            }
            if !item.reviews.isEmpty || source.kind == DocumentKind.exercise.rawValue {
                addDetail(.practice, title: item.title,
                          subtitle: item.reviews.isEmpty ? "练习记录" : "已复习 \(item.reviews.count) 次",
                          date: last?.date ?? item.createdAt, route: .practice(item.id))
            }
        }

        for annotation in annotations where courseMatches(annotation.source.courseID, annotation.source.courseKey) {
            guard scope.contains(kind: DocumentKind(rawValue: annotation.source.kind) ?? .note, path: annotation.source.path) else { continue }
            let quote = annotation.quote.trimmingCharacters(in: .whitespacesAndNewlines)
            let note = annotation.note.trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = addDetail(.annotation, title: String(quote.prefix(60)),
                                   subtitle: note.isEmpty ? "高亮" : String(note.prefix(80)),
                                   date: annotation.updatedAt, route: .annotation(annotation.id))
            if !note.isEmpty, PersonalReportBuilder.isQuestionNote(note) {
                let key = "annotation:" + annotation.id.uuidString
                addDoubt(key, path: annotation.source.path)
                doubtDetailByKey[key] = detail
            }
        }

        for summary in studies {
            guard let source = summary.source, courseMatches(source.courseID, source.courseKey),
                  inScope(source.path) else { continue }
            addDetail(.study, title: summary.title, subtitle: "AI 讲解",
                      date: summary.updatedAt, route: .study(summary.id))
        }
        for entry in homeChats {
            guard let source = entry.source, courseMatches(source.courseID, source.courseKey),
                  inScope(source.path) else { continue }
            addDetail(.aiChat, title: entry.title, subtitle: "问 AI 讨论",
                      date: entry.updatedAt, route: .homeChat(entry.id))
        }
        for lesson in lessons {
            guard let source = lesson.source, courseMatches(source.courseID, source.courseKey),
                  inScope(source.path) else { continue }
            let subtitle = "\(lesson.attachments.count) 份资料，\(lesson.drafts.count) 条草稿"
            addDetail(.classroom, title: lesson.title, subtitle: subtitle,
                      date: lesson.updatedAt ?? lesson.date, route: .classroom(lesson.id))
        }
        for run in weeklyRuns where run.state == .ready {
            var matchedPaths = Set<String>()
            for item in run.visibleQuestions {
                guard let reference = run.assessmentReference(for: item) else { continue }
                let path = reference.basis?.path ?? reference.source.path
                guard inScope(path) else { continue }
                matchedPaths.insert(path)
                if run.questionedQuestionIDs?.contains(item.id) == true {
                    let key = "weekly:\(run.id.uuidString):\(item.id.uuidString)"
                    addDoubt(key, path: path)
                    let detail = addDetail(.doubt, title: "有疑问：" + item.title, subtitle: run.day,
                                           date: run.finishedAt ?? run.completedAt, route: .weekly(run.id),
                                           id: "doubt:" + key)
                    doubtDetailByKey[key] = detail
                }
            }
            guard !matchedPaths.isEmpty else { continue }
            let title: String
            if let followUp = run.followUp {
                title = "卡点练习：" + followUp.obstacle.title
            } else {
                title = run.kind.title + " " + run.day
            }
            addDetail(.weekly, title: title,
                      subtitle: "\(run.visibleQuestions.count) 题 \(run.day)",
                      date: run.finishedAt ?? run.completedAt, route: .weekly(run.id))
        }

        let kindOrder = Dictionary(uniqueKeysWithValues: DetailKind.allCases.enumerated().map { ($1, $0) })
        details = detailByID.values.sorted { lhs, rhs in
            let left = kindOrder[lhs.kind] ?? 0, right = kindOrder[rhs.kind] ?? 0
            if left != right { return left < right }
            if lhs.date != rhs.date { return (lhs.date ?? .distantPast) > (rhs.date ?? .distantPast) }
            return lhs.id < rhs.id
        }
        let weakIDs = Set(weakDetailByKey.values.map(\.id))
        weakDetails = details.filter { weakIDs.contains($0.id) }
        let doubtIDs = Set(doubtDetailByKey.values.map(\.id))
        doubtDetails = details.filter { doubtIDs.contains($0.id) }
        doubtCount = doubtKeys.count
        weakCount = weakKeys.count
        attemptedCount = attemptKeys.count
        documents = scope.documents.map { document in
            let state: ReadingState
            if let readerTarget, readerTarget.kind == document.kind, readerTarget.path == document.path {
                state = .reading
            } else if readKeys.contains(document.id) {
                state = .read
            } else {
                state = .unread
            }
            return Document(kind: document.kind, path: document.path,
                            title: scope.label(for: document.path, kind: document.kind),
                            state: state,
                            doubtCount: doubtByDocument[document.id]?.count ?? 0,
                            weakCount: weakByDocument[document.id]?.count ?? 0,
                            attemptedCount: attemptByDocument[document.id]?.count ?? 0)
        }
    }

    func details(of kind: DetailKind) -> [Detail] {
        details.filter { $0.kind == kind }
    }
}
