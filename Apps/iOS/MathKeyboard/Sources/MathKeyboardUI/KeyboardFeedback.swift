#if canImport(UIKit)
import UIKit

final class KeyboardFeedback {
    static let shared = KeyboardFeedback()
    var isHapticsEnabled = true
    var isSoundEnabled = true
    private let impact = UIImpactFeedbackGenerator(style: .light)
    private let soft = UIImpactFeedbackGenerator(style: .soft)
    private let selection = UISelectionFeedbackGenerator()
    private init() {}

    func prepare() {
        guard isHapticsEnabled else { return }
        impact.prepare()
        soft.prepare()
        selection.prepare()
    }

    func keyDown() {
        if isSoundEnabled {
            UIDevice.current.playInputClick()
        }
        guard isHapticsEnabled else { return }
        impact.impactOccurred(intensity: 0.7)
        impact.prepare()
    }

    func modeChange() {
        guard isHapticsEnabled else { return }
        soft.impactOccurred(intensity: 0.5)
        soft.prepare()
    }

    func selectionChanged() {
        guard isHapticsEnabled else { return }
        selection.selectionChanged()
        selection.prepare()
    }
}
#endif
