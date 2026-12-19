import Foundation
import AICore
import FSRS

public struct PracticeReview:Codable,Sendable {
    public var date:Date
    public var grade:Int
    public var previous:Card
    public var evidence:ReviewEvidence?
}
public struct PracticeItem:Codable,Identifiable,Sendable {
    public var id=UUID()
    public var title:String
    public var question:String
    public var answer:String
    public var source:StudySource?
    public var favorite=false
    public var mistake=false
    public var scheduled=false
    public var removed:Bool?=nil
    public var kind="question"
    public var card:Card
    public var reviews:[PracticeReview]=[]
    public var createdAt=Date()
    public var notes=""
    public var choice:ChoicePracticeHistory?=nil
    public var vocabulary: VocabularyDetails? = nil
    public var isRemoved:Bool { removed == true }
}
public struct PracticeSettings:Codable,Sendable {
    public var retention=0.9
    public var dailyLimit=10
    public var reminders=false
    public var hour=20
    public var minute=0
    public var preview=false
    public var automaticMistakes=true
    public init() {}
}
public final class PracticeStore {
    private struct Archive:Codable {var version=1;var items:[PracticeItem]=[];var settings=PracticeSettings();var session:ReviewSession?;var englishSession:ReviewSession?;var englishSettings:EnglishReviewSettings?}
    private var archive:Archive
    private let url:URL
    public var items:[PracticeItem] {archive.items}
    public var settings:PracticeSettings {archive.settings}
    public var session:ReviewSession? {archive.session}

    public var englishSession: ReviewSession? { archive.englishSession }
    public var englishSettings: EnglishReviewSettings { archive.englishSettings ?? EnglishReviewSettings() }

    private func sessionKey(_ subject: PracticeSubject) -> WritableKeyPath<Archive, ReviewSession?> {
        subject == .english ? \.englishSession : \.session
    }

