#if canImport(UIKit)
import UIKit
import MathEditorCore

final class KeyboardCategoryBar: UIView {
    var onSelect: ((KeyboardCategory) -> Void)?
    private(set) var selected: KeyboardCategory = .letters
    private let stack = UIStackView()
    private var buttons: [KeyboardCategory: UIButton] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.axis = .horizontal
        stack.spacing = 3
        stack.distribution = .fillEqually
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { return nil }

    func configure(_ categories: [KeyboardCategory], selected: KeyboardCategory) {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        buttons.removeAll()
        self.selected = categories.contains(selected) ? selected : (categories.first ?? .letters)
        for category in categories {
            let button = UIButton(type: .system)
            var configuration = UIButton.Configuration.plain()
            configuration.title = category.title
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
            configuration.background.cornerRadius = 9
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var outgoing = incoming
                outgoing.font = .systemFont(ofSize: KeyboardMetrics.categoryFontSize, weight: .medium)
                return outgoing
            }
            button.configuration = configuration
            button.accessibilityLabel = "分类：" + category.title
            button.addAction(UIAction { [weak self] _ in self?.select(category, notify: true) }, for: .touchUpInside)
            buttons[category] = button
            stack.addArrangedSubview(button)
        }
        updateSelection()
    }

    func select(_ category: KeyboardCategory, notify: Bool) {
        guard buttons[category] != nil else { return }
        selected = category
        updateSelection()
        if notify { onSelect?(category) }
    }

    private func updateSelection() {
        for (category, button) in buttons {
            var configuration = button.configuration
            let isSelected = category == selected
            configuration?.baseForegroundColor = isSelected ? .label : .secondaryLabel
            configuration?.background.backgroundColor = isSelected
                ? UIColor { trait in trait.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.22) : .white }
                : .clear
            button.configuration = configuration
            button.accessibilityTraits = isSelected ? [.button, .selected] : [.button]
        }
    }
}
#endif
