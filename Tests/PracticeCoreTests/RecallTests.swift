import XCTest
import AICore
@testable import PracticeCore
final class RecallTests:XCTestCase {
    func testStableIdentityPreservesScheduleReviewsNotesAndPause()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString);defer{try? FileManager.default.removeItem(at:root)}
        let store=try PracticeStore(url:root.appendingPathComponent("practice.json"))
        let source=StudySource(courseID:"course",kind:"toolbox",path:"C-01",anchor:"signals")
        let first=RecallExercise(title:"识别",question:"问",answer:"答",source:source)
        try store.saveRecalls([first],enroll:false);XCTAssertTrue(store.items.isEmpty)
        try store.saveRecalls([first],enroll:true)
        let id=try XCTUnwrap(store.items.first?.id)
        try store.update(id){$0.notes="笔记";$0.favorite=true}
        try store.review(id,grade:3,now:Date())
        let due=try XCTUnwrap(store.items.first?.card.due)
        try store.update(id){$0.scheduled=false}
        try store.saveRecalls([.init(title:"新标题",question:"新问",answer:"新答",source:source)],enroll:false)
        XCTAssertEqual(store.items.count,1);XCTAssertEqual(store.items.first?.id,id);XCTAssertEqual(store.items.first?.notes,"笔记")
        XCTAssertEqual(store.items.first?.reviews.count,1);XCTAssertEqual(store.items.first?.card.due,due);XCTAssertFalse(store.items[0].scheduled)
        try store.saveRecalls([first],enroll:true);XCTAssertTrue(store.items[0].scheduled);XCTAssertEqual(store.items[0].card.due,due)
    }
}
extension RecallTests {
    func testSeparateCoursesAndModesAndAtomicInvalidBatch()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString);defer{try? FileManager.default.removeItem(at:root)}
        let store=try PracticeStore(url:root.appendingPathComponent("library.json"))
        func draft(_ course:String,_ mode:String,_ answer:String="答案")->RecallExercise{.init(title:"方法",question:"问题",answer:answer,source:StudySource(courseID:course,kind:"toolbox",path:"C-01",anchor:mode))}
        XCTAssertThrowsError(try store.saveRecalls([draft("A","signals"),draft("A","conditions","")],enroll:true))
        XCTAssertTrue(store.items.isEmpty)
        try store.saveRecalls([draft("A","signals"),draft("A","conditions"),draft("B","signals")],enroll:true)
        XCTAssertEqual(store.items.count,3)
        try store.saveRecalls([draft("A","signals","更新")],enroll:false)
        XCTAssertEqual(store.items.filter{$0.answer=="更新"}.count,1)
        XCTAssertEqual(store.items.first{$0.source?.courseID=="B"}?.answer,"答案")
    }
}
