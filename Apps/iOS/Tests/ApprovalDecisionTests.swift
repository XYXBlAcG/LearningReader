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

    @MainActor func testApprovalScopeUsesExplicitFieldsAndSafeFallback() {
        let explicit = ApprovalOperation(kind: .create, title: "创建课程习题", detail: "正文", count: 1,
                                         target: "线性代数 · exercises/rank.md",
                                         action: "新建 1 个课程习题文件",
                                         impact: "仅在本地课程新增这个文件")
        XCTAssertEqual(explicit.scope, ApprovalScope(target: "线性代数 · exercises/rank.md",
                                                     action: "新建 1 个课程习题文件",
                                                     impact: "仅在本地课程新增这个文件"))
        let fallback = ApprovalOperation(kind: .delete, title: "删除笔记", detail: "", count: 2)
        XCTAssertEqual(fallback.scope.target, "2 项内容")
        XCTAssertEqual(fallback.scope.action, "删除笔记")
        XCTAssertTrue(fallback.scope.impact.contains("删除"))
    }

    @MainActor func testInlineApprovalPublishesResolvesAndInvokesCallback() async throws {
        let center = ApprovalCenter.shared
        let tasks = AssistantBackgroundTasks.shared
        let previousMode = UserDefaults.standard.string(forKey: "agentApprovalMode")
        let previousVisible = tasks.visibleAgentID
        UserDefaults.standard.set(ApprovalMode.ask.rawValue, forKey: "agentApprovalMode")
        let conversationID = UUID()
        let token = center.registerInlineHost(for: conversationID)
        defer {
            center.unregisterInlineHost(for: conversationID, token: token)
            tasks.visibleAgentID = previousVisible
            if let previousMode { UserDefaults.standard.set(previousMode, forKey: "agentApprovalMode") }
            else { UserDefaults.standard.removeObject(forKey: "agentApprovalMode") }
        }
        tasks.visibleAgentID = conversationID
        let operation = ApprovalOperation(kind: .create, title: "创建课程习题", detail: "正文", count: 1,
                                          target: "线性代数 · exercises/rank.md",
                                          action: "新建 1 个课程习题文件",
                                          impact: "仅在本地课程新增这个文件")
        var promptedTitle: String?
        var resolvedDecision: Bool?
        let request = ApprovalCenter.AgentRequest(conversationID: conversationID,
                                                  onPrompt: { promptedTitle = $0 },
                                                  onResolved: { resolvedDecision = $0 })
        let task = Task { @MainActor in
            await ApprovalCenter.$agentRequest.withValue(request) {
                await center.request(operation)
            }
        }
        for _ in 0..<200 {
            if center.inlineRequest?.operation.id == operation.id { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(promptedTitle, operation.title)
        XCTAssertEqual(center.inlineRequest?.operation.id, operation.id)
        XCTAssertEqual(center.inlineRequest?.operation.scope.target, operation.scope.target)
        XCTAssertNil(resolvedDecision)
        center.respond(to: operation.id, approved: true)
        XCTAssertNil(center.inlineRequest)
        let approved = await task.value
        XCTAssertTrue(approved)
        XCTAssertEqual(resolvedDecision, true)
        XCTAssertFalse(center.respond(to: operation.id, approved: false))
    }
}
