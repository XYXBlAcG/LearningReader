import UIKit
import MathEditorCore
import MathKeyboardUI

final class KeyboardViewController: UIInputViewController, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }

    private lazy var host = HostEditor(port: KeyboardProxyAdapter(controller: self))
    private let panel = MathKeyboardPanel()
    private let root = UIStackView()
    private let draftBar = UIStackView()
    private let draftText = UILabel()
    private let insertButton = UIButton(type: .system)
    private let clearButton = UIButton(type: .system)
    private let backgroundEffect = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let backgroundTint = UIView()
    private var buffer = FormulaBuffer()
    private var output = FormulaOutput.plain
    private var symbols = SymbolOutput.latex
    private var layout = KeyboardLayout.restrictedDefault
    private var keyboardHeight: NSLayoutConstraint?
    private var lastKeyboardHeight: CGFloat = 0
    private var lastLayout: KeyboardLayout?
    private var draftMode = false

    override func viewDidLoad() {
        super.viewDidLoad()
        primaryLanguage = "zh-Hans"
        view.backgroundColor = .clear
        backgroundEffect.isUserInteractionEnabled = false
        backgroundEffect.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(backgroundEffect)
        backgroundTint.isUserInteractionEnabled = false
        backgroundTint.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(backgroundTint)
        NSLayoutConstraint.activate([
            backgroundEffect.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backgroundEffect.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backgroundEffect.topAnchor.constraint(equalTo: view.topAnchor),
            backgroundEffect.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backgroundTint.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backgroundTint.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backgroundTint.topAnchor.constraint(equalTo: view.topAnchor),
            backgroundTint.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        updateBackgroundTint()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (controller: KeyboardViewController, _) in
            controller.updateBackgroundTint()
        }
        root.axis = .vertical
        root.spacing = KeyboardMetrics.spacing
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: KeyboardMetrics.sideInset),
            root.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -KeyboardMetrics.sideInset),
            root.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            root.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -6)
        ])
        configureDraftBar()
        root.addArrangedSubview(draftBar)
        draftBar.isHidden = true
        panel.onAction = { [weak self] action in self?.perform(action) }
        panel.onSwitchKeyboard = { [weak self] view, event in self?.handleInputModeList(from: view, with: event) }
        panel.onToggleDraft = { [weak self] in self?.toggleDraft() }
        root.addArrangedSubview(panel)
        NotificationCenter.default.addObserver(self, selector: #selector(stop),
                                               name: .NSExtensionHostWillResignActive, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reloadLayout),
                                               name: .NSExtensionHostDidBecomeActive, object: nil)
        reloadLayout()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        panel.needsGlobe = needsInputModeSwitchKey
        reloadLayout()
        panel.prepareFeedback()
        view.setNeedsLayout()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let compact = traitCollection.verticalSizeClass == .compact
        panel.setCompact(compact)
        updateKeyboardHeight(animated: false)
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        host.hostDidChange()
        refresh()
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        host.hostDidChange()
        refresh()
    }

    override func viewWillDisappear(_ animated: Bool) {
        stop()
        host.endSession()
        super.viewWillDisappear(animated)
    }

    @objc private func stop() { panel.cancelTracking() }

    @objc private func reloadLayout() {
        let layout = KeyboardLayoutStore.isSharedAvailable
            ? KeyboardLayoutStore.shared.load(readOnly: true) : .restrictedDefault
        guard lastLayout != layout else { return }
        lastLayout = layout
        apply(layout)
        view.setNeedsLayout()
    }

    private func apply(_ layout: KeyboardLayout) {
        self.layout = layout
        output = layout.preferredOutput ?? .plain
        symbols = layout.preferredSymbols ?? .latex
        panel.symbolOutput = symbols
        panel.configure(layout)
        refresh()
    }

    private func updateBackgroundTint() {
        backgroundTint.backgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.04) : UIColor(white: 0, alpha: 0.06)
        }
    }

    private func configureDraftBar() {
        draftBar.axis = .horizontal
        draftBar.spacing = 6
        draftBar.alignment = .center
        let height = draftBar.heightAnchor.constraint(equalToConstant: KeyboardMetrics.draftBarHeight)
        height.priority = .defaultHigh
        height.isActive = true
        draftText.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        draftText.textColor = .secondaryLabel
        draftText.numberOfLines = 1
        draftText.lineBreakMode = .byTruncatingMiddle
        draftText.accessibilityLabel = "草稿公式"
        draftText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        draftText.setContentHuggingPriority(.defaultLow, for: .horizontal)
        var insertConfiguration = UIButton.Configuration.filled()
        insertConfiguration.title = "插入"
        insertConfiguration.cornerStyle = .capsule
        insertConfiguration.baseBackgroundColor = .tintColor
        insertConfiguration.baseForegroundColor = .white
        insertConfiguration.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
        insertButton.configuration = insertConfiguration
        insertButton.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        insertButton.addAction(UIAction { [weak self] _ in self?.insertDraft() }, for: .touchUpInside)
        let insertWidth = insertButton.widthAnchor.constraint(equalToConstant: 56)
        insertWidth.priority = UILayoutPriority(999)
        insertWidth.isActive = true
        var clearConfiguration = UIButton.Configuration.plain()
        clearConfiguration.image = UIImage(systemName: "trash",
                                           withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .regular))
        clearConfiguration.baseForegroundColor = .secondaryLabel
        clearConfiguration.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
        clearButton.configuration = clearConfiguration
        clearButton.accessibilityLabel = "清空草稿"
        clearButton.addAction(UIAction { [weak self] _ in self?.clearDraft() }, for: .touchUpInside)
        let clearWidth = clearButton.widthAnchor.constraint(equalToConstant: 32)
        clearWidth.priority = UILayoutPriority(999)
        clearWidth.isActive = true
        draftBar.addArrangedSubview(draftText)
        draftBar.addArrangedSubview(insertButton)
        draftBar.addArrangedSubview(clearButton)
    }

    private func updateKeyboardHeight(animated: Bool) {
        let compact = traitCollection.verticalSizeClass == .compact
        var height = 6 + panel.preferredHeight(compact: compact) + 6 + view.safeAreaInsets.bottom
        if draftMode { height += KeyboardMetrics.draftBarHeight + root.spacing }
        guard abs(height - lastKeyboardHeight) > 0.5 else { return }
        lastKeyboardHeight = height
        if keyboardHeight == nil {
            let constraint = view.heightAnchor.constraint(equalToConstant: height)
            constraint.priority = .defaultHigh
            constraint.isActive = true
            keyboardHeight = constraint
        } else if animated {
            UIView.animate(withDuration: 0.2) {
                self.keyboardHeight?.constant = height
                self.view.layoutIfNeeded()
            }
        } else {
            keyboardHeight?.constant = height
        }
    }

    private func toggleDraft() {
        panel.cancelTracking()
        if !draftMode { host.endSession() }
        draftMode.toggle()
        panel.setDrafting(draftMode)
        draftBar.isHidden = !draftMode
        refresh()
        updateKeyboardHeight(animated: true)
    }

    private func insertDraft() {
        guard !buffer.latex.isEmpty else { return }
        host.endSession()
        textDocumentProxy.insertText(output.wrap(buffer.latex))
        buffer = FormulaBuffer()
        draftMode = false
        panel.setDrafting(false)
        draftBar.isHidden = true
        updateKeyboardHeight(animated: true)
        refresh()
    }

    private func clearDraft() {
        buffer.apply(.clear)
        refresh()
    }

    private func perform(_ action: MathKeyAction) {
        if draftMode {
            switch action {
            case .edit(let command):
                buffer.apply(command)
            case .trackpad(let x, let y):
                buffer.apply(.move(x))
                for _ in 0..<abs(y) { buffer.moveVertically(y < 0 ? -1 : 1) }
            case .undo:
                buffer.undo()
            case .redo:
                buffer.redo()
            }
        } else {
            switch action {
            case .trackpad(let x, let y):
                if x != 0 { host.moveCaret(by: x) }
                for _ in 0..<abs(y) {
                    let proxy = textDocumentProxy
                    let offset = CaretNavigation.verticalOffset(before: proxy.documentContextBeforeInput ?? "",
                                                                after: proxy.documentContextAfterInput ?? "",
                                                                direction: y < 0 ? -1 : 1)
                    if offset != 0 {
                        host.moveCaret(by: offset)
                    } else if y < 0 {
                        host.previousSlot()
                    } else {
                        host.nextSlot()
                    }
                }
            case .edit(let command):
                switch command {
                case .text(let value): host.insert(value)
                case .template(let template): host.insert(template)
                case .matrix(let matrix): host.insert(matrix)
                case .move(let amount): host.moveCaret(by: amount)
                case .nextSlot: host.nextSlot()
                case .previousSlot: host.previousSlot()
                case .deleteBackward: host.deleteBackward()
                case .matrixCell(let row, let column): host.selectMatrixCell(row: row, column: column)
                case .clear, .transposeMatrix, .resizeMatrix: break
                }
            case .undo, .redo: break
            }
        }
        refresh()
    }

    private func refresh() {
        if draftMode {
            draftText.text = buffer.latex.isEmpty ? "草稿公式 ▏" : buffer.caretContext
        }
        insertButton.isEnabled = !buffer.latex.isEmpty
        clearButton.isEnabled = !buffer.latex.isEmpty
        panel.matrixEditingState = draftMode ? buffer.matrixEditingState : host.matrixEditingState
        panel.canTransformMatrix = draftMode && buffer.matrixConfiguration != nil
        panel.update(previous: draftMode ? buffer.canGoPrevious : host.canGoBack,
                     next: draftMode ? buffer.canGoNext : host.activeSlot != nil,
                     undo: draftMode && buffer.canUndo,
                     redo: draftMode && buffer.canRedo)
    }
}
