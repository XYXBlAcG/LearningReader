import SwiftUI
import LearningCore

struct StudyReportHubView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var journal: LearningJournal
    @ObservedObject var classroom: ClassroomWorkspace
    @ObservedObject private var english = EnglishPaperWorkspace.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        PersonalReportView(courses: model.library.sources, journal: journal, classroom: classroom)
                    } label: {
                        Label("学习概览", systemImage: "chart.bar.xaxis")
                        Text(reason)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    NavigationLink {
                        EnglishPaperReportView(workspace: english, attemptID: nil)
                            .navigationDestination(for: EnglishPaperRoute.self) { route in
                                if case .attempt(let id, let questionID) = route {
                                    EnglishPaperView(workspace: english, attemptID: id, initialQuestionID: questionID)
                                }
                            }
                    } label: {
                        Label("英语作答", systemImage: "text.book.closed")
                    }
                } header: {
                    Text("学习报告")
                } footer: {
                    Text("概览汇总讲解、笔记、课堂与复习；英语作答展开每次交卷与技能统计。")
                }
            }
            .navigationTitle("学习报告")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }

    private var reason: String {
        let review = EnglishPaperWorkspace.shared.attempts.count
        return review > 0 ? "包含英语 \(review) 次交卷" : "讲解、笔记、课堂与复习汇总"
    }
}
