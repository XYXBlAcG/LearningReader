#if canImport(UIKit)
import UIKit
import MathEditorCore

public enum MathKeyAction {
    case edit(FormulaEdit), undo, redo, trackpad(Int, Int)
}

public final class MathKeyboardPanel: UIView {
    public var onAction: ((MathKeyAction) -> Void)?
    public var onSwitchKeyboard: ((UIView, UIEvent) -> Void)?
    public var onDismiss: (() -> Void)? {
        didSet { dismissButton.isHidden = onDismiss == nil }
    }
    public var symbolOutput: SymbolOutput = .latex {
        didSet {
            guard oldValue != symbolOutput else { return }
            bodyCache.removeAll()
            reloadCurrentBody()
        }
    }
    public var canTransformMatrix = false {
        didSet {
            guard oldValue != canTransformMatrix else { return }
            if selectedCategory == .matrix { reloadCurrentBody() }
        }
    }
    public var needsGlobe = false { didSet { globe.isHidden = !needsGlobe } }
    public var usesBlurBackground = true {
        didSet { backgroundEffect.isHidden = !usesBlurBackground }
    }

    private let backgroundEffect = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let root = UIStackView()
    private let categoryBar = KeyboardCategoryBar()
    private let favoritesRow = UIStackView()
    private let body = UIStackView()
    private let symbolRow = UIStackView()
    private let navigationRow = UIStackView()
    private let bottomRow = UIStackView()
    private let previousSlotButton = MathKeyButton(systemImage: "arrow.left.to.line", accessibility: "上一槽", style: .key)
    private let nextSlotButton = MathKeyButton(systemImage: "arrow.right.to.line", accessibility: "下一槽", style: .key)
    private let undoButton = MathKeyButton(systemImage: "arrow.uturn.backward", accessibility: "撤销", style: .key)
    private let redoButton = MathKeyButton(systemImage: "arrow.uturn.forward", accessibility: "重做", style: .key)
    private let globe = MathKeyButton(systemImage: "globe", accessibility: "切换输入法", style: .icon)
    private let spaceKey = MathKeyButton(title: "空格", accessibility: "空格", style: .space)
    private let dismissButton = MathKeyButton(systemImage: "keyboard.chevron.compact.down", accessibility: "收起键盘", style: .icon)
    private let returnButton = MathKeyButton(title: "换行", accessibility: "换行", style: .key)
    private let deleteButton = MathKeyButton(title: "⌫", accessibility: "删除", style: .key)
    private lazy var deleteRepeatGesture = UILongPressGestureRecognizer(target: self, action: #selector(repeatDelete(_:)))
    private var deleteRepeatTimer: Timer?
    private let trackpad = KeyboardTrackpad()
    private lazy var alternatePicker = KeyboardAlternatePicker(panel: self)
    private let trackpadOverlay = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    private let trackpadLabel = UILabel()
    private let trackpadDot = UIView()
    private enum Metrics {
        static let spacing: CGFloat = 5
        static let category: CGFloat = 30
        static let favorites: CGFloat = 34
        static let bodyNormal: CGFloat = 170
        static let bodyCompact: CGFloat = 130
        static let symbols: CGFloat = 28
        static let navigation: CGFloat = 36
        static let bottom: CGFloat = 42
        static let globe: CGFloat = 44
        static let dismiss: CGFloat = 44
        static let returnKey: CGFloat = 64
        static let delete: CGFloat = 52
    }
    private var bodyHeight: NSLayoutConstraint!
    private var layout = KeyboardLayout.default
    private var selectedCategory: KeyboardCategory = .letters
    private var bodyCache: [KeyboardCategory: [UIStackView]] = [:]
    private var uppercase = false
    private var rows = 2
    private var columns = 2
    private var environment = MatrixEnvironment.bmatrix
    private var trackpadGeneration = 0

    public override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundEffect.isUserInteractionEnabled = false
        backgroundEffect.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backgroundEffect)
        NSLayoutConstraint.activate([
            backgroundEffect.leadingAnchor.constraint(equalTo: leadingAnchor),
            backgroundEffect.trailingAnchor.constraint(equalTo: trailingAnchor),
            backgroundEffect.topAnchor.constraint(equalTo: topAnchor),
            backgroundEffect.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        root.axis = .vertical
        root.spacing = Metrics.spacing
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: leadingAnchor),
            root.trailingAnchor.constraint(equalTo: trailingAnchor),
            root.topAnchor.constraint(equalTo: topAnchor),
            root.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        categoryBar.onSelect = { [weak self] category in
            guard let self else { return }
            self.selectedCategory = category
            KeyboardFeedback.shared.modeChange()
            self.reloadCurrentBody()
        }
        addLine(categoryBar, height: Metrics.category)
        favoritesRow.spacing = 5
        favoritesRow.distribution = .fillEqually
        addLine(favoritesRow, height: Metrics.favorites)
        body.axis = .vertical
        body.spacing = 5
        body.distribution = .fillEqually
        root.addArrangedSubview(body)
        bodyHeight = body.heightAnchor.constraint(equalToConstant: Metrics.bodyNormal)
        bodyHeight.priority = .defaultHigh
        bodyHeight.isActive = true
        symbolRow.spacing = 4
        symbolRow.distribution = .fillEqually
        for value in ["{", "}", "(", ")", "^", "_", "\\", "$"] {
            symbolRow.addArrangedSubview(key(value) { [weak self] in self?.emit(.text(value)) })
        }
        addLine(symbolRow, height: Metrics.symbols)
        navigationRow.spacing = 5
        navigationRow.distribution = .fillEqually
        previousSlotButton.onTap = { [weak self] in self?.emit(.previousSlot) }
        nextSlotButton.onTap = { [weak self] in self?.emit(.nextSlot) }
        undoButton.onTap = { [weak self] in self?.onAction?(.undo) }
        redoButton.onTap = { [weak self] in self?.onAction?(.redo) }
        for button in [previousSlotButton, undoButton, redoButton, nextSlotButton] {
            navigationRow.addArrangedSubview(button)
        }
        addLine(navigationRow, height: Metrics.navigation)
        bottomRow.spacing = 5
        bottomRow.distribution = .fill
        globe.isHidden = true
        globe.onTouchEvent = { [weak self] event in
            guard let self, let event else { return }
            self.onSwitchKeyboard?(self.globe, event)
        }
        spaceKey.onTap = { [weak self] in self?.emit(.text(" ")) }
        dismissButton.onTap = { [weak self] in self?.onDismiss?() }
        dismissButton.isHidden = true
        returnButton.onTap = { [weak self] in self?.emit(.text("\n")) }
        deleteButton.onTap = { [weak self] in self?.emit(.deleteBackward) }
        deleteRepeatGesture.minimumPressDuration = 0.35
        deleteRepeatGesture.allowableMovement = .greatestFiniteMagnitude
        deleteRepeatGesture.cancelsTouchesInView = true
        deleteButton.addGestureRecognizer(deleteRepeatGesture)
        for view in [globe, spaceKey, dismissButton, returnButton, deleteButton] {
            bottomRow.addArrangedSubview(view)
        }
        let switchWidth = globe.widthAnchor.constraint(equalToConstant: Metrics.globe)
        let dismissWidth = dismissButton.widthAnchor.constraint(equalToConstant: Metrics.dismiss)
        for width in [switchWidth, dismissWidth] {
            width.priority = UILayoutPriority(999)
            width.isActive = true
        }
        returnButton.widthAnchor.constraint(equalToConstant: Metrics.returnKey).isActive = true
        deleteButton.widthAnchor.constraint(equalToConstant: Metrics.delete).isActive = true
        spaceKey.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spaceKey.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addLine(bottomRow, height: Metrics.bottom)
        trackpadOverlay.alpha = 0
        trackpadOverlay.isHidden = true
        trackpadOverlay.isUserInteractionEnabled = false
        trackpadOverlay.translatesAutoresizingMaskIntoConstraints = false
        addSubview(trackpadOverlay)
        NSLayoutConstraint.activate([
            trackpadOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            trackpadOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            trackpadOverlay.topAnchor.constraint(equalTo: topAnchor),
            trackpadOverlay.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        trackpadLabel.text = "滑动移动光标"
        trackpadLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        trackpadLabel.textColor = .secondaryLabel
        trackpadLabel.textAlignment = .center
        trackpadLabel.translatesAutoresizingMaskIntoConstraints = false
        trackpadOverlay.contentView.addSubview(trackpadLabel)
        NSLayoutConstraint.activate([
            trackpadLabel.centerXAnchor.constraint(equalTo: trackpadOverlay.contentView.centerXAnchor),
            trackpadLabel.topAnchor.constraint(equalTo: trackpadOverlay.contentView.topAnchor, constant: 8)
        ])
        trackpadDot.backgroundColor = .label
        trackpadDot.layer.cornerRadius = 1.5
        trackpadDot.layer.shadowColor = UIColor.black.cgColor
        trackpadDot.layer.shadowOpacity = 0.18
        trackpadDot.layer.shadowRadius = 4
        trackpadDot.isHidden = true
        trackpadDot.isUserInteractionEnabled = false
        addSubview(trackpadDot)
        trackpad.onBegin = { [weak self] in self?.beginTrackpad() }
        trackpad.onEnd = { [weak self] in self?.endTrackpad() }
        trackpad.onMove = { [weak self] horizontal, vertical in
            guard let self else { return }
            KeyboardFeedback.shared.selectionChanged()
            self.onAction?(.trackpad(horizontal, vertical))
        }
        trackpad.onPoint = { [weak self] point in self?.moveTrackpadDot(to: point) }
        spaceKey.allowsTrackpad = true
        alternatePicker.onChoose = { [weak self] choice in
            guard let self else { return }
            self.emit(choice.edit(output: self.symbolOutput))
        }
        trackpad.attach(in: self)
        applyLayout()
    }

    public required init?(coder: NSCoder) { return nil }

    deinit {
        deleteRepeatTimer?.invalidate()
    }

    public func update(previous: Bool, next: Bool, undo: Bool, redo: Bool) {
        previousSlotButton.isEnabled = previous
        nextSlotButton.isEnabled = next
        undoButton.isEnabled = undo
        redoButton.isEnabled = redo
    }

    public func setCompact(_ compact: Bool) {
        bodyHeight.constant = compact ? Metrics.bodyCompact : Metrics.bodyNormal
    }

    public func configure(_ newLayout: KeyboardLayout) {
        let previousDefault = layout.defaultCategory
        layout = newLayout.normalized()
        if previousDefault != layout.defaultCategory {
            selectedCategory = layout.defaultCategory
        }
        applyLayout()
    }

    public func cancelTracking() {
        deleteRepeatTimer?.invalidate()
        deleteRepeatTimer = nil
        trackpad.cancel()
        alternatePicker.cancel()
    }

    public func prepareFeedback() { KeyboardFeedback.shared.prepare() }

    public func preferredHeight(compact: Bool) -> CGFloat {
        var height = Metrics.category + (compact ? Metrics.bodyCompact : Metrics.bodyNormal) + Metrics.bottom
        var count = 3
        if !layout.shortcuts.isEmpty { height += Metrics.favorites; count += 1 }
        if layout.showsSymbolRow { height += Metrics.symbols; count += 1 }
        if layout.showsNavigationRow { height += Metrics.navigation; count += 1 }
        return height + CGFloat(count - 1) * Metrics.spacing
    }

    private func applyLayout() {
        if !layout.categories.contains(selectedCategory) { selectedCategory = layout.defaultCategory }
        categoryBar.configure(layout.categories, selected: selectedCategory)
        rebuildFavorites()
        symbolRow.isHidden = !layout.showsSymbolRow
        navigationRow.isHidden = !layout.showsNavigationRow
        KeyboardFeedback.shared.isEnabled = layout.hapticsEnabled
        KeyboardFeedback.shared.prepare()
        reloadCurrentBody()
        setNeedsLayout()
    }

    private func rebuildFavorites() {
        for view in favoritesRow.arrangedSubviews {
            favoritesRow.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        favoritesRow.isHidden = layout.shortcuts.isEmpty
        for shortcut in layout.shortcuts {
            switch shortcut {
            case .text(let value):
                favoritesRow.addArrangedSubview(key(value, alternates: KeyboardAlternate.options(for: value)) { [weak self] in
                    guard let self else { return }
                    self.emit(.text(value == "×" ? MathSymbol.multiplication.output(self.symbolOutput) : value))
                })
            case .template(let template):
                favoritesRow.addArrangedSubview(templateKey(template))
            }
        }
    }

    private func reloadCurrentBody() {
        for view in body.arrangedSubviews {
            body.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let rows: [UIStackView]
        if selectedCategory == .matrix {
            rows = buildMatrixRows()
        } else {
            if let cached = bodyCache[selectedCategory] {
                rows = cached
            } else {
                rows = buildRows(for: selectedCategory)
                bodyCache[selectedCategory] = rows
            }
        }
        for row in rows { body.addArrangedSubview(row) }
    }

    private func buildRows(for category: KeyboardCategory) -> [UIStackView] {
        switch category {
        case .letters:
            var rows = [textRow(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]),
                        textRow(["+", "-", "×", "/", "="])]
            for letters in ["qwertyuiop", "asdfghjkl", "zxcvbnm"] {
                let row = textRow(letters.map { uppercase ? String($0).uppercased() : String($0) })
                if letters == "zxcvbnm" {
                    row.insertArrangedSubview(key(uppercase ? "⇧●" : "⇧", accessibility: "切换大小写") { [weak self] in
                        guard let self else { return }
                        self.uppercase.toggle()
                        self.bodyCache[.letters] = nil
                        self.reloadCurrentBody()
                    }, at: 0)
                }
                rows.append(row)
            }
            return rows
        case .math:
            let symbols = MathSymbol.allCases
            let width = (symbols.count + 2) / 3
            return stride(from: 0, to: symbols.count, by: width).map { start in
                let row = line()
                for symbol in symbols[start..<min(start + width, symbols.count)] {
                    row.addArrangedSubview(key(symbol.label, accessibility: symbol.label, alternates: KeyboardAlternate.options(for: symbol.label)) { [weak self] in
                        guard let self else { return }
                        self.emit(.text(symbol.output(self.symbolOutput)))
                    })
                }
                return row
            }
        case .numbers:
            return [textRow(["1", "2", "3", "+", "-"]),
                    textRow(["4", "5", "6", "×", "/"]),
                    textRow(["7", "8", "9", "0", ".", "="])]
        case .templates:
            let templates = FormulaTemplate.allCases.filter { $0 != .cubeRoot && $0 != .fourthRoot }
            return stride(from: 0, to: templates.count, by: 6).map { start in
                let row = line()
                for template in templates[start..<min(start + 6, templates.count)] {
                    row.addArrangedSubview(templateKey(template))
                }
                return row
            }
        case .matrix:
            return buildMatrixRows()
        }
    }

    private func buildMatrixRows() -> [UIStackView] {
        let dimensions = line()
        for isRow in [true, false] {
            dimensions.addArrangedSubview(key("−") { [weak self] in
                guard let self else { return }
                if isRow { self.rows = max(1, self.rows - 1) } else { self.columns = max(1, self.columns - 1) }
                KeyboardFeedback.shared.selectionChanged()
                self.reloadCurrentBody()
            })
            let label = UILabel()
            label.text = isRow ? "\(rows) 行" : "\(columns) 列"
            label.textAlignment = .center
            label.font = .systemFont(ofSize: 13, weight: .medium)
            label.textColor = .secondaryLabel
            label.adjustsFontSizeToFitWidth = true
            dimensions.addArrangedSubview(label)
            dimensions.addArrangedSubview(key("+") { [weak self] in
                guard let self else { return }
                if isRow { self.rows = min(6, self.rows + 1) } else { self.columns = min(6, self.columns + 1) }
                KeyboardFeedback.shared.selectionChanged()
                self.reloadCurrentBody()
            })
        }
        let environments = UISegmentedControl(items: MatrixEnvironment.allCases.map(\.label))
        environments.selectedSegmentIndex = MatrixEnvironment.allCases.firstIndex(of: environment) ?? 0
        environments.addAction(UIAction { [weak self, weak environments] _ in
            guard let self, let environments else { return }
            self.environment = MatrixEnvironment.allCases[environments.selectedSegmentIndex]
        }, for: .valueChanged)
        let environmentRow = line()
        environmentRow.alignment = .center
        environments.heightAnchor.constraint(equalToConstant: 32).isActive = true
        environmentRow.addArrangedSubview(environments)
        let actions = line()
        actions.addArrangedSubview(key("插入") { [weak self] in
            guard let self, let configuration = try? MatrixConfiguration(rows: self.rows, columns: self.columns, environment: self.environment) else { return }
            self.emit(.matrix(configuration))
        })
        let resize = key("应用尺寸") { [weak self] in
            guard let self else { return }
            self.emit(.resizeMatrix(rows: self.rows, columns: self.columns))
        }
        resize.isEnabled = canTransformMatrix
        actions.addArrangedSubview(resize)
        let transpose = key("转置") { [weak self] in self?.emit(.transposeMatrix) }
        transpose.isEnabled = canTransformMatrix
        actions.addArrangedSubview(transpose)
        return [dimensions, environmentRow, actions]
    }

    private func addLine(_ view: UIView, height: CGFloat) {
        root.addArrangedSubview(view)
        let constraint = view.heightAnchor.constraint(equalToConstant: height)
        constraint.priority = .defaultHigh
        constraint.isActive = true
    }

    private func line() -> UIStackView {
        let row = UIStackView()
        row.spacing = 4
        row.distribution = .fillEqually
        return row
    }

    private func textRow(_ values: [String]) -> UIStackView {
        let row = line()
        for value in values {
            row.addArrangedSubview(key(value, alternates: KeyboardAlternate.options(for: value)) { [weak self] in
                guard let self else { return }
                self.emit(.text(value == "×" ? MathSymbol.multiplication.output(self.symbolOutput) : value))
            })
        }
        return row
    }

    private func templateKey(_ template: FormulaTemplate) -> MathKeyButton {
        key(template.label, accessibility: template.name, alternates: template == .squareRoot ? KeyboardAlternate.roots : []) { [weak self] in self?.emit(.template(template)) }
    }

    private func key(_ title: String, accessibility: String? = nil, alternates: [KeyboardAlternate] = [], action: @escaping () -> Void) -> MathKeyButton {
        let button = MathKeyButton(title: title, accessibility: accessibility)
        button.onTap = action
        button.allowsTrackpad = true
        alternatePicker.bind(button, options: alternates)
        return button
    }

    private func emit(_ command: FormulaEdit) { onAction?(.edit(command)) }

    @objc private func repeatDelete(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            KeyboardFeedback.shared.selectionChanged()
            emit(.deleteBackward)
            deleteRepeatTimer?.invalidate()
            let timer = Timer(timeInterval: 0.075, repeats: true) { [weak self] _ in
                self?.emit(.deleteBackward)
            }
            RunLoop.main.add(timer, forMode: .common)
            deleteRepeatTimer = timer
        case .ended, .cancelled, .failed:
            deleteRepeatTimer?.invalidate()
            deleteRepeatTimer = nil
        default:
            break
        }
    }

    private func beginTrackpad() {
        trackpadGeneration += 1
        trackpadOverlay.isHidden = false
        trackpadDot.isHidden = false
        trackpadOverlay.alpha = 0
        trackpadDot.alpha = 0
        let size = CGSize(width: 3, height: 28)
        trackpadDot.bounds = CGRect(origin: .zero, size: size)
        trackpadDot.center = CGPoint(x: bounds.midX, y: bounds.midY)
        UIView.animate(withDuration: 0.16, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.trackpadOverlay.alpha = 1
            self.root.alpha = 0.28
            self.trackpadDot.alpha = 1
        }
        KeyboardFeedback.shared.modeChange()
    }

    private func endTrackpad() {
        trackpadGeneration += 1
        let generation = trackpadGeneration
        UIView.animate(withDuration: 0.16, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.trackpadOverlay.alpha = 0
            self.root.alpha = 1
            self.trackpadDot.alpha = 0
        } completion: { _ in
            guard self.trackpadGeneration == generation else { return }
            self.trackpadOverlay.isHidden = true
            self.trackpadDot.isHidden = true
        }
        KeyboardFeedback.shared.modeChange()
    }

    private func moveTrackpadDot(to point: CGPoint) {
        let inset: CGFloat = 20
        trackpadDot.center = CGPoint(
            x: min(max(point.x, inset), max(inset, bounds.width - inset)),
            y: min(max(point.y, inset), max(inset, bounds.height - inset))
        )
    }
}
#endif
