#if canImport(UIKit)
import UIKit
import MathEditorCore

final class MathKeyButton: UIControl {
    enum Style { case key, space, icon, template }
    var onTap: (() -> Void)?
    var onTouchEvent: ((UIEvent?) -> Void)?
    var allowsHaptics = true
    var allowsTrackpad = false
    var alternates: [KeyboardAlternate] = []
    private(set) var title: String
    private let style: Style
    private let label = UILabel()
    private let iconView = UIImageView()
    private var pressedVisually = false

    var isOn: Bool = false {
        didSet {
            guard isOn != oldValue else { return }
            accessibilityTraits = isOn ? [.button, .keyboardKey, .selected] : [.button, .keyboardKey]
            applyBackground()
        }
    }

    init(title: String, accessibility: String? = nil, style: Style = .key, fontSize: CGFloat = KeyboardMetrics.keyFontSize) {
        self.title = title
        self.style = style
        super.init(frame: .zero)
        label.text = title
        label.font = .systemFont(ofSize: fontSize, weight: style == .space ? .medium : .regular)
        accessibilityLabel = accessibility ?? title
        configure()
    }

    convenience init(systemImage: String, accessibility: String, style: Style = .icon, pointSize: CGFloat = 18) {
        self.init(title: "", accessibility: accessibility, style: style)
        setImage(UIImage(systemName: systemImage, withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)))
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

    func setPressed(_ pressed: Bool) {
        guard pressedVisually != pressed else { return }
        pressedVisually = pressed
        applyBackground()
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
            if isHighlighted, allowsHaptics {
                KeyboardFeedback.shared.keyDown()
            }
            setPressed(isHighlighted)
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
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (button: MathKeyButton, _) in
            button.applyBackground()
        }
        accessibilityTraits = [.button, .keyboardKey]
        layer.cornerRadius = KeyboardMetrics.keyCornerRadius
        layer.cornerCurve = .continuous
        layer.masksToBounds = false
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        label.numberOfLines = 1
        label.isUserInteractionEnabled = false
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
            iconView.widthAnchor.constraint(equalToConstant: 24),
            iconView.heightAnchor.constraint(equalToConstant: 24)
        ])
        applyBackground()
        addTarget(self, action: #selector(fire), for: .touchUpInside)
    }

    private func applyBackground() {
        backgroundColor = pressedVisually ? highlight : background
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = shadowOpacity
        layer.shadowRadius = 0
        layer.shadowOffset = CGSize(width: 0, height: 0.5)
    }

    private var background: UIColor {
        switch style {
        case .space:
            return UIColor { trait in
                trait.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.20) : .white
            }
        case .key, .template:
            return UIColor { trait in
                trait.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.18) : .white
            }
        case .icon:
            return .clear
        }
    }

    private var highlight: UIColor {
        switch style {
        case .space:
            return UIColor { trait in
                trait.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.32) : UIColor(white: 0.82, alpha: 1)
            }
        case .key, .template:
            return UIColor { trait in
                trait.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.30) : UIColor(white: 0.82, alpha: 1)
            }
        case .icon:
            return UIColor { trait in
                trait.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.16) : UIColor(white: 0, alpha: 0.08)
            }
        }
    }

    private var shadowOpacity: Float {
        guard style != .icon else { return 0 }
        return traitCollection.userInterfaceStyle == .dark ? 0 : 0.10
    }

    @objc private func fire() { onTap?() }
}
#endif
