import SwiftUI
import UIKit

enum ApprovalMode: String, CaseIterable, Identifiable {
    case ask, rules = "ai", all
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ask: return "需要批准"
        case .rules: return "按规则自动批准"
        case .all: return "完全批准"
        }
    }
    var detail: String {
        switch self {
        case .ask: return "修改、删除和批量创建前询问你。"
        case .rules: return "按固定安全规则自动批准；删除多条、批量创建超过 20 条等高风险操作仍会询问。"
        case .all: return "不再询问，所有操作直接执行。"
        }
    }
    static var current: ApprovalMode {
        ApprovalMode(rawValue: UserDefaults.standard.string(forKey: "agentApprovalMode") ?? "") ?? .ask
    }
}

enum ApprovalKind {
    case create, modify, delete, bulkCreate
}

struct ApprovalOperation: Identifiable {
    let id = UUID()
    let kind: ApprovalKind
    let title: String
    let detail: String
    let count: Int
}

@MainActor final class ApprovalDecision {
    private var value:Bool?
    private var continuation:CheckedContinuation<Bool,Never>?
    func wait(onCancel:@escaping @MainActor @Sendable ()->Void)async->Bool {
        await withTaskCancellationHandler {
            await withCheckedContinuation{continuation in
                if let value{continuation.resume(returning:value);return}
                self.continuation=continuation
                if Task.isCancelled,resolve(false){onCancel()}
            }
        } onCancel: {
            Task{@MainActor in if self.resolve(false){onCancel()}}
        }
    }
    @discardableResult func resolve(_ approved:Bool)->Bool {
        guard value==nil else{return false}
        value=approved;continuation?.resume(returning:approved);continuation=nil;return true
    }
}

@MainActor
final class ApprovalCenter {
    static let shared = ApprovalCenter()
    struct AgentRequest {
        let conversationID: UUID
        let onPrompt: @MainActor (String) -> Void
    }
    @TaskLocal static var agentRequest: AgentRequest?
    private var window: UIWindow?
    private weak var previousKeyWindow: UIWindow?
    private var decision:ApprovalDecision?
    private var operationID:UUID?
    private var pendingAgent: (conversationID: UUID, operation: ApprovalOperation)?

    func request(_ operation: ApprovalOperation) async -> Bool {
        guard !Task.isCancelled else{return false}
        let mode = ApprovalMode.current
        let approved: Bool
        switch mode {
        case .all:
            approved = true
        case .rules:
            if ApprovalRulePolicy.approves(operation) {
                approved = true
            } else {
                approved = await present(operation)
            }
        case .ask:
            approved = await present(operation)
        }
        record(operation, mode: mode, approved: approved)
        return approved
    }

    private func present(_ operation: ApprovalOperation) async -> Bool {
        guard decision == nil, !Task.isCancelled else { return false }
        let decision = ApprovalDecision()
        self.decision = decision
        operationID = operation.id
        if let agentRequest = Self.agentRequest {
            pendingAgent = (agentRequest.conversationID, operation)
            agentRequest.onPrompt(operation.title)
            showPendingAgentApproval()
        } else if !show(operation) {
            resolve(false, id: operation.id)
        }
        return await decision.wait { [weak self] in self?.resolve(false, id: operation.id) }
    }

    func showPendingAgentApproval() {
        guard window == nil, let pendingAgent,
              AssistantBackgroundTasks.shared.visibleAgentID == pendingAgent.conversationID else { return }
        _ = show(pendingAgent.operation, activeOnly: true)
    }

    private func show(_ operation: ApprovalOperation, activeOnly: Bool = false) -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: {
            $0.activationState == .foregroundActive || (!activeOnly && $0.activationState == .foregroundInactive)
        }) else { return false }
        scene.windows.first(where: \.isKeyWindow)?.endEditing(true)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.backgroundColor = UIColor.black.withAlphaComponent(0.28)
        let host = UIHostingController(rootView: ApprovalPromptView(operation: operation) { [weak self] approved in
            self?.resolve(approved, id: operation.id)
        })
        host.view.backgroundColor = .clear
        window.rootViewController = host
        previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        window.makeKeyAndVisible()
        self.window = window
        return true
    }

    private func resolve(_ approved:Bool,id:UUID) {
        guard operationID==id else{return}
        decision?.resolve(approved);decision=nil;operationID=nil;pendingAgent=nil
        window?.isHidden=true;window=nil
        previousKeyWindow?.makeKey();previousKeyWindow=nil
    }

    private func record(_ operation: ApprovalOperation, mode: ApprovalMode, approved: Bool) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = support.appendingPathComponent("LearningReader/Approvals", isDirectory: true)
        let url = directory.appendingPathComponent("log.jsonl")
        let entry: [String: Any] = [
            "date": ISO8601DateFormatter().string(from: Date()),
            "mode": mode.rawValue,
            "modeTitle": mode.title,
            "kind": String(describing: operation.kind),
            "title": operation.title,
            "count": operation.count,
            "approved": approved
        ]
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys])
            if FileManager.default.fileExists(atPath: url.path) {
                let handle = try FileHandle(forWritingTo: url)
                try handle.seekToEnd()
                try handle.write(contentsOf: data + Data("\n".utf8))
                try handle.close()
            } else {
                try (data + Data("\n".utf8)).write(to: url, options: .atomic)
            }
        } catch {}
    }
}

enum ApprovalRulePolicy {
    static func approves(_ operation: ApprovalOperation) -> Bool {
        switch operation.kind {
        case .create, .modify:
            return true
        case .delete:
            return operation.count <= 1
        case .bulkCreate:
            return operation.count <= 20
        }
    }
}

private struct ApprovalPromptView: View {
    let operation: ApprovalOperation
    let onDecision: (Bool) -> Void

    var body:some View {
        GeometryReader{geometry in
            VStack(spacing:16){
                HStack(alignment:.top){
                    Label(operation.title,systemImage:icon).font(.headline)
                    Spacer(minLength:8)
                    Button{onDecision(false)}label:{Image(systemName:"xmark.circle.fill").font(.title2)}
                        .accessibilityLabel("取消本次操作")
                }
                MarkdownContentView(markdown:operation.detail)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                HStack(spacing:12){
                    Button("拒绝",role:.destructive){onDecision(false)}.buttonStyle(.bordered)
                    Spacer()
                    Button("允许"){onDecision(true)}.buttonStyle(.borderedProminent)
                }.fixedSize(horizontal:false,vertical:true)
            }
            .padding(20)
            .frame(width:max(0,min(520,geometry.size.width-24)),height:max(0,min(640,geometry.size.height-24)))
            .background(.regularMaterial,in:RoundedRectangle(cornerRadius:24,style:.continuous))
            .frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }

    private var icon: String {
        switch operation.kind {
        case .create: return "plus.circle"
        case .modify: return "pencil"
        case .delete: return "trash"
        case .bulkCreate: return "doc.on.doc"
        }
    }
}