    public func startSession(ids: [UUID], passes: Int = 1) throws {
        let subjects = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.subject) })
        guard let id = ids.first, let subject = subjects[id], Set(ids).count == ids.count,
              (1...5).contains(passes), ids.allSatisfy({ subjects[$0] == subject }) else { throw CocoaError(.fileReadCorruptFile) }
        var next = archive
        var session = ReviewSession(ids: ids, passes: passes)
        if passes > 1 { session.prepareQueue(requiredCorrect: passes) }
        next[keyPath: sessionKey(subject)] = session
        try save(next)
    }

    public func revealSession(_ revealed: Bool, subject: PracticeSubject = .general) throws {
        let key = sessionKey(subject)
        guard var session = archive[keyPath: key] else { return }
        if revealed {
            var evidence = session.evidence ?? ReviewEvidence()
            evidence.answerRevealed = true
            session.evidence = evidence
        }
        session.revealed = revealed
        var next = archive
        next[keyPath: key] = session
        try save(next)
    }

    public func revealVocabularyChoice(_ meaning: String, for id: UUID) throws {
        var next = archive
        guard var session = next.englishSession, session.current == id,
              !session.isReviewingPrevious, !session.revealed, !meaning.isEmpty else { return }
        session.choiceMeaning = meaning
        session.revealed = true
        next.englishSession = session
        try save(next)
    }

    public func saveEvidence(_ evidence: ReviewEvidence) throws {
        try evidence.validate()
        var next = archive
        next.session?.evidence = evidence
        try save(next)
    }

    public func deferCurrent(subject: PracticeSubject = .general) throws {
        var next = archive
        let key = sessionKey(subject)
        if var session = next[keyPath: key], session.current != nil, !session.isReviewingPrevious {
            if session.queueMode {
                session.skipCurrent()
            } else {
                session.advance()
            }
            next[keyPath: key] = session
        }
        try save(next)
    }

    public func goBack(subject: PracticeSubject = .general) throws {
        var next = archive
        let key = sessionKey(subject)
        guard var session = next[keyPath: key], !session.completed else { return }
        if session.queueMode {
            session.moveReviewBack()
        } else {
            guard session.step > 0 else { return }
            if session.reached == nil { session.reached = session.step }
            session.move(toStep: session.step - 1)
        }
        next[keyPath: key] = session
        try save(next)
    }

    public func resumeCurrent(subject: PracticeSubject = .general) throws {
        var next = archive
        let key = sessionKey(subject)
        guard var session = next[keyPath: key], !session.completed else { return }
        if session.queueMode {
            session.resumeQueue()
            next[keyPath: key] = session
            try save(next)
            return
        }
        guard let reached = session.reached else { return }
        let target = min(reached, session.totalSteps - 1)
        if session.totalPasses > 1 {
            session.pass = target / max(1, session.ids.count) + 1
        }
        session.position = target % max(1, session.ids.count)
        session.revealed = false
        next[keyPath: key] = session
        try save(next)
    }
    public init(url:URL) throws {
        self.url=url
        archive=FileManager.default.fileExists(atPath:url.path) ? try JSONDecoder().decode(Archive.self,from:Data(contentsOf:url)) : Archive()
        guard archive.version==1 else {throw CocoaError(.fileReadCorruptFile)}
        if let legacy = archive.session {
            let vocabulary = Set(archive.items.filter { $0.subject == .english }.map(\.id))
            archive.session = legacy.restricted { !vocabulary.contains($0) }
            if archive.englishSession == nil { archive.englishSession = legacy.restricted { vocabulary.contains($0) } }
        }
        if var english = archive.englishSession, (english.passes ?? 1) > 1, english.queue == nil {
            english.prepareQueue(requiredCorrect: english.passes ?? EnglishReviewPolicy.passesPerSession)
            archive.englishSession = english
        }
        if var english = archive.englishSession, english.queueMode, english.required == nil {
            var required: [String: Int] = [:]
            for (key, attempts) in english.attempts ?? [:] where attempts > 0 {
                let grades = english.grades?[key] ?? []
                required[key] = grades.contains(1) ? 3 : grades.contains(2) ? 2 : 1
            }
            if !required.isEmpty { english.required = required; archive.englishSession = english }
        }
    }
    @discardableResult public func capture(title:String,question:String,answer:String,source:StudySource?,kind:String="question") throws -> UUID {
        if let existing=items.first(where:{$0.kind==kind && $0.source?.courseID==source?.courseID && $0.source?.kind==source?.kind && $0.source?.path==source?.path && $0.source?.anchor==source?.anchor && $0.question==question}) {return existing.id}
        var next=archive
        let item=PracticeItem(title:title,question:question,answer:answer,source:source,kind:kind,card:Card(due:Date()))
        next.items.append(item);try save(next);return item.id
    }
    @discardableResult
    public func saveChoices(_ records: [ChoicePracticeRecord], source: StudySource, includeNewMistakes: Bool = true) throws -> Bool {
        var next = archive
        for var record in records {
            let structured = !(record.options ?? []).isEmpty
            let isCapturedMistake = structured && record.attempts.isEmpty
            guard !record.id.isEmpty, !record.question.isEmpty, !record.correct.isEmpty else { continue }
            // 选择题来自 Reader/自测的结构化错题捕获可以没有作答记录；其余来源仍要求至少一次作答。
            guard !record.attempts.isEmpty || structured else { continue }
            var location = source
            location.anchor = record.id
            let index = next.items.firstIndex {
                $0.kind == "choice" && $0.source?.courseID == location.courseID && $0.source?.kind == location.kind
                    && $0.source?.path == location.path && $0.source?.anchor == location.anchor
                    && $0.question == record.question && $0.choice?.correct == record.correct
            }
            if let index {
                let history = next.items[index].choice
                var merged = history?.attempts ?? []
                for attempt in record.attempts {
                    if let position = merged.firstIndex(where: { $0.at == attempt.at && $0.selected == attempt.selected && $0.correct == attempt.correct }) {
                        if merged[position].errorTag == nil, let tag = attempt.errorTag {
                            merged[position].errorTag = tag
                        }
                    } else {
                        merged.append(attempt)
                    }
                }
                record.attempts = merged.sorted { $0.at < $1.at }
                var lastDiscussedAt = history?.lastDiscussedAt
                if let reviewed = lastDiscussedAt, let latest = record.attempts.last, !latest.correct, latest.at / 1000 > reviewed {
                    lastDiscussedAt = nil
                }
                next.items[index].choice = .init(correct: record.correct, attempts: record.attempts, lastDiscussedAt: lastDiscussedAt,
                                                 options: record.options ?? history?.options,
                                                 explanation: record.explanation ?? history?.explanation,
                                                 concept: record.concept ?? history?.concept,
                                                 kind: record.kind ?? history?.kind)
                next.items[index].answer = record.answer
                if includeNewMistakes && (record.attempts.contains(where: { !$0.correct }) || isCapturedMistake) {
                    next.items[index].mistake = true
                }
            } else {
                record.attempts = Set(record.attempts).sorted { $0.at < $1.at }
                let title = record.label.isEmpty ? "选择题" : record.label
                var item = PracticeItem(title: title, question: record.question, answer: record.answer,
                                        source: location, kind: "choice", card: Card(due: Date()))
                item.choice = .init(correct: record.correct, attempts: record.attempts,
                                    options: record.options, explanation: record.explanation,
                                    concept: record.concept, kind: record.kind)
                item.mistake = includeNewMistakes && (record.attempts.contains { !$0.correct } || isCapturedMistake)
                // 选择题不进入普通 FSRS 复习队列（scheduled 保持 false），由选择题错题复习单独承接。
                next.items.append(item)
            }
        }
        let changed = next.items.count != archive.items.count || zip(next.items, archive.items).contains {
            $0.choice != $1.choice || $0.mistake != $1.mistake || $0.answer != $1.answer
        }
        if changed { try save(next) }
        return changed
    }

    /// 记录一次选择题复习作答。`at` 采用与 Reader 选择题记录一致的毫秒时间戳。
    @discardableResult
    public func recordChoiceAttempt(_ id: UUID, selected: [String], correct: Bool,
                                    at: Double = Date().timeIntervalSince1970 * 1000,
                                    errorTag: String? = nil) throws -> Bool {
        var next = archive
        guard let index = next.items.firstIndex(where: { $0.id == id }), var history = next.items[index].choice else { return false }
        let attempt = ChoicePracticeAttempt(selected: selected, correct: correct, at: at, errorTag: errorTag)
        history.attempts.append(attempt)
        if let reviewed = history.lastDiscussedAt, !correct, at / 1000 > reviewed {
            history.lastDiscussedAt = nil
        }
        next.items[index].choice = history
        if !correct { next.items[index].mistake = true }
        try save(next)
        return true
    }

    /// 为最近一次选择题作答补充或修改错因标签（传 nil 清除）。
    @discardableResult
    public func updateLastChoiceErrorTag(_ id: UUID, tag: String?) throws -> Bool {
        var next = archive
        guard let index = next.items.firstIndex(where: { $0.id == id }),
              var history = next.items[index].choice,
              let last = history.attempts.indices.last else { return false }
        guard history.attempts[last].errorTag != tag else { return false }
        history.attempts[last].errorTag = tag
        next.items[index].choice = history
        try save(next)
        return true
    }


    public func markChoicesDiscussed(_ ids: Set<UUID>, at now: Date = .now) throws {
        guard !ids.isEmpty else { return }
        var next = archive
        for index in next.items.indices where ids.contains(next.items[index].id) {
            next.items[index].choice?.lastDiscussedAt = now.timeIntervalSince1970
        }
        try save(next)
    }

    /// Removes the choice-practice history for one exercise section so the
    /// questions can be answered again from a clean state.
    @discardableResult
    public func resetChoices(courseID: String, path: String, kind: String? = nil) throws -> Int {
        var next = archive
        let matches: (PracticeItem) -> Bool = {
            $0.source?.courseID == courseID && $0.source?.path == path && (kind == nil || $0.source?.kind == kind)
        }
        let before = next.items.count
        next.items.removeAll { matches($0) && $0.kind == "choice" }
        for index in next.items.indices where matches(next.items[index]) {
            next.items[index].choice = nil
        }
        let removed = before - next.items.count
        guard removed > 0 || next.items.contains(where: { matches($0) && $0.choice == nil }) else { return 0 }
        try save(next)
        return removed
    }

    public enum RecallKind: String, Sendable { case toolbox, vocabulary }

    public func saveRecalls(_ exercises:[RecallExercise],enroll:Bool,kind:RecallKind = .toolbox)throws {
        guard exercises.allSatisfy({!$0.answer.isEmpty && !$0.source.courseID.isEmpty && !$0.source.path.isEmpty && !$0.source.anchor.isEmpty}) else{throw CocoaError(.fileReadCorruptFile)}
        var next=archive
        for exercise in exercises {
            if let index = next.items.firstIndex(where: { item in
                guard item.kind == kind.rawValue, let source = item.source, source.anchor == exercise.source.anchor else { return false }
                return kind == .vocabulary ? source.courseKey == exercise.source.courseKey
                    : source.courseID == exercise.source.courseID && source.path == exercise.source.path
            }) {
                next.items[index].title=exercise.title;next.items[index].question=exercise.question;next.items[index].answer=exercise.answer;next.items[index].source=exercise.source
                next.items[index].vocabulary = exercise.vocabulary
                if enroll{next.items[index].scheduled=true}
            }else if enroll {
                var item=PracticeItem(title:exercise.title,question:exercise.question,answer:exercise.answer,source:exercise.source,kind:kind.rawValue,card:Card(due:Date()))
                item.vocabulary = exercise.vocabulary
                item.scheduled=true;next.items.append(item)
            }
        }
        try save(next)
    }
    public func update(_ id:UUID,change:(inout PracticeItem)->Void) throws {
        var next=archive
        guard let index=next.items.firstIndex(where:{$0.id==id}) else {throw CocoaError(.fileNoSuchFile)}
        change(&next.items[index]);try save(next)
    }
    public func removeFromReview(_ id:UUID) throws {
        try update(id) { $0.scheduled=false; $0.removed=true }
    }
    public func restoreReview(_ id:UUID) throws {
        try update(id) { $0.removed=nil; $0.scheduled=true }
    }
    public func removeFromReview(courseID:String,path:String,kind:String? = nil) throws {
        var next=archive
        for index in next.items.indices where next.items[index].source?.courseID == courseID
            && next.items[index].source?.path == path
            && (kind == nil || next.items[index].kind == kind) {
            next.items[index].scheduled=false
            next.items[index].removed=true
        }
        try save(next)
    }
    public func configure(_ settings:PracticeSettings) throws {
        guard (0.7...0.99).contains(settings.retention),(1...100).contains(settings.dailyLimit),(0...23).contains(settings.hour),(0...59).contains(settings.minute) else {throw CocoaError(.fileReadCorruptFile)}
        var next=archive;next.settings=settings;try save(next)
    }
    public func configureEnglish(_ settings: EnglishReviewSettings) throws {
        guard (1...200).contains(settings.dueLimit), (0...100).contains(settings.newLimit) else { throw CocoaError(.fileWriteUnknown) }
        var next = archive
        next.englishSettings = settings
        try save(next)
    }

    public func review(_ id: UUID, grade: Int, now: Date, evidence: ReviewEvidence? = nil) throws {
        try evidence?.validate()
        guard let index = items.firstIndex(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
        let item = items[index]
        let key = sessionKey(item.subject)
        if let session = archive[keyPath: key] {
            guard session.ids.contains(id), session.current == id, !session.isReviewingPrevious else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        guard let rating = Rating(rawValue: grade), rating != .manual else { throw CocoaError(.fileReadCorruptFile) }
        if item.subject == .english, var session = archive[keyPath: key], session.queueMode {
            guard session.reviewing == nil else { throw CocoaError(.fileReadCorruptFile) }
            let mastered = session.recordAttempt(id: id, grade: grade)
            var values = archive
            values[keyPath: key] = session
            if mastered {
                if !item.reviews.isEmpty {
                    if EnglishReviewPolicy.studiedOnDay(item, now: now) { throw PracticeReviewError.alreadyStudiedToday }
                    if EnglishReviewPolicy.eligibleDate(for: item) > now { throw PracticeReviewError.notDue }
                }
                let derived = session.derivedGrade(for: id)
                guard let derivedRating = Rating(rawValue: derived) else { throw CocoaError(.fileReadCorruptFile) }
                let scheduler = FSRS(parameters: .init(requestRetention: settings.retention, w: FSRSDefaults.defaultWv6))
                var card = try scheduler.next(card: item.card, now: now, grade: derivedRating).card
                card.due = max(card.due, EnglishReviewPolicy.nextDay(after: now))
                values.items[index].reviews.append(.init(date: now, grade: derived, previous: item.card, evidence: evidence))
                values.items[index].card = card
                values[keyPath: key]?.lastGraded = id
            }
            try save(values)
            return
        }
        if item.subject == .english && !item.reviews.isEmpty {
            if EnglishReviewPolicy.studiedOnDay(item, now: now) { throw PracticeReviewError.alreadyStudiedToday }
            if EnglishReviewPolicy.eligibleDate(for: item) > now { throw PracticeReviewError.notDue }
        }
        let scheduler = FSRS(parameters: .init(requestRetention: settings.retention, w: FSRSDefaults.defaultWv6))
        var card = try scheduler.next(card: item.card, now: now, grade: rating).card
        if item.subject == .english { card.due = max(card.due, EnglishReviewPolicy.nextDay(after: now)) }
        var next = archive
        next.items[index].reviews.append(.init(date: now, grade: grade, previous: item.card, evidence: evidence))
        next.items[index].card = card
        if var session = next[keyPath: key], session.current == id {
            session.lastGraded = id
            session.advance()
            next[keyPath: key] = session
        }
        try save(next)
    }

    public func undoReview(_ id: UUID) throws {
        var next = archive
        guard let index = next.items.firstIndex(where: { $0.id == id }), let previous = next.items[index].reviews.popLast() else { return }
        let key = sessionKey(next.items[index].subject)
        next.items[index].card = previous.previous
        if var session = next[keyPath: key], session.queueMode {
            if session.lastGraded == id {
                session.removeLastAttempt(id: id)
                session.lastGraded = nil
                session.reviewing = nil
                session.reviewingCursor = nil
                session.revealed = false
                session.choiceMeaning = nil
                session.queue = [id] + (session.queue ?? [])
                if let last = session.history?.last, last != id { session.history?.removeLast() }
                next[keyPath: key] = session
            }
        } else if var session = next[keyPath: key], session.lastGraded == id, let position = session.ids.firstIndex(of: id) {
            session.position = position
            session.revealed = true
            session.lastGraded = nil
            session.evidence = previous.evidence
            session.reached = min(session.reached ?? session.step, session.step)
            next[keyPath: key] = session
        }
        try save(next)
    }

    public func due(now: Date, subject: PracticeSubject = .general) -> [PracticeItem] {
        let limit = subject == .english ? englishSettings.dueLimit : settings.dailyLimit
        return Array(items.filter {
            !$0.isRemoved && $0.subject == subject && $0.scheduled && (subject == .general || !$0.reviews.isEmpty)
                && EnglishReviewPolicy.eligibleDate(for: $0) <= now
        }.sorted { EnglishReviewPolicy.eligibleDate(for: $0) < EnglishReviewPolicy.eligibleDate(for: $1) }.prefix(limit))
    }
    public func summary(now:Date)->String {
        let formatter=ISO8601DateFormatter()
        let pending=due(now:now)+due(now:now,subject:.english)
        return "# 知序学习摘要\n\n更新时间："+formatter.string(from:now)+"\n\n收藏：\(items.filter(\.favorite).count)；错题：\(items.filter(\.mistake).count)；到期复习：\(pending.count)\n\n"+items.filter{$0.scheduled || $0.favorite || $0.mistake}.map{item in
            "## "+item.title+"\n\n类型："+item.kind+"；错题：\(item.mistake)；实际复习次数：\(item.reviews.count)；下次复习："+formatter.string(from:item.card.due)+"\n\n"+item.question+"\n\n个人记录："+item.notes+"\n\n来源："+(item.source?.path ?? "本地")
        }.joined(separator:"\n\n")
    }
    private func save(_ next:Archive) throws {
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(next).write(to:url,options:.atomic);archive=next
    }
}
