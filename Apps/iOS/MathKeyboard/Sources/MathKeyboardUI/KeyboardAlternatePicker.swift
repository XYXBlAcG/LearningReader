#if canImport(UIKit)
import UIKit
import MathEditorCore

final class KeyboardAlternatePicker: NSObject {
    private weak var panel: UIView?
    private weak var activeGesture: UILongPressGestureRecognizer?
    private var strip: UIStackView?
    private var labels: [UILabel] = []
    private var selected = 0
    var onChoose: ((KeyboardAlternate) -> Void)?

    init(panel: UIView) { self.panel = panel }

    func bind(_ key: MathKeyButton, options: [KeyboardAlternate]) {
        key.alternates = options
        guard !options.isEmpty else { return }
        let gesture = UILongPressGestureRecognizer(target: self, action: #selector(handle(_:)))
        gesture.minimumPressDuration = 0.32
        gesture.cancelsTouchesInView = true
        key.addGestureRecognizer(gesture)
        key.accessibilityCustomActions = options.map { option in
            UIAccessibilityCustomAction(name: option.accessibilityLabel) { [weak self] _ in
                self?.onChoose?(option)
                return true
            }
        }
    }

    func cancel() {
        let gesture = activeGesture
        clear()
        gesture?.isEnabled = false
        gesture?.isEnabled = true
    }

    private func clear() {
        strip?.removeFromSuperview()
        strip = nil
        labels = []
        activeGesture = nil
    }

    @objc private func handle(_ gesture: UILongPressGestureRecognizer) {
        guard let panel, let key = gesture.view as? MathKeyButton else { return }
        switch gesture.state {
        case .began:
            clear()
            activeGesture = gesture
            let keyRect = key.convert(key.bounds, to: panel)
            let options = key.alternates
            guard !options.isEmpty else { return }
            let strip = UIStackView()
            strip.distribution = .fillEqually
            strip.backgroundColor = .secondarySystemBackground
            strip.layer.cornerRadius = 12
            strip.layer.shadowColor = UIColor.black.cgColor
            strip.layer.shadowOpacity = 0.20
            strip.layer.shadowRadius = 5
            strip.isUserInteractionEnabled = false
            let height: CGFloat = 44
            let width = min(panel.bounds.width, CGFloat(options.count) * 43)
            let x = min(max(0, keyRect.midX - width / 2), panel.bounds.width - width)
            let y = keyRect.minY >= height + 3 ? keyRect.minY - height - 3 : min(keyRect.maxY + 3, panel.bounds.height - height)
            strip.frame = CGRect(x: x, y: max(0, y), width: width, height: height)
            for option in options {
                let label = UILabel()
                label.text = option.label
                label.font = .systemFont(ofSize: 19, weight: .medium)
                label.textAlignment = .center
                label.layer.cornerRadius = 12
                label.clipsToBounds = true
                strip.addArrangedSubview(label)
                labels.append(label)
            }
            panel.addSubview(strip)
            self.strip = strip
            selected = 0
            updateColors()
            KeyboardFeedback.shared.selectionChanged()
        case .changed:
            guard activeGesture === gesture, let strip, strip.bounds.width > 0, !labels.isEmpty else { return }
            let x = gesture.location(in: strip).x
            let index = max(0, min(labels.count - 1, Int(x / (strip.bounds.width / CGFloat(labels.count)))))
            if selected != index {
                selected = index
                updateColors()
                KeyboardFeedback.shared.selectionChanged()
            }
        case .ended:
            guard activeGesture === gesture, key.alternates.indices.contains(selected) else { return }
            let option = key.alternates[selected]
            clear()
            onChoose?(option)
        case .cancelled, .failed:
            if activeGesture === gesture { clear() }
        default: break
        }
    }

    private func updateColors() {
        for (index, label) in labels.enumerated() {
            label.backgroundColor = index == selected ? .label : .clear
            label.textColor = index == selected ? .systemBackground : .label
        }
    }
}
#endif
