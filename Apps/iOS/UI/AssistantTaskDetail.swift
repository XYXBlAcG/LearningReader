import SwiftUI
import AICore

struct AssistantTaskPresentation: ViewModifier {
    @Binding var selection: AssistantTaskDestination?

    func body(content: Content) -> some View {
        content
            .sheet(item: destination(fullScreen: false)) { AssistantTaskDetail(destination: $0) }
            .fullScreenCover(item: destination(fullScreen: true)) { AssistantTaskDetail(destination: $0) }
    }

    private var usesFullScreen: Bool {
        guard let selection else { return false }
        switch selection.kind {
        case .englishReview, .englishOCR, .englishGeneration, .weeklyPaper: return true
        default: return false
        }
    }

    private func destination(fullScreen: Bool) -> Binding<AssistantTaskDestination?> {
        Binding(get: { usesFullScreen == fullScreen ? selection : nil },
                set: { value in if usesFullScreen == fullScreen { selection = value } })
    }
}

struct AssistantTaskDetail: View {
    let destination: AssistantTaskDestination
    @EnvironmentObject private var ai: AIWorkspace
    @EnvironmentObject private var classroom: ClassroomWorkspace
    @EnvironmentObject private var model: ReaderModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var tasks = AssistantBackgroundTasks.shared
    @ObservedObject private var weekly = WeeklyPracticeWorkspace.shared
    @ObservedObject private var agents = AgentConversationStore.shared
    @ObservedObject private var agentReports = AgentReportStore.shared
    @StateObject private var interaction = AIInteraction()
    @State private var conversation: TaskConversation?
    @State private var issue: String?
    @State private var debug = false
    @AppStorage(AITaskDebugStore.enableKey) private var debugEnabled = false

    private struct TaskConversation {
        let session: AIConversation?
        let record: StudyRecord?
    }

