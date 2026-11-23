#if canImport(UIKit)
import UIKit
import MathEditorCore

final class MathKeyButton: UIControl {
    enum Style { case key, action, space, icon }
    var onTap: (() -> Void)?
    var onTouchEvent: ((UIEvent?) -> Void)?
    var allowsHaptics = true
    var allowsTrackpad = false
    var alternates: [KeyboardAlternate] = []
    private(set) var title: String
    private let style: Style
    private let label = UILabel()
    private let iconView = UIImageView()

    init(title: String, accessibility: String? = nil, style: Style = .key) {
        self.title = title
        self.style = style
        super.init(frame: .zero)
        label.text = title
        accessibilityLabel = accessibility ?? title
        configure()
    }

    convenience init(systemImage: String, accessibility: String, style: Style = .icon) {
        self.init(title: "", accessibility: accessibility, style: style)
        setImage(UIImage(systemName: systemImage, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)))
    }

    required init?(coder: NSCoder) { return nil }

    func setTitle(_ value: String, accessibility: String? = nil) {
        title = value
        label.text = value
        label.isHidden = false
        iconView.isHidden = true
        accessibilityLabel = accessibility ?? value
    }

    func setImage(_ image: UIImage?, accessibility: String? = nil) {
        iconView.image = image
        iconView.isHidden = image == nil
        label.isHidden = image != nil
        if let accessibility { accessibilityLabel = accessibility }
    }

    override var isEnabled: Bool {
        didSet {
            alpha = isEnabled ? 1 : 0.32
            accessibilityTraits = isEnabled ? [.button, .keyboardKey] : [.button, .keyboardKey, .notEnabled]
        }
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            if isHighlighted {
                if allowsHaptics { KeyboardFeedback.shared.keyDown() }
            }
            animatePress(isHighlighted)
        }
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        let tracked = super.beginTracking(touch, with: event)
        if tracked { onTouchEvent?(event) }
        return tracked
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        onTouchEvent?(event)
        return super.continueTracking(touch, with: event)
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        onTouchEvent?(event)
        super.endTracking(touch, with: event)
    }

    override func cancelTracking(with event: UIEvent?) {
        onTouchEvent?(event)
        super.cancelTracking(with: event)
    }

    private func configure() {
        isAccessibilityElement = true
        accessibilityTraits = [.button, .keyboardKey]
        layer.cornerRadius = style == .space ? 10 : 8
        layer.cornerCurve = .continuous
        clipsToBounds = true
        backgroundColor = background
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.55
        label.numberOfLines = 1
        label.isUserInteractionEnabled = false
        label.font = style == .space ? .systemFont(ofSize: 15, weight: .medium) : .systemFont(ofSize: 17, weight: .regular)
        label.textColor = .label
        iconView.contentMode = .scaleAspectFit
        iconView.tintColor = .label
        iconView.isUserInteractionEnabled = false
        iconView.isHidden = true
        for view in [label, iconView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 22),
            iconView.heightAnchor.constraint(equalToConstant: 22)
        ])
        addTarget(self, action: #selector(fire), for: .touchUpInside)
    }

    private func animatePress(_ pressed: Bool) {
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        UIView.animate(withDuration: pressed ? 0.06 : 0.16, delay: 0,
                       options: [.allowUserInteraction, .beginFromCurrentState, .curveEaseOut]) {
            self.transform = pressed && !reduceMotion ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
            self.backgroundColor = pressed ? self.highlight : self.background
        }
    }

    private var background: UIColor {
        switch style {
        case .space, .action:
            return UIColor { trait in
                trait.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.24) : UIColor(white: 0.92, alpha: 0.96)
            }
        case .icon:
            return .clear
        case .key:
            return UIColor { trait in
                trait.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.14) : UIColor(white: 1, alpha: 0.9)
            }
        }
    }

    private var highlight: UIColor {
        switch style {
        case .space, .action:
            return UIColor { trait in
                trait.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.34) : UIColor(white: 0.84, alpha: 1)
            }
        case .icon:
            return UIColor.label.withAlphaComponent(0.08)
        case .key:
            return UIColor { trait in
                trait.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.24) : UIColor(white: 0.82, alpha: 1)
            }
        }
    }

    @objc private func fire() { onTap?() }
}
#endif
