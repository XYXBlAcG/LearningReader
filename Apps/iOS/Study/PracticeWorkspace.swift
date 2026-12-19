import SwiftUI
import PracticeCore
import AICore
import LearningCore
import UserNotifications

struct PracticeReviewDraft: Sendable {
    let title: String
    let question: String
    let answer: String
    let source: StudySource?
}

@MainActor
final class PracticeWorkspace:NSObject,ObservableObject,UNUserNotificationCenterDelegate {
    var onOpen:(()->Void)?
    var onOpenQuestion:((UUID)->Void)?
    private var notificationTask:Task<Void,Never>?
    @Published private(set) var items:[PracticeItem]=[]
    @Published private(set) var settings=PracticeSettings()
    @Published private(set) var session: ReviewSession?
    @Published private(set) var englishSession: ReviewSession?
    @Published private(set) var englishSettings = EnglishReviewSettings()
    @Published var issue:String?
    private var store:PracticeStore?
    init(storeURL:URL?=nil) {
        super.init()
        UNUserNotificationCenter.current().delegate=self
        do {
            let root=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            store=try PracticeStore(url:storeURL ?? root.appendingPathComponent("LearningReader/Practice/library.json"))
            reload()
        } catch {issue=error.localizedDescription}
    }
    func saveToolboxRecalls(_ recalls:[RecallExercise],enroll:Bool){guard enroll || items.contains(where:{$0.kind=="toolbox"}) else{return};perform{try store?.saveRecalls(recalls,enroll:enroll)}}
    func saveVocabulary(_ recalls: [RecallExercise], enroll: Bool) {
        guard !recalls.isEmpty else { return }
        perform { try store?.saveRecalls(recalls, enroll: enroll, kind: .vocabulary) }
    }
    func refreshToolbox(snapshot:CourseSnapshot,courseID:String)async {
        guard items.contains(where:{$0.kind=="toolbox" && $0.source?.courseID==courseID}) else{return}
        do {
            let catalog=try await ToolboxCatalogCache.shared.catalog(snapshot)
            try Task.checkCancellation()
            saveToolboxRecalls(catalog.cards.flatMap{$0.recalls(courseID:courseID)},enroll:false)
        }catch is CancellationError{}catch{issue=error.localizedDescription}
    }
    func saveChoices(_ records: [ChoicePracticeRecord], source: StudySource) {
        do {
            guard let store else { throw CocoaError(.fileReadUnknown) }
            if try store.saveChoices(records, source: source, includeNewMistakes: settings.automaticMistakes) {
                items = store.items
            }
        } catch { issue = error.localizedDescription }
    }
    func markChoicesDiscussed(_ ids: Set<UUID>) {
        do {
            guard let store else { throw CocoaError(.fileReadUnknown) }
            try store.markChoicesDiscussed(ids)
            items = store.items
        } catch { issue = error.localizedDescription }
    }

