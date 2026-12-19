import SwiftUI
import UIKit

struct LongTextEditor: UIViewRepresentable {
    @Binding var text: String
    var autoFocus = true

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.font = UIFont.preferredFont(forTextStyle: .body)
        view.textColor = .label
        view.backgroundColor = .systemBackground
        view.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        view.keyboardDismissMode = .interactive
        view.alwaysBounceVertical = true
        view.text = text
        if autoFocus {
            DispatchQueue.main.async {
                view.becomeFirstResponder()
                view.scrollRangeToVisible(view.selectedRange)
            }
        }
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        guard view.text != text else { return }
        let previous = view.text ?? ""
        let selection = view.selectedRange
        view.text = text
        let limit = (text as NSString).length
        if text.hasPrefix(previous) {
            // 外部追加（如笔记辅助条）后把光标放到末尾，便于继续输入
            view.selectedRange = NSRange(location: limit, length: 0)
        } else {
            view.selectedRange = NSRange(location: min(selection.location, limit), length: min(selection.length, max(0, limit - min(selection.location, limit))))
        }
        if view.isFirstResponder { view.scrollRangeToVisible(view.selectedRange) }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: LongTextEditor
        init(_ parent: LongTextEditor) { self.parent = parent }
        func textViewDidChange(_ textView: UITextView) { parent.text = textView.text }
        func textViewDidBeginEditing(_ textView: UITextView) {
            DispatchQueue.main.async { textView.scrollRangeToVisible(textView.selectedRange) }
        }
    }
}

struct ClassroomNotesEditor: View {
    @Binding var text: String
    @ObservedObject var workspace: ClassroomWorkspace
    let onDone: () -> Bool
    var cancelTitle = "取消"
    @Environment(\.dismiss) private var dismiss
    @State private var showSaveIssue = false

    var body: some View {
        NavigationStack {
            LongTextEditor(text: $text)
                .safeAreaInset(edge: .top) {
                    if showSaveIssue, let issue = workspace.issue {
                        Text(issue).font(.footnote).foregroundStyle(AppTheme.dangerText)
                            .frame(maxWidth: .infinity).padding(10)
                    }
                }
                .navigationTitle("课堂速记")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(cancelTitle) { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") {
                            if onDone() { dismiss() }
                            else { showSaveIssue = true }
                        }
                    }
                }
                .dismissKeyboardToolbar()
        }
    }
}
