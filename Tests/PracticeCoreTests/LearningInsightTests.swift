import XCTest
import AICore
@testable import PracticeCore

final class LearningInsightTests:XCTestCase {
    func testEvidenceSeparatesWeakAndDueTopicsWithoutMasteryScore() throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:url)}
        let store=try PracticeStore(url:url)
        let first=try store.capture(title:"题A",question:"求导",answer:"答案",source:StudySource(courseID:"c",kind:"exercise",path:"a.md"))
        let second=try store.capture(title:"题B",question:"积分",answer:"答案",source:StudySource(courseID:"c",kind:"exercise",path:"b.md"))
        try store.update(first){$0.scheduled=true}
        try store.update(second){$0.scheduled=true;$0.mistake=true}
        let now=Date(timeIntervalSince1970:2_000_000_000)
        try store.review(first,grade:3,now:now,evidence:ReviewEvidence(firstStepIndependent:true,hintLevel:0,resultCorrect:true))
        try store.review(second,grade:1,now:now,evidence:ReviewEvidence(firstStepIndependent:false,hintLevel:2,resultCorrect:false))
        let insight=LearningInsight.make(items:store.items,now:now.addingTimeInterval(365*24*3600))
        XCTAssertEqual(insight.dueCount,2)
        XCTAssertEqual(insight.weakCount,1)
        XCTAssertEqual(insight.topics.count,2)
        let weak=try XCTUnwrap(insight.topics.first{$0.path=="b.md"})
        XCTAssertEqual(weak.weak,1);XCTAssertEqual(weak.averageHintLevel,2);XCTAssertEqual(weak.firstStepIndependentRate,0)
        XCTAssertEqual(insight.next?.path,"b.md")
    }

    func testConceptEvidenceUsesKnowledgeCards() throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:url)}
        let store=try PracticeStore(url:url)
        let id=try store.capture(title:"一致连续",question:"定义",answer:"连续性的加强",source:StudySource(courseID:"c",kind:"note",path:"a.md"),kind:"knowledge")
        try store.update(id){$0.mistake=true}
        let now=Date(timeIntervalSince1970:2_000_000_000)
        try store.review(id,grade:1,now:now,evidence:ReviewEvidence(firstStepIndependent:false,hintLevel:3,resultCorrect:false))
        let insight=LearningInsight.make(items:store.items,now:now)
        XCTAssertEqual(insight.concepts.count,1)
        XCTAssertEqual(insight.concepts.first?.title,"一致连续")
        XCTAssertEqual(insight.concepts.first?.reviewCount,1)
        XCTAssertEqual(insight.concepts.first?.evidenceCount,1)
        XCTAssertEqual(insight.nextConcept?.title,"一致连续")
    }

    func testEmptyPracticeHasNoNextTopic() {
        let insight=LearningInsight.make(items:[])
        XCTAssertEqual(insight.dueCount,0);XCTAssertEqual(insight.weakCount,0);XCTAssertTrue(insight.topics.isEmpty);XCTAssertNil(insight.next)
    }
}