    @discardableResult
    func resetChoices(courseID: String, path: String, kind: String? = nil) -> Int {
        guard let store else { return 0 }
        do {
            let count = try store.resetChoices(courseID: courseID, path: path, kind: kind)
            items = store.items
            issue = nil
            return count
        } catch {
            issue = error.localizedDescription
            return 0
        }
    }
    func captureCheckpoint(_ location:CheckpointLocation,courseID:String) {
        guard settings.automaticMistakes else {return}
        perform {
            guard let store else {throw CocoaError(.fileReadUnknown)}
            let question=location.question
            let options=question.options.map {
                ChoiceOption(id:$0.id,text:$0.text,feedback:$0.feedback.isEmpty ? nil : $0.feedback)
            }
            func optionLabel(at position:Int,id:String)->String {
                let upper=id.uppercased()
                if upper.count == 1, let scalar=upper.unicodeScalars.first, (65...70).contains(Int(scalar.value)) { return upper }
                return String(UnicodeScalar(65+min(max(position,0),25))!)
            }
            let optionLines=options.enumerated().map { position, option in
                optionLabel(at:position,id:option.id)+". "+option.text
            }
            let stem=question.stem+"\n\n"+optionLines.joined(separator:"\n\n")
            let correctLabels=question.correct.map { id in
                if let position=options.firstIndex(where:{$0.id==id}) { return optionLabel(at:position,id:id) }
                return id
            }
            let answer="正确选项："+correctLabels.joined(separator:", ")+"\n\n"+question.explanation
            let record=ChoicePracticeRecord(id:question.id,
                                            label:question.concept.isEmpty ? "选择题" : question.concept,
                                            question:stem,answer:answer,correct:question.correct,attempts:[],
                                            options:options,
                                            explanation:question.explanation.isEmpty ? nil : question.explanation,
                                            concept:question.concept.isEmpty ? nil : question.concept,
                                            kind:question.type == .multiple ? ChoicePracticeKind.multiple : ChoicePracticeKind.single)
            let source=StudySource(courseID:courseID,kind:location.kind.rawValue,path:location.path,anchor:question.id)
            try store.saveChoices([record],source:source,includeNewMistakes:true)
        }
    }
    func recordChoiceAttempt(_ item: PracticeItem, selected: [String], correct: Bool, errorTag: String? = nil) {
        perform {
            guard let store else { throw CocoaError(.fileReadUnknown) }
            try store.recordChoiceAttempt(item.id, selected: selected, correct: correct, errorTag: errorTag)
        }
    }
    func updateLastChoiceErrorTag(_ item: PracticeItem, tag: String?) {
        perform {
            guard let store else { throw CocoaError(.fileReadUnknown) }
            try store.updateLastChoiceErrorTag(item.id, tag: tag)
        }
    }
    func captureKnowledge(id:String,title:String,body:String,courseID:String) {
        perform {
            guard let store else {throw CocoaError(.fileReadUnknown)}
            let key=try store.capture(title:title,question:"请回忆“"+title+"”的定义、适用条件，并举一个例子。",answer:body,source:StudySource(courseID:courseID,kind:"glossary",path:id),kind:"knowledge")
            try store.update(key){$0.scheduled=true}
        }
    }
    nonisolated func userNotificationCenter(_ center:UNUserNotificationCenter,didReceive response:UNNotificationResponse,withCompletionHandler completionHandler:@escaping()->Void) {
        if let value = response.notification.request.content.userInfo[AssistantBackgroundTasks.notificationKey] as? String,
           let destination = try? JSONDecoder().decode(AssistantTaskDestination.self, from: Data(value.utf8)) {
            Task { @MainActor in AssistantBackgroundTasks.shared.notificationDestination = destination }
        }
        if response.notification.request.content.userInfo["practice"] as? Bool == true {Task{@MainActor in if let value=response.notification.request.content.userInfo["questionID"] as? String,let id=UUID(uuidString:value),self.items.contains(where:{$0.id==id}) {self.onOpenQuestion?(id)}else{self.onOpen?()}}}
        let reminder = WeeklyPracticeWorkspace.reminderID
        if response.notification.request.identifier == reminder ||
            response.notification.request.content.userInfo[reminder] != nil {
            let id = (response.notification.request.content.userInfo[reminder] as? String).flatMap(UUID.init(uuidString:))
            Task { @MainActor in
                NotificationCenter.default.post(name: Notification.Name(reminder), object: id)
            }
        }
        completionHandler()
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let visible = notification.request.content.userInfo[AssistantBackgroundTasks.notificationKey] != nil
            || notification.request.identifier == WeeklyPracticeWorkspace.reminderID
            || notification.request.content.userInfo[WeeklyPracticeWorkspace.reminderID] != nil
        completionHandler(visible ? [.banner, .list, .sound] : [])
    }

