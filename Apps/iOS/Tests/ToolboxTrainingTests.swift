import XCTest
import LearningCore
import PracticeCore
import AICore
@testable import LearningReader
final class ToolboxTrainingTests:XCTestCase {
    @MainActor func testThreeModesEnrolDeduplicatePauseAndRefresh()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString);defer{try? FileManager.default.removeItem(at:root)}
        let practice=PracticeWorkspace(storeURL:root.appendingPathComponent("library.json"))
        let data=Data(#"{"id":"C-01","name":"方法","tier":"A","subject":"数学","family":"M","card":"notes/a.md","cardHeading":"C-01 方法","anchor":"c-01","status":"ready"}"#.utf8)
        var card=try JSONDecoder().decode(ToolboxCard.self,from:data)
        card.body="### 识别信号\n看到和式\n### 前置条件\n连续\n### 报错清单\n不要乱换"
        let drafts=card.recalls(courseID:"course")
        XCTAssertEqual(drafts.count,3)
        XCTAssertEqual(Set(drafts.map(\.source.anchor)),Set(ToolboxRecallKind.allCases.map(\.rawValue)))
        XCTAssertTrue(drafts.allSatisfy{$0.source.path==card.id && $0.source.kind=="toolbox"})
        practice.saveToolboxRecalls(drafts,enroll:false);XCTAssertTrue(practice.items.isEmpty)
        practice.saveToolboxRecalls(drafts,enroll:true);XCTAssertNil(practice.issue);XCTAssertEqual(practice.items.count,3)
        let first=try XCTUnwrap(practice.items.first)
        practice.update(first){$0.scheduled=false;$0.notes="个人笔记"}
        card.body=card.body.replacingOccurrences(of:"看到和式",with:"新的识别信号")
        practice.saveToolboxRecalls(card.recalls(courseID:"course"),enroll:false)
        let updated=try XCTUnwrap(practice.items.first{$0.id==first.id})
        XCTAssertEqual(updated.notes,"个人笔记");XCTAssertFalse(updated.scheduled)
        XCTAssertEqual(practice.items.count,3)
        let restored=PracticeWorkspace(storeURL:root.appendingPathComponent("library.json"))
        XCTAssertEqual(restored.items.count,3);XCTAssertEqual(restored.items.first?.id,first.id)
        var source=StudySource(courseID:"course",kind:"exercise",path:"exercises/a.md",anchor:"study--3")
        source.questionNumber=3
        XCTAssertEqual(try JSONDecoder().decode(StudySource.self,from:JSONEncoder().encode(source)).questionNumber,3)
    }
}
