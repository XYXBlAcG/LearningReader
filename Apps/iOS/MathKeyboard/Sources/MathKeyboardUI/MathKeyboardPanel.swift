#if canImport(UIKit)
import UIKit
import MathEditorCore

public enum MathKeyAction {
    case edit(FormulaEdit), undo, redo, trackpad(Int, Int)
}

public final class MathKeyboardPanel: UIView {
    public var onAction: ((MathKeyAction) -> Void)?
    public var onSwitchKeyboard: ((UIView, UIEvent) -> Void)?
    public var onToggleDraft: (() -> Void)?
    public var symbolOutput: SymbolOutput = .latex {
        didSet {
            guard oldValue != symbolOutput else { return }
            bodyCache.removeAll()
            reloadCurrentBody()
        }
    }
    public var matrixEditingState: MatrixEditingState? {
        didSet {
            guard oldValue != matrixEditingState else { return }
            guard selectedCategory == .matrix else { return }
            if let editor = matrixEditView, let state = matrixEditingState {
                editor.update(state: state, canTransform: canTransformMatrix)
            } else {
                reloadCurrentBody()
            }
        }
    }
    public var canTransformMatrix = false {
        didSet {
            guard oldValue != canTransformMatrix else { return }
            if selectedCategory == .matrix {
                if let editor = matrixEditView, let state = matrixEditingState {
                    editor.update(state: state, canTransform: canTransformMatrix)
                } else if matrixEditingState == nil {
                    reloadCurrentBody()
                }
            }
        }
    }
    public var needsGlobe = false { didSet { globe.isHidden = !needsGlobe } }