    func refresh(){reschedule()}
    func capture(_ question:StudyQuestion,mistake:Bool) {
        perform {
            guard let store else {throw CocoaError(.fileReadUnknown)}
            let id=try store.capture(title:question.label,question:question.question,answer:question.answer,source:question.source)
            try store.update(id){if mistake {$0.mistake=true;$0.scheduled=true} else {$0.favorite.toggle()}}
        }
    }
    @discardableResult
    func scheduleForReview(_ drafts: [PracticeReviewDraft]) -> Int {
        var scheduled = 0
        perform {
            guard let store else { throw CocoaError(.fileReadUnknown) }
            let now = Date()
            for draft in drafts {
                let id = try store.capture(title: draft.title, question: draft.question,
                                           answer: draft.answer, source: draft.source)
                try store.update(id) { item in
                    item.scheduled = true
                    item.removed = nil
                    if item.card.due > now { item.card.due = now }
                }
                scheduled += 1
            }
        }
        return scheduled
    }
    func editQuestion(_ question:StudyQuestion,change:(inout PracticeItem)->Void){perform{
        guard let store else {throw CocoaError(.fileReadUnknown)}
        let id=try store.capture(title:question.label,question:question.question,answer:question.answer,source:question.source)
        try store.update(id,change:change)
    }}
    func update(_ item:PracticeItem,change:(inout PracticeItem)->Void){perform{try store?.update(item.id,change:change)}}
    func removeFromReview(_ item:PracticeItem){perform{try store?.removeFromReview(item.id)}}
    func restoreReview(_ item:PracticeItem){perform{try store?.restoreReview(item.id)}}
    func removeExerciseFromReview(_ item:PracticeItem){perform{
        guard let source=item.source else {return}
        try store?.removeFromReview(courseID:source.courseID,path:source.path)
    }}
    func addGenerated(_ items:[AIStudyItemDraft],source:StudySource?) {
        perform {
            guard let store else {throw CocoaError(.fileReadUnknown)}
            for item in items {
                let id=try store.capture(title:item.title,question:item.question,answer:item.answer,source:source,kind:item.kind)
                try store.update(id){$0.scheduled=true}
            }
        }
    }
    func grade(_ item:PracticeItem,_ grade:Int){perform{try store?.review(item.id,grade:grade,now:Date(),evidence:item.subject == .general ? session?.evidence : nil)}}
    func begin(_ id: UUID, ids: [UUID]? = nil) {
        guard session?.current != id else { return }
        let tail = items.filter { $0.subject == .general && $0.scheduled && $0.card.due <= Date() && $0.id != id }.sorted { $0.card.due < $1.card.due }
        let remaining = (ids ?? tail.map(\.id)).filter { $0 != id }
        perform { try store?.startSession(ids: Array(([id] + remaining).prefix(settings.dailyLimit))) }
    }
    func beginVocabulary(_ recalls: [RecallExercise]) {
        perform {
            guard let store, !recalls.isEmpty else { return }
            let courseKey = recalls.first?.source.courseKey
            try store.saveRecalls(recalls, enroll: true, kind: .vocabulary)
            let byAnchor = Dictionary(store.items.compactMap { item -> (String, UUID)? in
                guard item.subject == .english, let origin = item.source, origin.courseKey == courseKey else { return nil }
                return (origin.anchor, item.id)
            }, uniquingKeysWith: { first, _ in first })
            let ids = recalls.compactMap { byAnchor[$0.source.anchor] }
            if !ids.isEmpty { try store.startSession(ids: ids, passes: EnglishReviewPolicy.passesPerSession) }
        }
    }
    func beginDueVocabulary(now: Date = .now) {
        guard englishSession?.current == nil else { return }
        let ids = store?.due(now: now, subject: .english).map(\.id) ?? []
        guard !ids.isEmpty else { return }
        perform { try store?.startSession(ids: ids, passes: EnglishReviewPolicy.passesPerSession) }
    }
    func configureEnglish(_ settings: EnglishReviewSettings) { perform { try store?.configureEnglish(settings) } }
    func chooseVocabularyMeaning(_ meaning: String, for id: UUID) {
        perform { try store?.revealVocabularyChoice(meaning, for: id) }
    }
    func reveal(_ visible: Bool, subject: PracticeSubject = .general) { perform { try store?.revealSession(visible, subject: subject) } }
    func deferCurrent(subject: PracticeSubject = .general) { perform { try store?.deferCurrent(subject: subject) } }
    func goBack(subject: PracticeSubject = .general) { perform { try store?.goBack(subject: subject) } }
    func resumeCurrent(subject: PracticeSubject = .general) { perform { try store?.resumeCurrent(subject: subject) } }
    func saveEvidence(_ evidence: ReviewEvidence) { perform { try store?.saveEvidence(evidence) } }
    func undo(_ item:PracticeItem){perform{try store?.undoReview(item.id)}}
    func configure(_ settings:PracticeSettings){perform{try store?.configure(settings)}}
    func summary()->String {store?.summary(now:Date()) ?? "无法读取学习记录"}
    func authorize() async {
        do {
            let granted=try await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound,.badge])
            var updated=settings;updated.reminders=granted;configure(updated)
            if !granted {issue="通知未开启，仍可在今日复习中学习。"}
        }catch{issue=error.localizedDescription}
    }
    private func perform(_ operation:() throws->Void){do{guard store != nil else {throw CocoaError(.fileReadUnknown)};try operation();issue=nil;reload();reschedule()}catch{issue=error.localizedDescription}}
    private func reload(){items=store?.items ?? [];settings=store?.settings ?? PracticeSettings();session=store?.session;englishSession=store?.englishSession;englishSettings=store?.englishSettings ?? EnglishReviewSettings()}
    private func reschedule(){
        let settings=settings,items=items
        notificationTask?.cancel()
        notificationTask=Task {
            let generation=UUID().uuidString
            let center=UNUserNotificationCenter.current()
            let existing=await center.pendingNotificationRequests()
            guard !Task.isCancelled else {return}
            center.removePendingNotificationRequests(withIdentifiers:existing.filter{$0.identifier.hasPrefix("practice-")}.map(\.identifier))
            guard settings.reminders else {return}
            let permission=await center.notificationSettings()
            guard permission.authorizationStatus == .authorized || permission.authorizationStatus == .provisional else {return}
            let calendar=Calendar.current,now=Date()
            for offset in 0..<14 {
                guard let day=calendar.date(byAdding:.day,value:offset,to:now),let time=calendar.date(bySettingHour:settings.hour,minute:settings.minute,second:0,of:day),time>now else {continue}
                let due = items.filter {
                    $0.scheduled && ($0.subject == .general || !$0.reviews.isEmpty)
                        && EnglishReviewPolicy.eligibleDate(for: $0, calendar: calendar) <= time
                }.sorted {
                    EnglishReviewPolicy.eligibleDate(for: $0, calendar: calendar) < EnglishReviewPolicy.eligibleDate(for: $1, calendar: calendar)
                }
                guard !due.isEmpty else {continue}
                let content=UNMutableNotificationContent();content.title="今日复习";content.sound = .default
                content.body = settings.preview ? String(NotificationPreview.text(due[0].question).prefix(100))
                    : (due[0].subject == .english ? "有到期词条，打开知序开始英语复习。" : "有待复习的题目与知识点，打开知序开始回忆。")
                content.userInfo=["practice":true,"questionID":due[0].id.uuidString]
                let trigger=UNCalendarNotificationTrigger(dateMatching:calendar.dateComponents([.year,.month,.day,.hour,.minute],from:time),repeats:false)
                let identifier="practice-"+generation+"-\(offset)"
                guard !Task.isCancelled else {return}
                do {
                    try await center.add(UNNotificationRequest(identifier:identifier,content:content,trigger:trigger))
                    if Task.isCancelled {center.removePendingNotificationRequests(withIdentifiers:[identifier]);return}
                }catch{issue=error.localizedDescription}
            }
        }
    }
}
