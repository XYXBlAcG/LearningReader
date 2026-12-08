import BackgroundTasks
import AICore
import Network
import SwiftUI
import UIKit
import UserNotifications

struct AssistantTaskDestination: Codable, Equatable, Hashable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable {
        case ask, agent, weeklyPaper, integralOCR, integralReview, englishReview, englishOCR, englishGeneration, explanation, classroom, classroomChat, studyItems, report, learningMemory
        var title: String {
            switch self {
            case .ask: "问 AI"
            case .agent: "Agent"
            case .weeklyPaper: "定时生成"
            case .integralOCR: "公式识别"
            case .integralReview: "积分 AI 复核"
            case .englishReview: "英语批改"
            case .englishOCR: "英语照片转写"
            case .englishGeneration: "生成英语试卷"
            case .explanation: "讲一讲"
            case .classroom: "课堂整理"
            case .classroomChat: "课堂问答"
            case .studyItems: "生成复习材料"
            case .report: "学习报告"
            case .learningMemory: "整理学习档案"
            }
        }
    }
    let kind: Kind
    let id: UUID
    var selection: Int? = nil
    var resultID: UUID? = nil
    var opensGeneratedPaper: Bool? = nil

    var activityDestination: Self {
        var destination = self
        destination.opensGeneratedPaper = nil
        return destination
    }
}

@MainActor
final class AssistantBackgroundTasks: ObservableObject {
    static let shared = AssistantBackgroundTasks()
    nonisolated static let notificationKey = "assistantTask"
    nonisolated static let notificationPreference = "assistantTaskNotifications"

    struct Activity: Identifiable, Equatable, Codable {
        enum State: String, Codable {
            case running = "运行中", approval = "等待批准", complete = "已完成"
            case waitingForNetwork = "等待网络", interrupted = "已中断", failed = "失败", cancelled = "已取消"

            var isActive: Bool { self == .running || self == .approval }
        }
        let id: UUID
        let destination: AssistantTaskDestination
        var state: State
        var detail: String?
        let startedAt: Date
        var seen = false
        var issue: String?
        var recoverable: Bool?
        var label: String { destination.kind.title + " · " + state.rawValue }
    }

    private struct Lease {
        let attempt: UUID
        let startedAt = Date()
        let identifier: String
        let expire: @MainActor () -> Void
        let cancel: (@MainActor () -> Void)?
        var fallback: UIBackgroundTaskIdentifier = .invalid
        var task: BGTask?
        var expired = false
    }

