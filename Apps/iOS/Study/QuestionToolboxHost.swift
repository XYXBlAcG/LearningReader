import SwiftUI
import LearningCore

@MainActor
final class ToolboxPresenter: ObservableObject {
    @Published var question: ToolboxQuestion?
    func present(_ question: ToolboxQuestion) { self.question = question }
}

struct QuestionToolboxHost: View {
    @ObservedObject var presenter: ToolboxPresenter
    let snapshot: () -> CourseSnapshot?
    let courseID: () -> String?
    let onOpen: (ReaderDocumentTarget) -> Void
    let onDismiss: () -> Void

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .sheet(item: $presenter.question, onDismiss: onDismiss) { question in
                if let snapshot = snapshot(), let courseID = courseID() {
                    QuestionToolboxView(context: .init(snapshot: snapshot, courseID: courseID, open: onOpen), question: question)
                }
            }
    }
}
