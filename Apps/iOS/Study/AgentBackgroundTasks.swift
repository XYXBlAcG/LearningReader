import BackgroundTasks
import Foundation

@MainActor
final class AgentBackgroundTasks {
    static let shared = AgentBackgroundTasks()
    private var runner: AgentRunner?
    private var registered = false

    static var identifier: String {
        (Bundle.main.bundleIdentifier ?? "chatgpt.nice114514.MathLearning") + ".agent"
    }

    func register() {
        guard !registered else { return }
        registered = true
        guard #available(iOS 26.0, *) else { return }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.identifier, using: nil) { task in
            guard let task = task as? BGContinuedProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                guard let runner = AgentBackgroundTasks.shared.runner, runner.running else {
                    task.setTaskCompleted(success: false)
                    return
                }
                task.progress.totalUnitCount = 24
                task.expirationHandler = {
                    Task { @MainActor in runner.stop() }
                }
                while runner.running {
                    task.progress.completedUnitCount = Int64(min(runner.steps.count, 24))
                    try? await Task.sleep(for: .milliseconds(400))
                }
                task.setTaskCompleted(success: runner.issue == nil)
                AgentBackgroundTasks.shared.runner = nil
            }
        }
    }

    func continueRun(_ runner: AgentRunner) {
        guard runner.running else { return }
        self.runner = runner
        guard #available(iOS 26.0, *) else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: Self.identifier, title: "知序 Agent", subtitle: "正在整理笔记")
        request.strategy = .queue
        try? BGTaskScheduler.shared.submit(request)
    }
}