    @Published private(set) var activities: [Activity] = [] {
        didSet { save() }
    }
    @Published private(set) var storageIssue: String?
    @Published var notificationDestination: AssistantTaskDestination?
    var visibleAgentID: UUID?
    var visibleAskID: UUID?
    var visibleKind: AssistantTaskDestination.Kind?
    private var leases: [UUID: Lease] = [:]
    private let directory: URL
    private var file: URL { directory.appendingPathComponent("activities.json") }
    private var canSave = true
    private var resumeHandler: (@MainActor (Activity, AssistantResumeInput?) async throws -> Bool)?
    private var monitor: NWPathMonitor?
    private var online: Bool?
    private var retryBudgets: Set<UUID> = []
    private var reconnectTask: Task<Void, Never>?
    @Published private var resuming: Set<UUID> = []
    private var resultHosts: [UUID] = []
    var hasResultHost: Bool { !resultHosts.isEmpty }
    private var prefix: String { (Bundle.main.bundleIdentifier ?? "chatgpt.nice114514.MathLearning") + ".assistant." }

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("LearningReader/AssistantTasks")) {
        self.directory = directory
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            activities = try JSONDecoder().decode([Activity].self, from: Data(contentsOf: file)).map {
                var value = $0
                if value.state.isActive { value.state = .interrupted; value.seen = false }
                return value
            }
            save()
        } catch {
            canSave = false
            storageIssue = "无法读取任务记录：" + error.localizedDescription
        }
    }

    @discardableResult
    func begin(_ id: UUID, destination: AssistantTaskDestination, detail: String? = nil, recoverable: Bool = false,
               cancel: (@MainActor () -> Void)? = nil, expire: @escaping @MainActor () -> Void) -> UUID? {
        guard leases[id] == nil else { return nil }
        let previous = activities.first { $0.id == id }
        activities = [.init(id: id, destination: destination, state: .running, detail: detail ?? previous?.detail,
                            startedAt: previous?.startedAt ?? .now, recoverable: recoverable)]
            + activities.filter { $0.id != id }
        let attempt = UUID()
        let identifier = prefix + attempt.uuidString
        leases[id] = Lease(attempt: attempt, identifier: identifier, expire: expire, cancel: cancel)
        if #available(iOS 26.0, *), UIApplication.shared.applicationState != .background {
            let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
                Task { @MainActor in self.attach(task, to: id, attempt: attempt) }
            }
            if registered {
                let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: "知序 · " + destination.kind.title, subtitle: "正在处理")
                request.strategy = .fail
                do { try BGTaskScheduler.shared.submit(request); return attempt }
                catch { }
            }
        }
        leases[id]?.fallback = UIApplication.shared.beginBackgroundTask(withName: destination.kind.title) {
            Task { @MainActor in self.expire(id, attempt: attempt) }
        }
        return attempt
    }

    @available(iOS 26.0, *)
    private func attach(_ task: BGTask, to id: UUID, attempt: UUID) {
        guard let task = task as? BGContinuedProcessingTask, let lease = leases[id], lease.attempt == attempt, !lease.expired else {
            task.setTaskCompleted(success: false)
            return
        }
        leases[id]?.task = task
        task.progress.totalUnitCount = 100
        task.expirationHandler = { Task { @MainActor in self.expire(id, attempt: attempt) } }
    }

    func progress(_ id: UUID, units: Int) {
        if #available(iOS 26.0, *), let task = leases[id]?.task as? BGContinuedProcessingTask {
            task.progress.completedUnitCount = max(task.progress.completedUnitCount, Int64(min(99, units)))
        }
    }

    func note(_ id: UUID, _ detail: String) {
        guard let index = activities.firstIndex(where: { $0.id == id }) else { return }
        if activities[index].detail != detail { activities[index].detail = detail }
    }

    func awaitingApproval(_ id: UUID, _ waiting: Bool) {
        guard let index = activities.firstIndex(where: { $0.id == id }) else { return }
        let state: Activity.State = waiting ? .approval : .running
        guard activities[index].state != state else { return }
        activities[index].state = state
        if waiting { notify(activities[index]) }
        else { clearApprovalNotification(id) }
    }

    func finish(_ id: UUID, attempt: UUID? = nil, success: Bool, cancelled: Bool = false,
                issue: String? = nil, error: Error? = nil) {
        guard let current = leases[id], attempt == nil || attempt == current.attempt,
              let lease = leases.removeValue(forKey: id) else { return }
        if !lease.expired { release(lease, success: success) }
        guard let index = activities.firstIndex(where: { $0.id == id }) else { return }
        var activity = activities[index]
        if activity.state == .approval { clearApprovalNotification(id) }
        if lease.expired { activity.state = .interrupted }
        else if success { activity.state = .complete }
        else if cancelled { activity.state = .cancelled }
        else if activity.recoverable == true, let error, AIConnectivity.permitsResume(error) {
            activity.state = .waitingForNetwork
        } else { activity.state = .failed }
        activity.issue = issue ?? error?.localizedDescription
        if activity.state == .cancelled, activity.destination.kind == .englishGeneration {
            do { try EnglishThemeHistory.shared.discardReservation(id) }
            catch { activity.issue = error.localizedDescription }
        }
        if lease.expired && activity.issue == nil { activity.issue = "iOS 已暂停后台执行，可以继续任务。" }
        activities[index] = activity
        if activity.state != .waitingForNetwork && activity.state != .cancelled { notify(activity) }
        scheduleReconnectRetry()
    }

    @discardableResult
    func completeSavedResult(_ id: UUID) -> Bool {
        guard leases[id] == nil,
              let index = activities.firstIndex(where: { $0.id == id }),
              [.waitingForNetwork, .interrupted, .failed].contains(activities[index].state) else { return false }
        var activity = activities[index]
        activity.state = .complete
        activity.seen = false
        activity.issue = nil
        activities[index] = activity
        retryBudgets.remove(id)
        notify(activity)
        return true
    }

    func acknowledge(_ destination: AssistantTaskDestination) {
        let matching = activities.indices.filter {
            activities[$0].destination == destination.activityDestination && !activities[$0].state.isActive && !activities[$0].seen
        }
        guard !matching.isEmpty else { return }
        var updated = activities
        for index in matching { updated[index].seen = true }
        activities = updated
    }

    func configureRecovery(_ handler: @escaping @MainActor (Activity, AssistantResumeInput?) async throws -> Bool) {
        resumeHandler = handler
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied
            Task { @MainActor in self?.networkChanged(connected) }
        }
        monitor.start(queue: DispatchQueue(label: "LearningReader.AssistantNetwork"))
        self.monitor = monitor
    }

    func canResume(_ destination: AssistantTaskDestination) -> Bool {
        guard let activity = activities.first(where: { $0.destination == destination }), activity.recoverable == true else { return false }
        return [.waitingForNetwork, .interrupted, .failed].contains(activity.state) && !resuming.contains(activity.id)
    }

    func resume(_ destination: AssistantTaskDestination, automatic: Bool = false) {
        guard let activity = activities.first(where: { $0.destination == destination }),
              canResume(destination), let resumeHandler, resuming.insert(activity.id).inserted else { return }
        Task {
            defer { resuming.remove(activity.id) }
            do {
                let input = try await Task.detached { [directory] in
                    try AssistantResumeStore(directory: directory).load(activity.id)
                }.value
                guard activities.first(where: { $0.id == activity.id })?.state == activity.state else { return }
                if automatic { retryBudgets.insert(activity.id) }
                let started = try await resumeHandler(activity, input)
                if !started && automatic { retryBudgets.remove(activity.id) }
            } catch {
                if let index = activities.firstIndex(where: { $0.id == activity.id && !$0.state.isActive }),
                   activities[index].state != .cancelled {
                    activities[index].issue = error.localizedDescription
                }
            }
        }
    }

    func resumeAfterForeground() {
        guard online != false else { return }
        scheduleReconnectRetry()
    }

    private func networkChanged(_ connected: Bool) {
        guard online != connected else { return }
        online = connected
        if connected {
            retryBudgets.removeAll()
            scheduleReconnectRetry()
        } else {
            reconnectTask?.cancel()
            reconnectTask = nil
        }
    }

    private func scheduleReconnectRetry() {
        guard monitor != nil, online != false, reconnectTask == nil,
              activities.contains(where: { $0.state == .waitingForNetwork && !retryBudgets.contains($0.id) }) else { return }
        reconnectTask = Task {
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            reconnectTask = nil
            guard online != false else { return }
            for activity in activities.reversed() where activity.state == .waitingForNetwork {
                guard canResume(activity.destination), !retryBudgets.contains(activity.id) else { continue }
                resume(activity.destination, automatic: true)
            }
        }
    }

    func canCancel(_ id: UUID) -> Bool { leases[id]?.cancel != nil || activities.contains { $0.id == id && $0.state == .waitingForNetwork } }
    func registerResultHost(_ id: UUID) {
        resultHosts.removeAll { $0 == id }
        resultHosts.append(id)
    }
    func unregisterResultHost(_ id: UUID) { resultHosts.removeAll { $0 == id } }
    func isResultHost(_ id: UUID) -> Bool { resultHosts.last == id }

    func cancel(_ id: UUID) {
        if let lease = leases[id] { lease.cancel?(); return }
        if let index = activities.firstIndex(where: { $0.id == id && $0.state == .waitingForNetwork }) {
            activities[index].state = .cancelled
            if activities[index].destination.kind == .englishGeneration {
                do { try EnglishThemeHistory.shared.discardReservation(id) }
                catch { activities[index].issue = error.localizedDescription }
            }
        }
    }

    @discardableResult
    func start(_ destination: AssistantTaskDestination, detail: String, input: AssistantResumeInput? = nil,
               onEnd: (@MainActor (Error?) -> Void)? = nil,
               operation: @escaping @MainActor () async throws -> Void) -> Bool {
        let id = destination.resultID ?? destination.id
        guard leases[id] == nil else { return false }
        var work: Task<Void, Never>?
        guard let attempt = begin(id, destination: destination, detail: detail, recoverable: input != nil,
                                  cancel: { work?.cancel() }, expire: { work?.cancel() }) else { return false }
        work = Task {
            var success = false
            var failure: Error?
            defer {
                onEnd?(failure)
                finish(id, attempt: attempt, success: success, cancelled: Task.isCancelled, error: failure)
            }
            do {
                if let input {
                    try await Task.detached { [directory] in
                        try AssistantResumeStore(directory: directory).save(input, id: id)
                    }.value
                }
                try Task.checkCancellation()
                try await operation()
                try Task.checkCancellation()
                success = true
            } catch where Task.isCancelled { }
            catch { failure = error }
        }
        return true
    }

    func remove(_ id: UUID) {
        guard activities.contains(where: { $0.id == id && !$0.state.isActive }) else { return }
        activities.removeAll { $0.id == id }
        retryBudgets.remove(id)
        let directory = self.directory
        Task.detached { try? AssistantResumeStore(directory: directory).remove(id) }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["assistant-\(id)-result"])
    }

    private func save() {
        guard canSave else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(activities).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            storageIssue = nil
        } catch { storageIssue = "无法保存任务记录：" + error.localizedDescription }
    }

    private func expire(_ id: UUID, attempt: UUID) {
        guard let lease = leases[id], lease.attempt == attempt, !lease.expired else { return }
        leases[id]?.expired = true
        release(lease, success: false)
        lease.expire()
    }

    private func release(_ lease: Lease, success: Bool) {
        if lease.fallback != .invalid { UIApplication.shared.endBackgroundTask(lease.fallback) }
        if let task = lease.task {
            if #available(iOS 26.0, *), let task = task as? BGContinuedProcessingTask, success {
                task.progress.completedUnitCount = task.progress.totalUnitCount
            }
            task.setTaskCompleted(success: success)
        }
        else if #available(iOS 26.0, *) { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: lease.identifier) }
    }

    private func clearApprovalNotification(_ id: UUID) {
        let identifier = "assistant-\(id)-approval"
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier])
    }

    private func notify(_ activity: Activity) {
        let destination = activity.destination
        let showingAgent = destination.kind == .agent && visibleAgentID == destination.id
        let showingAsk = destination.kind == .ask && visibleKind == .ask && visibleAskID == destination.id
        guard UserDefaults.standard.bool(forKey: Self.notificationPreference),
              UIApplication.shared.applicationState != .active || !(showingAgent || showingAsk) else { return }
        let generated = activity.state == .complete
            ? GeneratedStudyResult.resolve(destination, runs: WeeklyPracticeWorkspace.shared.runs, startedAt: activity.startedAt)
            : nil
        guard let data = try? JSONEncoder().encode(generated?.destination ?? destination) else { return }
        let content = UNMutableNotificationContent()
        content.title = generated?.title ?? activity.label
        content.body = generated?.body ?? (activity.state == .approval ? "打开知序查看请求" : "打开知序查看任务结果")
        content.sound = .default
        content.userInfo[Self.notificationKey] = String(decoding: data, as: UTF8.self)
        let identifier = "assistant-\(activity.id)-\(activity.state == .approval ? "approval" : "result")"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }
}