    private let root = UIStackView()
    private let categoryBar = KeyboardCategoryBar()
    private let favoritesRow = UIStackView()
    private let body = UIStackView()
    private let symbolRow = UIStackView()
    private let navigationRow = UIStackView()
    private let bottomRow = UIStackView()
    private let previousSlotButton = MathKeyButton(systemImage: "chevron.left.2", accessibility: "上一槽", style: .key)
    private let nextSlotButton = MathKeyButton(systemImage: "chevron.right.2", accessibility: "下一槽", style: .key)
    private let undoButton = MathKeyButton(systemImage: "arrow.uturn.backward", accessibility: "撤销", style: .key)
    private let redoButton = MathKeyButton(systemImage: "arrow.uturn.forward", accessibility: "重做", style: .key)
    private let globe = MathKeyButton(systemImage: "globe", accessibility: "切换输入法", style: .icon)
    private let draftButton = MathKeyButton(systemImage: "square.and.pencil", accessibility: "草稿模式", style: .icon)
    private let spaceKey = MathKeyButton(title: "", accessibility: "空格", style: .space)
    private let returnButton = MathKeyButton(title: "换行", accessibility: "换行", style: .key, fontSize: 18)
    private let deleteButton = MathKeyButton(systemImage: "delete.left", accessibility: "删除", style: .key, pointSize: 19)
    private lazy var deleteRepeatGesture = UILongPressGestureRecognizer(target: self, action: #selector(repeatDelete(_:)))
    private var deleteRepeatTimer: Timer?
    private var deleteRepetitions = 0
    private let trackpad = KeyboardTrackpad()
    private lazy var alternatePicker = KeyboardAlternatePicker(panel: self)
    private let trackpadDot = UIView()
    private var bodyHeight: NSLayoutConstraint!
    private var layout = KeyboardLayout.default
    private var selectedCategory: KeyboardCategory = .letters
    private var bodyCache: [KeyboardCategory: [UIStackView]] = [:]
    private weak var matrixEditView: MatrixEditBodyView?
    private var compact = false
    private var caseController = KeyboardCaseController()
    private var shiftButton: MathKeyButton?
    private var rows = 2
    private var columns = 2
    private var environment = MatrixEnvironment.bmatrix
    private var trackpadGeneration = 0

    public override init(frame: CGRect) {
        super.init(frame: frame)
        root.axis = .vertical
        root.spacing = KeyboardMetrics.spacing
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
        addLine(categoryBar, height: KeyboardMetrics.categoryHeight)
        favoritesRow.spacing = KeyboardMetrics.keySpacing
        favoritesRow.distribution = .fillEqually
        addLine(favoritesRow, height: KeyboardMetrics.favoritesHeight)
        body.axis = .vertical
        body.spacing = KeyboardMetrics.rowSpacing
        body.distribution = .fillEqually
        root.addArrangedSubview(body)
        bodyHeight = body.heightAnchor.constraint(equalToConstant: KeyboardMetrics.bodyNormalHeight)
        bodyHeight.priority = .defaultHigh
        bodyHeight.isActive = true
        symbolRow.spacing = KeyboardMetrics.keySpacing
        symbolRow.distribution = .fillEqually
        for value in ["{", "}", "(", ")", "^", "_", "\\", "$"] {
            symbolRow.addArrangedSubview(key(value) { [weak self] in self?.insertText(value) })
        }
        addLine(symbolRow, height: KeyboardMetrics.symbolsHeight)
        navigationRow.spacing = KeyboardMetrics.keySpacing
        navigationRow.distribution = .fillEqually
        previousSlotButton.onTap = { [weak self] in self?.emit(.previousSlot) }
        nextSlotButton.onTap = { [weak self] in self?.emit(.nextSlot) }
        undoButton.onTap = { [weak self] in self?.onAction?(.undo) }
        redoButton.onTap = { [weak self] in self?.onAction?(.redo) }
        for button in [previousSlotButton, undoButton, redoButton, nextSlotButton] {
            navigationRow.addArrangedSubview(button)
        }
        addLine(navigationRow, height: KeyboardMetrics.navigationHeight)
        bottomRow.spacing = KeyboardMetrics.spacing
        bottomRow.distribution = .fill
        globe.isHidden = true
        globe.onTouchEvent = { [weak self] event in
            guard let self, let event else { return }
            self.onSwitchKeyboard?(self.globe, event)
        }
        draftButton.onTap = { [weak self] in self?.onToggleDraft?() }
        spaceKey.onTap = { [weak self] in self?.emit(.text(" ")) }
        returnButton.onTap = { [weak self] in self?.emit(.text("\n")) }
        deleteButton.onTap = { [weak self] in self?.emit(.deleteBackward) }
        deleteRepeatGesture.minimumPressDuration = 0.35
        deleteRepeatGesture.allowableMovement = .greatestFiniteMagnitude
        deleteRepeatGesture.cancelsTouchesInView = true
        deleteButton.addGestureRecognizer(deleteRepeatGesture)
        for view in [globe, draftButton, spaceKey, returnButton, deleteButton] {
            bottomRow.addArrangedSubview(view)
        }
        let widths: [(UIView, CGFloat)] = [(globe, 44), (draftButton, 44), (returnButton, 64), (deleteButton, 52)]
        for (view, width) in widths {
            let constraint = view.widthAnchor.constraint(equalToConstant: width)
            constraint.priority = UILayoutPriority(999)
            constraint.isActive = true
        }
        spaceKey.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spaceKey.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addLine(bottomRow, height: KeyboardMetrics.bottomHeight)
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

    public func setDrafting(_ active: Bool) {
        draftButton.isOn = active
        draftButton.accessibilityLabel = active ? "返回直接输入" : "草稿模式"
    }

    public func setCompact(_ compact: Bool) {
        guard self.compact != compact else { return }
        self.compact = compact
        bodyCache.removeAll()
        applyLayout()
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
        deleteRepetitions = 0
        deleteButton.setPressed(false)
        trackpad.cancel()
        alternatePicker.cancel()
    }

    public func prepareFeedback() { KeyboardFeedback.shared.prepare() }

    public func preferredHeight(compact: Bool) -> CGFloat {
        KeyboardMetrics.panelHeight(
            compact: compact,
            showsFavorites: showsFavorites(compact),
            showsSymbols: showsSymbols(compact),
            showsNavigation: showsNavigation(compact)
        )
    }

    private func showsFavorites(_ compact: Bool) -> Bool { !compact && !layout.shortcuts.isEmpty }
    private func showsSymbols(_ compact: Bool) -> Bool { !compact && layout.showsSymbolRow }
    private func showsNavigation(_ compact: Bool) -> Bool { !compact && layout.showsNavigationRow }

    private func applyLayout() {
        if !layout.categories.contains(selectedCategory) { selectedCategory = layout.defaultCategory }
        categoryBar.configure(layout.categories, selected: selectedCategory)
        rebuildFavorites()
        favoritesRow.isHidden = !showsFavorites(compact)
        symbolRow.isHidden = !showsSymbols(compact)
        navigationRow.isHidden = !showsNavigation(compact)
        body.spacing = KeyboardMetrics.rowSpacing(compact: compact)
        bodyHeight.constant = KeyboardMetrics.bodyHeight(compact: compact)
        KeyboardFeedback.shared.isHapticsEnabled = layout.hapticsEnabled
        KeyboardFeedback.shared.isSoundEnabled = layout.keyClicksEnabled
        KeyboardFeedback.shared.prepare()
        reloadCurrentBody()
        setNeedsLayout()
    }

    private func rebuildFavorites() {
        for view in favoritesRow.arrangedSubviews {
            favoritesRow.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for shortcut in layout.shortcuts {
            switch shortcut {
            case .text(let value):
                favoritesRow.addArrangedSubview(key(value, alternates: KeyboardAlternate.options(for: value), style: .template) { [weak self] in
                    guard let self else { return }
                    self.insertText(value == "×" ? MathSymbol.multiplication.output(self.symbolOutput) : value)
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
        shiftButton = nil
        matrixEditView = nil
        if selectedCategory == .matrix {
            if let state = matrixEditingState {
                let editor = MatrixEditBodyView()
                editor.onSelectCell = { [weak self] row, column in self?.emit(.matrixCell(row: row, column: column)) }
                editor.onResize = { [weak self] rows, columns in self?.emit(.resizeMatrix(rows: rows, columns: columns)) }
                editor.onTranspose = { [weak self] in self?.emit(.transposeMatrix) }
                editor.update(state: state, canTransform: canTransformMatrix)
                matrixEditView = editor
                body.addArrangedSubview(editor)
            } else {
                for row in buildMatrixRows() { body.addArrangedSubview(row) }
            }
            return
        }
        let rows: [UIStackView]
        if let cached = bodyCache[selectedCategory] {
            rows = cached
        } else {
            rows = buildRows(for: selectedCategory)
            bodyCache[selectedCategory] = rows
        }
        for row in rows { body.addArrangedSubview(row) }
    }

    private func buildRows(for category: KeyboardCategory) -> [UIStackView] {
        switch category {
        case .letters:
            return buildLetterRows()
        case .math:
            let symbols = MathSymbol.allCases
            let rowSizes = [10, 9, 9, 9]
            var offset = 0
            return rowSizes.compactMap { count in
                guard offset < symbols.count else { return nil }
                let row = line()
                let end = min(offset + count, symbols.count)
                for symbol in symbols[offset..<end] {
                    row.addArrangedSubview(key(symbol.label, accessibility: symbol.label,
                                               alternates: KeyboardAlternate.options(for: symbol.label),
                                               style: .template) { [weak self] in
                        guard let self else { return }
                        self.insertText(symbol.output(self.symbolOutput))
                    })
                }
                offset = end
                return row
            }
        case .numbers:
            return [textRow(["1", "2", "3", "+", "-"]),
                    textRow(["4", "5", "6", "×", "/"]),
                    textRow(["7", "8", "9", "0", "."]),
                    textRow(["=", "<", ">", "(", ")"])]
        case .templates:
            let templates = FormulaTemplate.allCases.filter { $0 != .cubeRoot && $0 != .fourthRoot }
            return stride(from: 0, to: templates.count, by: 4).map { start in
                let row = line()
                for template in templates[start..<min(start + 4, templates.count)] {
                    row.addArrangedSubview(templateKey(template))
                }
                return row
            }
        case .matrix:
            return buildMatrixRows()
        }
    }

    private func buildLetterRows() -> [UIStackView] {
        var rows: [UIStackView] = []
        if !compact {
            rows.append(textRow(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]))
            rows.append(textRow(["+", "-", "×", "/", "="]))
        } else {
            rows.append(textRow(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]))
        }
        for letters in ["qwertyuiop", "asdfghjkl", "zxcvbnm"] {
            let row = line()
            if letters == "zxcvbnm" {
                let shift = MathKeyButton(systemImage: caseController.isUppercased ? "shift.fill" : "shift",
                                          accessibility: "切换大小写", style: .key, pointSize: 16)
                shift.onTap = { [weak self] in self?.toggleShift() }
                shiftButton = shift
                row.addArrangedSubview(shift)
            }
            for letter in letters {
                let value = caseController.isUppercased ? String(letter).uppercased() : String(letter)
                row.addArrangedSubview(key(value, accessibility: value,
                                           alternates: KeyboardAlternate.options(for: String(letter))) { [weak self] in
                    self?.insertText(value)
                })
            }
            rows.append(row)
        }
        return rows
    }

    private func buildMatrixRows() -> [UIStackView] {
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
        actions.addArrangedSubview(key("插入 \(rows)×\(columns) 矩阵",
                                       accessibility: "插入 \(rows) 行 \(columns) 列矩阵") { [weak self] in
            guard let self, let configuration = try? MatrixConfiguration(rows: self.rows, columns: self.columns, environment: self.environment) else { return }
            self.emit(.matrix(configuration))
        })
        return [buildMatrixDimensionRow(), environmentRow, actions]
    }

    private func buildMatrixDimensionRow() -> UIStackView {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 6
        row.distribution = .fill
        let preview = MatrixShapePreviewView(rows: rows, columns: columns)
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.widthAnchor.constraint(equalToConstant: 64).isActive = true
        row.addArrangedSubview(preview)
        let steppers = UIStackView()
        steppers.axis = .horizontal
        steppers.spacing = 4
        steppers.distribution = .fillEqually
        steppers.addArrangedSubview(matrixStepper(label: "\(rows) 行",
                                                  decreaseAccessibility: "减少行数",
                                                  increaseAccessibility: "增加行数",
                                                  canDecrease: rows > 1,
                                                  canIncrease: rows < 6,
                                                  decrease: { [weak self] in self?.adjustMatrix(rows: -1, columns: 0) },
                                                  increase: { [weak self] in self?.adjustMatrix(rows: 1, columns: 0) }))
        steppers.addArrangedSubview(matrixStepper(label: "\(columns) 列",
                                                  decreaseAccessibility: "减少列数",
                                                  increaseAccessibility: "增加列数",
                                                  canDecrease: columns > 1,
                                                  canIncrease: columns < 6,
                                                  decrease: { [weak self] in self?.adjustMatrix(rows: 0, columns: -1) },
                                                  increase: { [weak self] in self?.adjustMatrix(rows: 0, columns: 1) }))
        row.addArrangedSubview(steppers)
        return row
    }

    private func matrixStepper(label text: String, decreaseAccessibility: String, increaseAccessibility: String,
                               canDecrease: Bool, canIncrease: Bool,
                               decrease: @escaping () -> Void, increase: @escaping () -> Void) -> UIStackView {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 3
        stack.distribution = .fillEqually
        let minus = key("−", accessibility: decreaseAccessibility, action: decrease)
        minus.isEnabled = canDecrease
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.8
        label.numberOfLines = 1
        let plus = key("+", accessibility: increaseAccessibility, action: increase)
        plus.isEnabled = canIncrease
        stack.addArrangedSubview(minus)
        stack.addArrangedSubview(label)
        stack.addArrangedSubview(plus)
        return stack
    }

    private func adjustMatrix(rows rowDelta: Int, columns columnDelta: Int) {
        rows = min(6, max(1, rows + rowDelta))
        columns = min(6, max(1, columns + columnDelta))
        KeyboardFeedback.shared.selectionChanged()
        reloadCurrentBody()
    }

    private func addLine(_ view: UIView, height: CGFloat) {
        root.addArrangedSubview(view)
        let constraint = view.heightAnchor.constraint(equalToConstant: height)
        constraint.priority = .defaultHigh
        constraint.isActive = true
    }

    private func line() -> UIStackView {
        let row = UIStackView()
        row.spacing = KeyboardMetrics.keySpacing
        row.distribution = .fillEqually
        return row
    }

    private func textRow(_ values: [String]) -> UIStackView {
        let row = line()
        for value in values {
            row.addArrangedSubview(key(value, alternates: KeyboardAlternate.options(for: value), style: .template) { [weak self] in
                guard let self else { return }
                self.insertText(value == "×" ? MathSymbol.multiplication.output(self.symbolOutput) : value)
            })
        }
        return row
    }

    private func templateKey(_ template: FormulaTemplate) -> MathKeyButton {
        key(template.label, accessibility: template.name,
            alternates: template == .squareRoot ? KeyboardAlternate.roots : [], style: .template) { [weak self] in
            self?.emit(.template(template))
        }
    }

    private func key(_ title: String, accessibility: String? = nil, alternates: [KeyboardAlternate] = [],
                     style: MathKeyButton.Style = .key, action: @escaping () -> Void) -> MathKeyButton {
        let fontSize = style == .template ? KeyboardMetrics.templateFontSize : KeyboardMetrics.keyFontSize
        let button = MathKeyButton(title: title, accessibility: accessibility, style: style, fontSize: fontSize)
        button.onTap = action
        alternatePicker.bind(button, options: alternates)
        return button
    }

    private func toggleShift() {
        caseController.toggleShift(at: Date.timeIntervalSinceReferenceDate)
        KeyboardFeedback.shared.selectionChanged()
        bodyCache[.letters] = nil
        reloadCurrentBody()
        updateShiftButton()
    }

    private func updateShiftButton() {
        shiftButton?.setImage(UIImage(systemName: caseController.isUppercased ? "shift.fill" : "shift",
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .regular)))
        shiftButton?.isOn = caseController.isCapsLocked
    }

    private func insertText(_ value: String) {
        emit(.text(value))
        guard caseController.isUppercased else { return }
        let previous = caseController.state
        caseController.didInsertText(value)
        guard caseController.state != previous else { return }
        bodyCache[.letters] = nil
        if selectedCategory == .letters { reloadCurrentBody() }
        updateShiftButton()
    }

    private func emit(_ command: FormulaEdit) { onAction?(.edit(command)) }

    @objc private func repeatDelete(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            deleteRepetitions = 0
            deleteButton.setPressed(true)
            KeyboardFeedback.shared.selectionChanged()
            emit(.deleteBackward)
            scheduleDelete(after: DeleteRepeatSchedule.initialDelay)
        case .ended, .cancelled, .failed:
            deleteRepeatTimer?.invalidate()
            deleteRepeatTimer = nil
            deleteButton.setPressed(false)
        default:
            break
        }
    }

    private func scheduleDelete(after delay: TimeInterval) {
        deleteRepeatTimer?.invalidate()
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.emit(.deleteBackward)
            self.deleteRepetitions += 1
            self.scheduleDelete(after: DeleteRepeatSchedule.interval(after: self.deleteRepetitions))
        }
        RunLoop.main.add(timer, forMode: .common)
        deleteRepeatTimer = timer
    }

    private func beginTrackpad() {
        trackpadGeneration += 1
        trackpadDot.isHidden = false
        trackpadDot.alpha = 0
        let size = CGSize(width: 3, height: 24)
        trackpadDot.bounds = CGRect(origin: .zero, size: size)
        trackpadDot.center = CGPoint(x: bounds.midX, y: bounds.midY)
        UIView.animate(withDuration: 0.14, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.root.alpha = 0.55
            self.trackpadDot.alpha = 1
        }
        KeyboardFeedback.shared.modeChange()
    }

    private func endTrackpad() {
        trackpadGeneration += 1
        let generation = trackpadGeneration
        UIView.animate(withDuration: 0.14, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.root.alpha = 1
            self.trackpadDot.alpha = 0
        } completion: { _ in
            guard self.trackpadGeneration == generation else { return }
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
