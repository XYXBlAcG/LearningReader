import BackgroundTasks
import SwiftUI
import UIKit
import UserNotifications

struct AssistantTaskDestination: Codable, Equatable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case ask, agent, weeklyPaper
        var title: String {
            switch self {
            case .ask: "问 AI"
            case .agent: "Agent"
            case .weeklyPaper: "周日自习卷"
            }
        }
    }
    let kind: Kind
    let id: UUID
}

@MainActor
final class AssistantBackgroundTasks: ObservableObject {
    static let shared = AssistantBackgroundTasks()
    nonisolated static let notificationKey = "assistantTask"
    nonisolated static let notificationPreference = "assistantTaskNotifications"

    struct Activity: Identifiable, Equatable {
        enum State: String { case running = "运行中", approval = "等待批准", complete = "已完成", interrupted = "已中断" }
        let id: UUID
        let destination: AssistantTaskDestination
        var state: State
        var label: String { destination.kind.title + " · " + state.rawValue }
    }

    private struct Lease {
        let identifier: String
        let expire: @MainActor () -> Void
        var fallback: UIBackgroundTaskIdentifier = .invalid
        var task: BGTask?
        var expired = false
    }

    @Published private(set) var activities: [Activity] = []
    @Published var notificationDestination: AssistantTaskDestination?
    var visibleAgentID: UUID?
    var visibleKind: AssistantTaskDestination.Kind?
    private var leases: [UUID: Lease] = [:]
    private var prefix: String { (Bundle.main.bundleIdentifier ?? "chatgpt.nice114514.MathLearning") + ".assistant." }

    func begin(_ id: UUID, destination: AssistantTaskDestination, expire: @escaping @MainActor () -> Void) {
        guard leases[id] == nil else { return }
        activities.removeAll { $0.destination == destination }
        activities.insert(.init(id: id, destination: destination, state: .running), at: 0)
        let identifier = prefix + id.uuidString
        leases[id] = Lease(identifier: identifier, expire: expire)
        if #available(iOS 26.0, *), UIApplication.shared.applicationState != .background {
            let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
                Task { @MainActor in self.attach(task, to: id) }
            }
            if registered {
                let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: "知序 · " + destination.kind.title, subtitle: "正在处理")
                request.strategy = .fail
                do { try BGTaskScheduler.shared.submit(request); return }
                catch { }
            }
        }
        leases[id]?.fallback = UIApplication.shared.beginBackgroundTask(withName: destination.kind.title) {
            Task { @MainActor in self.expire(id) }
        }
    }

    @available(iOS 26.0, *)
    private func attach(_ task: BGTask, to id: UUID) {
        guard let task = task as? BGContinuedProcessingTask, leases[id] != nil else {
            task.setTaskCompleted(success: false)
            return
        }
        leases[id]?.task = task
        task.progress.totalUnitCount = 100
        task.expirationHandler = { Task { @MainActor in self.expire(id) } }
    }

    func progress(_ id: UUID, units: Int) {
        if #available(iOS 26.0, *), let task = leases[id]?.task as? BGContinuedProcessingTask {
            task.progress.completedUnitCount = max(task.progress.completedUnitCount, Int64(min(99, units)))
        }
    }

    func awaitingApproval(_ id: UUID, _ waiting: Bool) {
        guard let index = activities.firstIndex(where: { $0.id == id }) else { return }
        let state: Activity.State = waiting ? .approval : .running
        guard activities[index].state != state else { return }
        activities[index].state = state
        if waiting { notify(activities[index]) }
        else { clearApprovalNotification(id) }
    }

    func finish(_ id: UUID, success: Bool, cancelled: Bool = false) {
        guard let lease = leases.removeValue(forKey: id) else { return }
        if lease.fallback != .invalid { UIApplication.shared.endBackgroundTask(lease.fallback) }
        if let task = lease.task {
            if #available(iOS 26.0, *), let task = task as? BGContinuedProcessingTask, success {
                task.progress.completedUnitCount = task.progress.totalUnitCount
            }
            task.setTaskCompleted(success: success)
        }
        else if #available(iOS 26.0, *) { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: lease.identifier) }
        guard let index = activities.firstIndex(where: { $0.id == id }) else { return }
        clearApprovalNotification(id)
        if cancelled && !lease.expired { activities.remove(at: index); return }
        activities[index].state = success ? .complete : .interrupted
        let activity = activities[index]
        activities.removeAll { $0.id != id && $0.destination.kind == activity.destination.kind && ($0.state == .complete || $0.state == .interrupted) }
        notify(activity)
    }

    func acknowledge(_ destination: AssistantTaskDestination) {
        activities.removeAll { $0.destination == destination && ($0.state == .complete || $0.state == .interrupted) }
    }

    private func expire(_ id: UUID) {
        guard let lease = leases[id] else { return }
        leases[id]?.expired = true
        lease.expire()
        finish(id, success: false)
    }

    private func clearApprovalNotification(_ id: UUID) {
        let identifier = "assistant-\(id)-approval"
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier])
    }

    private func notify(_ activity: Activity) {
        guard UserDefaults.standard.bool(forKey: Self.notificationPreference),
              UIApplication.shared.applicationState != .active || visibleKind != activity.destination.kind,
              let data = try? JSONEncoder().encode(activity.destination) else { return }
        let content = UNMutableNotificationContent()
        content.title = activity.label
        content.body = activity.state == .approval ? "打开知序查看请求" : "打开知序查看任务结果"
        content.sound = .default
        content.userInfo[Self.notificationKey] = String(decoding: data, as: UTF8.self)
        let identifier = "assistant-\(activity.id)-\(activity.state == .approval ? "approval" : "result")"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }
}
