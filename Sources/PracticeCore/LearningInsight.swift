import Foundation

public struct LearningInsight: Equatable, Sendable {
    public struct Topic: Identifiable, Equatable, Sendable {
        public let id:String
        public let title:String
        public let courseID:String
        public let path:String
        public let total:Int
        public let reviewed:Int
        public let due:Int
        public let weak:Int
        public let evidenceCount:Int
        public let averageHintLevel:Double?
        public let firstStepIndependentRate:Double?
        public let lastReviewed:Date?
    }
    public let dueCount:Int
    public let weakCount:Int
    public let topics:[Topic]
    public let next:Topic?

    public static func make(items:[PracticeItem],now:Date=Date())->Self {
        var groups:[String:[PracticeItem]]=[:]
        for item in items {
            let courseID=item.source?.courseID ?? "",path=item.source?.path ?? ""
            let key=courseID+":"+path
            groups[key,default:[]].append(item)
        }
        let topics=groups.map { key,items in
            let first=items[0],courseID=first.source?.courseID ?? "",path=first.source?.path ?? ""
            let reviews=items.flatMap(\.reviews)
            let evidence=reviews.compactMap(\.evidence)
            let hints=evidence.compactMap(\.hintLevel),independent=evidence.compactMap(\.firstStepIndependent)
            let reviewed=items.filter{!$0.reviews.isEmpty}.count
            let due=items.filter{$0.scheduled && $0.card.due<=now}.count
            let weak=items.filter{item in
                item.mistake || item.reviews.last?.grade == 1 || item.reviews.last?.evidence?.resultCorrect == false
            }.count
            return Topic(id:key,title:path.isEmpty ? "本地题目":path,courseID:courseID,path:path,total:items.count,reviewed:reviewed,due:due,weak:weak,evidenceCount:evidence.count,averageHintLevel:hints.isEmpty ? nil:Double(hints.reduce(0,+))/Double(hints.count),firstStepIndependentRate:independent.isEmpty ? nil:Double(independent.filter{$0}.count)/Double(independent.count),lastReviewed:reviews.map(\.date).max())
        }.sorted { a,b in
            if a.due != b.due{return a.due>b.due}
            if a.weak != b.weak{return a.weak>b.weak}
            if a.reviewed != b.reviewed{return a.reviewed<b.reviewed}
            return (a.lastReviewed ?? .distantPast)<(b.lastReviewed ?? .distantPast)
        }
        return .init(dueCount:topics.reduce(0){$0+$1.due},weakCount:topics.reduce(0){$0+$1.weak},topics:topics,next:topics.first{$0.due>0} ?? topics.first{$0.weak>0} ?? topics.first{$0.reviewed==0} ?? topics.first)
    }
}
