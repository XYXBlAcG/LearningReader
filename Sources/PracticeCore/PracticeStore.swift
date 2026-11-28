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
    public var kind="question"
    public var card:Card
    public var reviews:[PracticeReview]=[]
    public var createdAt=Date()
    public var notes=""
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

    public func startSession(ids: [UUID]) throws {
        let subjects = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.subject) })
        guard let id = ids.first, let subject = subjects[id], Set(ids).count == ids.count,
              ids.allSatisfy({ subjects[$0] == subject }) else { throw CocoaError(.fileReadCorruptFile) }
        var next = archive
        next[keyPath: sessionKey(subject)] = ReviewSession(ids: ids)
        try save(next)
    }

    public func revealSession(_ revealed: Bool, subject: PracticeSubject = .general) throws {
        var next = archive
        next[keyPath: sessionKey(subject)]?.revealed = revealed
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
        if next[keyPath: key]?.current != nil {
            next[keyPath: key]?.position += 1
            next[keyPath: key]?.revealed = false
            next[keyPath: key]?.evidence = nil
        }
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
    }
    @discardableResult public func capture(title:String,question:String,answer:String,source:StudySource?,kind:String="question") throws -> UUID {
        if let existing=items.first(where:{$0.kind==kind && $0.source?.courseID==source?.courseID && $0.source?.kind==source?.kind && $0.source?.path==source?.path && $0.source?.anchor==source?.anchor && $0.question==question}) {return existing.id}
        var next=archive
        let item=PracticeItem(title:title,question:question,answer:answer,source:source,kind:kind,card:Card(due:Date()))
        next.items.append(item);try save(next);return item.id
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
                if enroll{next.items[index].scheduled=true}
            }else if enroll {
                var item=PracticeItem(title:exercise.title,question:exercise.question,answer:exercise.answer,source:exercise.source,kind:kind.rawValue,card:Card(due:Date()))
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
        if item.subject == .english && !item.reviews.isEmpty {
            if EnglishReviewPolicy.studiedOnDay(item, now: now) { throw PracticeReviewError.alreadyStudiedToday }
            if EnglishReviewPolicy.eligibleDate(for: item) > now { throw PracticeReviewError.notDue }
        }
        if let session = archive[keyPath: key], session.ids.contains(id), session.current != id {
            throw CocoaError(.fileReadCorruptFile)
        }
        guard let rating = Rating(rawValue: grade), rating != .manual else { throw CocoaError(.fileReadCorruptFile) }
        let scheduler = FSRS(parameters: .init(requestRetention: settings.retention, w: FSRSDefaults.defaultWv6))
        var card = try scheduler.next(card: item.card, now: now, grade: rating).card
        if item.subject == .english { card.due = max(card.due, EnglishReviewPolicy.nextDay(after: now)) }
        var next = archive
        next.items[index].reviews.append(.init(date: now, grade: grade, previous: item.card, evidence: evidence))
        next.items[index].card = card
        if next[keyPath: key]?.current == id {
            next[keyPath: key]?.position += 1
            next[keyPath: key]?.revealed = false
            next[keyPath: key]?.lastGraded = id
            next[keyPath: key]?.evidence = nil
        }
        try save(next)
    }

    public func undoReview(_ id: UUID) throws {
        var next = archive
        guard let index = next.items.firstIndex(where: { $0.id == id }), let previous = next.items[index].reviews.popLast() else { return }
        let key = sessionKey(next.items[index].subject)
        next.items[index].card = previous.previous
        if next[keyPath: key]?.lastGraded == id, let position = next[keyPath: key]?.ids.firstIndex(of: id) {
            next[keyPath: key]?.position = position
            next[keyPath: key]?.revealed = true
            next[keyPath: key]?.lastGraded = nil
            next[keyPath: key]?.evidence = previous.evidence
        }
        try save(next)
    }

    public func due(now: Date, subject: PracticeSubject = .general) -> [PracticeItem] {
        let limit = subject == .english ? englishSettings.dueLimit : settings.dailyLimit
        return Array(items.filter {
            $0.subject == subject && $0.scheduled && (subject == .general || !$0.reviews.isEmpty)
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
