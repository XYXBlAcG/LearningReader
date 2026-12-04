import AICore
import LearningCore
import PracticeCore

@MainActor
struct AssistantTaskRecovery {
    let model: ReaderModel
    let ai: AIWorkspace
    let classroom: ClassroomWorkspace
    let journal: LearningJournal

    func resume(_ activity: AssistantBackgroundTasks.Activity, input: AssistantResumeInput?) throws -> Bool {
        let destination = activity.destination
        let id = activity.id
        switch input {
        case .model(let request, let result):
            if destination.kind == .classroomChat, let chat = classroom.chat(id: destination.id),
               let started = try chat.resumeTask(id, request: request.request(using: ai), result: result) {
                return started
            }
            return AssistantBackgroundTasks.shared.start(destination, detail: activity.detail ?? destination.kind.title, input: input) {
                try await AssistantModelJob.run(request, result: result, id: id, ai: ai)
            }
        case .classroomDraft(let lesson, let selected):
            return classroom.generate(lesson, selected: selected, ai: ai, resuming: id)
        case .englishOCR(let pageID, let original):
            let workspace = EnglishPaperWorkspace.shared
            let page = try workspace.page(pageID, in: destination.id)
            return try workspace.transcribe(page, in: destination.id, ai: ai, id: id, original: original)
        case .englishGrade(let questionID, let answer):
            let workspace = EnglishPaperWorkspace.shared
            guard let attempt = workspace.attempt(destination.id), attempt.responses[questionID] == answer,
                  let question = attempt.paper.questions.first(where: { $0.id == questionID }) else {
                throw AIError.generation("原作答已更改或移除，请从试卷重新发起批改。")
            }
            return workspace.grade(question, in: attempt.id, ai: ai, id: id)
        case .englishReadingGrade(let materialID, let answers):
            return try EnglishPaperWorkspace.shared.gradeReading(materialID, in: destination.id, ai: ai,
                                                                 id: id, originalAnswers: answers)
        case .englishGeneration(let courseID, let theme, let difficulty, let counts, let evidence, let mode, let randomTheme, let organization):
            guard let source = model.library.sources.first(where: { $0.id == courseID }) else {
                throw AIError.generation("英语课程已移除，请在课程仓库重新导入。")
            }
            return EnglishPaperGeneration.start(id: id, source: source, theme: theme, difficulty: difficulty,
                                                counts: counts, evidence: evidence, mode: mode ?? .exam, randomTheme: randomTheme == true,
                                                organization: organization ?? .byKind, ai: ai, model: model)
        case .integral(let revision):
            return try ai.integralVerification.resumeTask(destination, revision: revision, ai: ai)
        case .learningMemory(let text):
            return ai.resumeLearningImportTask(destination, text: text)
        case nil:
            switch destination.kind {
            case .ask, .explanation:
                return try ai.resumeTask(destination)
            case .agent:
                let agents = AgentConversationStore.shared
                guard agents.runningID == nil else { return false }
                guard agents.conversations.contains(where: { $0.id == destination.id && $0.archivedAt == nil }) else {
                    throw AIError.generation("请先恢复已归档的 Agent 会话。")
                }
                return try agents.runner(destination.id).resumeTask(destination.resultID, ai: ai)
            case .weeklyPaper:
                return try ai.weeklyPapers.resumeTask(destination.id, model: model, ai: ai, journal: journal)
            default:
                throw AIError.generation("未找到可续做的任务输入，请从原入口重新发起。")
            }
        }
    }
}
