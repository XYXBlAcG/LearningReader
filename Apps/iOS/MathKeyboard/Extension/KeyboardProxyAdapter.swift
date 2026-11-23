import UIKit
import MathEditorCore

final class KeyboardProxyAdapter: HostTextPort {
    private weak var controller: UIInputViewController?
    init(controller: UIInputViewController) { self.controller = controller }
    var snapshot: HostSnapshot {
        guard let proxy = controller?.textDocumentProxy else {
            return HostSnapshot(documentID: UUID(), before: nil, after: nil, selected: nil)
        }
        return HostSnapshot(documentID: proxy.documentIdentifier, before: proxy.documentContextBeforeInput,
                            after: proxy.documentContextAfterInput, selected: proxy.selectedText)
    }
    func insert(_ text: String) { controller?.textDocumentProxy.insertText(text) }
    func deleteBackward() { controller?.textDocumentProxy.deleteBackward() }
    func moveCaret(by offset: Int) { controller?.textDocumentProxy.adjustTextPosition(byCharacterOffset: offset) }
}
