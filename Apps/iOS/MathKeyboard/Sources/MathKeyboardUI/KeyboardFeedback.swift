#if canImport(UIKit)
import UIKit

final class KeyboardFeedback {
    static let shared = KeyboardFeedback()
    var isEnabled = true
    private let impact = UIImpactFeedbackGenerator(style: .light)
    private let soft = UIImpactFeedbackGenerator(style: .soft)
    private let selection = UISelectionFeedbackGenerator()
    private init() {}
    func prepare() {
        guard isEnabled else { return }
        impact.prepare()
        soft.prepare()
        selection.prepare()
    }
    func keyDown() {
        guard isEnabled else { return }
        impact.impactOccurred(intensity: 0.75)
        impact.prepare()
    }
    func modeChange() {
        guard isEnabled else { return }
        soft.impactOccurred(intensity: 0.5)
        soft.prepare()
    }
    func selectionChanged() {
        guard isEnabled else { return }
        selection.selectionChanged()
        selection.prepare()
    }
}
#endif
