import XCTest
@testable import LearningReader

final class ApprovalDecisionTests:XCTestCase {
    @MainActor func testCancellationEndsWaitingAndCannotResolveTwice()async throws {
        let decision=ApprovalDecision()
        var cancelled=0
        let task=Task{@MainActor in await decision.wait{cancelled+=1}}
        await Task.yield();task.cancel()
        let result=await task.value
        XCTAssertFalse(result)
        XCTAssertEqual(cancelled,1)
        XCTAssertFalse(decision.resolve(true))
    }
    @MainActor func testApprovalResolvesOnlyOnce()async {
        let decision=ApprovalDecision()
        let task=Task{@MainActor in await decision.wait{}}
        await Task.yield()
        XCTAssertTrue(decision.resolve(true));XCTAssertFalse(decision.resolve(false))
        let result=await task.value
        XCTAssertTrue(result)
    }
}
