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

@MainActor
final class ApprovalCenter {
    static let shared = ApprovalCenter()
    private var window: UIWindow?
    private weak var previousKeyWindow: UIWindow?
    private var continuation: CheckedContinuation<Bool, Never>?
    private var active = false

    func request(_ operation: ApprovalOperation) async -> Bool {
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
        guard !active else { return false }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }) else { return false }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            active = true
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            window.backgroundColor = UIColor.black.withAlphaComponent(0.28)
            let host = UIHostingController(rootView: ApprovalPromptView(operation: operation) { [weak self] approved in
                self?.resolve(approved)
            })
            host.view.backgroundColor = .clear
            window.rootViewController = host
            previousKeyWindow = scene.windows.first(where: { $0.isKeyWindow })
            window.makeKeyAndVisible()
            self.window = window
        }
    }

    private func resolve(_ approved: Bool) {
        continuation?.resume(returning: approved)
        continuation = nil
        active = false
        window?.isHidden = true
        previousKeyWindow?.makeKey()
        previousKeyWindow = nil
        window = nil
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

    var body: some View {
        ZStack {
            Color.clear.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                Label(operation.title, systemImage: icon)
                    .font(.headline)
                Text(operation.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    Button("拒绝", role: .destructive) { onDecision(false) }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button("允许") { onDecision(true) }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(24)
            .frame(maxWidth: 420)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 30, y: 12)
            .padding(32)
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
