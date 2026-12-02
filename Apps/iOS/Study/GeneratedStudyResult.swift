import Foundation
import LearningCore
import PracticeCore

struct GeneratedStudyResult {
    let destination: AssistantTaskDestination
    let title: String
    let theme: String
    let questionCount: Int
    let completedAt: Date

    var body: String { String(NotificationPreview.text(theme).prefix(90)) + " · \(questionCount) 题" }

    @MainActor
    static func resolve(_ destination: AssistantTaskDestination, runs: [WeeklyPracticeRun], startedAt: Date? = nil,
                        store: AssistantResultStore = .shared) -> Self? {
        let run: WeeklyPracticeRun?
        switch destination.kind {
        case .weeklyPaper:
            guard let ready = runs.first(where: { $0.id == destination.id && $0.state == .ready }) else { return nil }
            run = ready
        case .englishGeneration:
            run = nil
        default:
            return nil
        }
        let scheduledDate = run.flatMap { result -> Date? in
            let fields = result.day.split(separator: "-").compactMap { Int($0) }
            guard fields.count == 3 else { return nil }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = result.schedule.flatMap { TimeZone(identifier: $0.timeZoneID) } ?? .gmt
            return calendar.date(from: .init(year: fields[0], month: fields[1], day: fields[2]))
        }
        if let run, !run.kind.isEnglish {
            let questions = run.visibleQuestions
            guard !questions.isEmpty else { return nil }
            var seen = Set<String>()
            let skills = questions.map(\.title).filter { !$0.isEmpty && seen.insert($0).inserted }
            let theme = run.schedule?.scope.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let resolvedTheme = theme.isEmpty ? skills.prefix(2).joined(separator: "、") : theme
            let completedAt = run.completedAt ?? startedAt ?? scheduledDate ?? .distantPast
            return .init(destination: destination, title: run.kind.title + "已生成",
                         theme: resolvedTheme, questionCount: questions.count,
                         completedAt: completedAt)
        }
        guard let draft = try? store.load(GeneratedEnglishPaper.self, id: destination.id),
              draft.issue == nil, draft.path != nil,
              let paper = try? EnglishPaperGeneration.validated(draft.markdown) else { return nil }
        let topic = paper.topicID.flatMap { id in EnglishGenerationTopic.catalog.first { $0.id == id }?.title }
        let theme = draft.theme?.trimmingCharacters(in: .whitespacesAndNewlines)
        let route = AssistantTaskDestination(kind: destination.kind, id: destination.id,
                                             opensGeneratedPaper: destination.kind == .englishGeneration ? true : nil)
        let title = (paper.mode ?? .exam).title + "已生成"
        let resolvedTheme = theme.flatMap { $0.isEmpty ? nil : $0 } ?? topic ?? paper.title
        let completedAt = run?.completedAt ?? draft.completedAt ?? startedAt ?? scheduledDate ?? .distantPast
        return .init(destination: route, title: title, theme: resolvedTheme,
                     questionCount: paper.questions.count, completedAt: completedAt)
    }

    @MainActor
    static func latest(runs: [WeeklyPracticeRun], activities: [AssistantBackgroundTasks.Activity],
                       store: AssistantResultStore = .shared) -> Self? {
        let ready = runs.lazy.filter { $0.state == .ready }
        let manual = activities.lazy.filter { $0.destination.kind == .englishGeneration && $0.state == .complete }
        let scheduled = ready.compactMap { run in
            resolve(.init(kind: .weeklyPaper, id: run.id), runs: [run],
                    startedAt: activities.first { $0.id == run.id }?.startedAt, store: store)
        }
        return (Array(scheduled) + manual.compactMap {
            resolve($0.destination, runs: [], startedAt: $0.startedAt, store: store)
        }).max { $0.completedAt < $1.completedAt }
    }
}