    var body: some View {
        content
            .onAppear { tasks.acknowledge(destination) }
            .sheet(isPresented: $debug) {
                AITaskDebugView(title: destination.kind.title,
                                keys: [destination.id.uuidString, destination.resultID?.uuidString].compactMap { $0 })
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let task, task.recoverable == true,
                   [.waitingForNetwork, .interrupted, .failed].contains(task.state) {
                    HStack {
                        Text(task.state.rawValue).font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        Button("继续任务") { tasks.resume(destination) }
                            .buttonStyle(.bordered)
                            .disabled(!tasks.canResume(destination))
                    }
                    .padding(.horizontal).padding(.vertical, 8)
                    .background(.regularMaterial)
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch destination.kind {
        case .ask, .explanation:
            Group {
                if let session = conversation?.session {
                    AIConversationView(session: session)
                        .modifier(AIHost(interaction: interaction))
                } else if let record = conversation?.record {
                    NavigationStack {
                        SavedStudyView(initial: record, onSource: openSource, initialVersionID: destination.resultID)
                            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } } }
                    }
                } else { statusView }
            }
            .task {
                let record = ai.taskRecord(destination)
                do { conversation = .init(session: try ai.taskConversation(destination), record: record) }
                catch {
                    conversation = .init(session: nil, record: record)
                    issue = error.localizedDescription
                }
            }
        case .agent:
            if task?.state == .complete, let report = agentReports.reports.first(where: { $0.id == destination.resultID }) {
                NavigationStack {
                    AgentReportDetailView(report: report)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } } }
                }
            } else if agents.conversations.contains(where: { $0.id == destination.id && $0.archivedAt == nil }) {
                Group {
                    if agents.selectedID == destination.id {
                        AgentWorkspaceView(notes: .shared)
                    } else { ProgressView() }
                }
                .onAppear {
                    agents.select(destination.id)
                    tasks.visibleAgentID = destination.id
                    tasks.visibleKind = .agent
                    ApprovalCenter.shared.showPendingAgentApproval()
                }
                .onDisappear {
                    if tasks.visibleAgentID == destination.id {
                        tasks.visibleAgentID = nil
                        tasks.visibleKind = nil
                    }
                }
            } else { statusView }
        case .weeklyPaper:
            if let run = weekly.runs.first(where: { $0.id == destination.id }), !run.visibleQuestions.isEmpty {
                WeeklyPracticePaperView(run: run, assessments: ai.assessments, onOpenSource: openSource)
            } else if let run = weekly.runs.first(where: { $0.id == destination.id }), run.kind.isEnglish,
                      run.state != .preparing,
                      let draft = try? AssistantResultStore.shared.load(GeneratedEnglishPaper.self, id: run.id) {
                if run.state == .ready, let paper = try? EnglishPaperGeneration.validated(draft.markdown) {
                    EnglishPaperLibraryView(presentation: .init(paper: paper, courseID: run.courseID, courseKey: draft.courseKey))
                } else {
                    EnglishPaperDraftView(draft: draft)
                }
            } else if weekly.streamingText[destination.id] != nil || weekly.streamingReasoning[destination.id] != nil {
                generationStream
            } else { statusView }
        case .integralOCR, .integralReview:
            if let draft = ai.integralVerification.drafts[destination.id] {
                IntegralVerificationView(context: draft.context, initialSelection: destination.selection, resultID: destination.resultID)
            } else { statusView }
        case .englishReview, .englishOCR:
            if let attempt = EnglishPaperWorkspace.shared.attempt(destination.id) {
                let questions = attempt.paper.questions
                let questionID = destination.selection.flatMap { questions.indices.contains($0) ? questions[$0].id : nil }
                EnglishPaperLibraryView(presentation: .init(attemptID: attempt.id, questionID: questionID))
            } else { statusView }
        case .englishGeneration:
            if task?.state.isActive != true,
               let draft = try? AssistantResultStore.shared.load(GeneratedEnglishPaper.self, id: destination.id) {
                if destination.opensGeneratedPaper == true,
                   let paper = try? EnglishPaperGeneration.validated(draft.markdown) {
                    EnglishPaperLibraryView(presentation: .init(paper: paper, courseID: draft.courseID, courseKey: draft.courseKey))
                } else { EnglishPaperDraftView(draft: draft) }
            } else { statusView }
        case .classroom:
            if let lesson = classroom.lessons.first(where: { $0.id == destination.id }) {
                if let draft = lesson.drafts.first(where: { $0.id == destination.resultID }) {
                    ClassroomDraftEditor(lessonID: lesson.id, initial: draft, workspace: classroom)
                } else if task?.state.isActive != true {
                    ClassroomEditor(initial: lesson, workspace: classroom, model: model)
                } else { statusView }
            } else { statusView }
        case .classroomChat:
            if task?.state.isActive == true, let chat = classroom.chat(id: destination.id) {
                ClassroomChatView(session: chat)
            } else if let resultID = destination.resultID, let text = try? AssistantResultStore.shared.load(String.self, id: resultID) {
                markdownResult(text)
            } else { statusView }
        case .studyItems:
            if let result = try? AssistantResultStore.shared.load(AssistantStudyItems.self, id: destination.id) {
                GeneratedStudyItemsView(items: result.items, source: result.source)
            } else { statusView }
        case .report:
            if let text = try? AssistantResultStore.shared.load(String.self, id: destination.id) {
                markdownResult(text)
            } else { statusView }
        case .learningMemory:
            if let result = try? AssistantResultStore.shared.load(LearningMemoryImportResult.self, id: destination.id) {
                NavigationStack {
                    List {
                        Section {
                            LabeledContent("新增或更新", value: "\(result.changed) 条")
                            LabeledContent("当前档案", value: "\(result.noteCount) 条观察")
                        } footer: {
                            Text("观察已写入学习档案，可在讲解时参考，也可以逐条编辑或暂缓。")
                        }
                        NavigationLink("打开学习档案") { LearningMemoryView() }
                    }
                    .navigationTitle("整理学习档案")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } } }
                }
            } else { statusView }
        }
    }

    private var task: AssistantBackgroundTasks.Activity? {
        tasks.activities.first { $0.destination == destination.activityDestination }
    }

    private var generationStream: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在生成第 \(weekly.runs.first(where: { $0.id == destination.id })?.visibleQuestions.count ?? 0) 题之后的内容")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    if let reasoning = weekly.streamingReasoning[destination.id], !reasoning.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("AI 思考").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text(reasoning)
                                .font(.system(.caption2, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }
                    if let stream = weekly.streamingText[destination.id], !stream.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("正在生成").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text(stream)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }
                    if weekly.streamingText[destination.id] == nil, weekly.streamingReasoning[destination.id] == nil {
                        Text("等待模型开始输出…").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(destination.kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } } }
        }
    }

    private var statusView: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if debugEnabled {
                    Button("查看调试日志", systemImage: "ladybug") { debug = true }
                        .buttonStyle(.bordered)
                }
                if task?.state == .running { ProgressView() }
                Text(task?.label ?? "任务产物不可用").font(.headline)
                if let text = issue ?? task?.issue {
                    Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                if let task, tasks.canCancel(task.id) {
                    Button("停止任务", role: .destructive) { tasks.cancel(task.id) }
                }
            }
            .padding()
            .navigationTitle(destination.kind.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } } }
        }
    }

    private func markdownResult(_ markdown: String) -> some View {
        NavigationStack {
            MarkdownContentView(markdown: markdown)
                .navigationTitle(destination.kind.title).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) { ShareLink(item: markdown) }
                }

        }
    }

    private func openSource(_ source: StudySource) {
        dismiss()
        ai.study.onOpenSource?(source)
    }
}
