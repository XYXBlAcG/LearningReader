import UIKit
import MathEditorCore
import MathKeyboardUI

final class KeyboardViewController: UIInputViewController {
    private lazy var host = HostEditor(port: KeyboardProxyAdapter(controller: self))
    private let panel = MathKeyboardPanel()
    private let root = UIStackView()
    private let mode = UISegmentedControl(items: ["直接", "草稿"])
    private let draftText = UILabel()
    private let options = UIButton(type: .system)
    private let insertButton = UIButton(type: .system)
    private let backgroundEffect = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let separator = UIView()
    private var buffer = FormulaBuffer()
    private var output = FormulaOutput.plain
    private var symbols = SymbolOutput.latex
    private var keyboardHeight: NSLayoutConstraint?
    private var lastLayout: KeyboardLayout?
    private var draftMode: Bool { mode.selectedSegmentIndex == 1 }

    override func viewDidLoad() {
        super.viewDidLoad()
        primaryLanguage = "zh-Hans"
        view.backgroundColor = .clear
        backgroundEffect.isUserInteractionEnabled = false
        backgroundEffect.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(backgroundEffect)
        NSLayoutConstraint.activate([
            backgroundEffect.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backgroundEffect.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backgroundEffect.topAnchor.constraint(equalTo: view.topAnchor),
            backgroundEffect.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        separator.backgroundColor = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(separator)
        NSLayoutConstraint.activate([
            separator.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            separator.topAnchor.constraint(equalTo: view.topAnchor),
            separator.heightAnchor.constraint(equalToConstant: 0.5)
        ])
        root.axis = .vertical
        root.spacing = 6
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            root.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            root.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            root.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -6)
        ])
        let header = UIStackView()
        header.axis = .horizontal
        header.spacing = 8
        mode.selectedSegmentIndex = 0
        mode.selectedSegmentTintColor = .secondarySystemGroupedBackground
        mode.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        mode.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.panel.cancelTracking()
            self.host.endSession()
            self.refresh(animated: true)
        }, for: .valueChanged)
        header.addArrangedSubview(mode)
        options.showsMenuAsPrimaryAction = true
        header.addArrangedSubview(options)
        insertButton.isHidden = true
        insertButton.addAction(UIAction { [weak self] _ in
            guard let self, !self.buffer.latex.isEmpty else { return }
            self.host.endSession()
            self.textDocumentProxy.insertText(self.output.wrap(self.buffer.latex))
            self.refresh()
        }, for: .touchUpInside)
        header.addArrangedSubview(insertButton)
        options.widthAnchor.constraint(equalToConstant: 54).isActive = true
        let insertWidth = insertButton.widthAnchor.constraint(equalToConstant: 72)
        insertWidth.priority = UILayoutPriority(999)
        insertWidth.isActive = true
        insertButton.titleLabel?.numberOfLines = 1
        header.heightAnchor.constraint(equalToConstant: 34).isActive = true
        root.addArrangedSubview(header)
        draftText.numberOfLines = 2
        draftText.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        draftText.textColor = .secondaryLabel
        draftText.lineBreakMode = .byTruncatingMiddle
        draftText.accessibilityLabel = "草稿与光标"
        draftText.heightAnchor.constraint(equalToConstant: 40).isActive = true
        root.addArrangedSubview(draftText)
        panel.usesBlurBackground = false
        panel.onAction = { [weak self] action in self?.perform(action) }
        panel.onSwitchKeyboard = { [weak self] view, event in self?.handleInputModeList(from: view, with: event) }
        panel.onDismiss = { [weak self] in self?.dismissKeyboard() }
        root.addArrangedSubview(panel)
        NotificationCenter.default.addObserver(self, selector: #selector(stop),
                                               name: .NSExtensionHostWillResignActive, object: nil)
        updateMenu()
        refresh()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        panel.needsGlobe = needsInputModeSwitchKey
        let layout = KeyboardLayoutStore.shared.load(readOnly: true)
        if lastLayout != layout {
            lastLayout = layout
            output = layout.preferredOutput ?? .plain
            symbols = layout.preferredSymbols ?? .latex
            panel.symbolOutput = symbols
            panel.configure(layout)
            updateMenu()
        }
        panel.prepareFeedback()
        view.setNeedsLayout()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let compact = traitCollection.verticalSizeClass == .compact
        panel.setCompact(compact)
        let panelHeight: CGFloat = panel.preferredHeight(compact: compact)
        let safeBottom: CGFloat = view.safeAreaInsets.bottom
        var height: CGFloat = 6 + 34 + 6 + 40 + 6
        height += panelHeight
        height += 6
        height += safeBottom
        if keyboardHeight == nil {
            keyboardHeight = view.heightAnchor.constraint(equalToConstant: height)
            keyboardHeight?.priority = .defaultHigh
            keyboardHeight?.isActive = true
        } else {
            keyboardHeight?.constant = height
        }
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

    private func perform(_ action: MathKeyAction) {
        if draftMode {
            switch action {
            case .edit(let command): buffer.apply(command)
            case .trackpad(let x, let y):
                buffer.apply(.move(x))
                for _ in 0..<abs(y) { buffer.moveVertically(y < 0 ? -1 : 1) }
            case .undo: buffer.undo()
            case .redo: buffer.redo()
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
                case .matrix(let matrix): host.insert(matrix.pattern.generated)
                case .move(let amount): host.moveCaret(by: amount)
                case .nextSlot: host.nextSlot()
                case .previousSlot: host.previousSlot()
                case .deleteBackward: host.deleteBackward()
                case .clear, .transposeMatrix, .resizeMatrix: break
                }
            case .undo, .redo: break
            }
        }
        refresh()
    }

    private func refresh(animated: Bool = false) {
        let status = draftMode ? buffer.caretContext : (host.activeSlot.map { "槽位：" + $0 } ?? "直接输入")
        draftText.accessibilityLabel = draftMode ? "草稿与光标" : "输入状态"
        if animated {
            UIView.transition(with: draftText, duration: 0.18, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                self.draftText.text = status
            }
            UIView.transition(with: insertButton, duration: 0.18, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                self.insertButton.isHidden = !self.draftMode
            }
        } else {
            draftText.text = status
            insertButton.isHidden = !draftMode
        }
        insertButton.isEnabled = !buffer.latex.isEmpty
        panel.canTransformMatrix = draftMode && buffer.matrixConfiguration != nil
        panel.update(previous: draftMode ? buffer.canGoPrevious : host.canGoBack,
                     next: draftMode ? buffer.canGoNext : host.activeSlot != nil,
                     undo: draftMode && buffer.canUndo, redo: draftMode && buffer.canRedo)
    }

    private func updateMenu() {
        var configuration = UIButton.Configuration.plain()
        configuration.title = "输出"
        configuration.image = UIImage(systemName: "slider.horizontal.3")
        configuration.imagePadding = 3
        configuration.baseForegroundColor = .label
        options.configuration = configuration
        var insert = UIButton.Configuration.filled()
        insert.title = "插入"
        insert.cornerStyle = .capsule
        insert.baseBackgroundColor = .tintColor
        insert.baseForegroundColor = .white
        insert.titleLineBreakMode = .byClipping
        insertButton.configuration = insert
        insertButton.titleLabel?.numberOfLines = 1
        options.menu = UIMenu(children: [
            UIAction(title: "清空草稿（可撤销）", attributes: .destructive) { [weak self] _ in
                self?.buffer.apply(.clear)
                self?.refresh()
            },
            UIMenu(title: "公式包裹（草稿插入）", children: FormulaOutput.allCases.map { format in
                UIAction(title: format.label, state: output == format ? .on : .off) { [weak self] _ in
                    self?.output = format
                    self?.updateMenu()
                }
            }),
            UIMenu(title: "符号", children: SymbolOutput.allCases.map { symbol in
                UIAction(title: symbol == .latex ? "LaTeX" : "Unicode（结构仍为 LaTeX）",
                         state: symbols == symbol ? .on : .off) { [weak self] _ in
                    self?.symbols = symbol
                    self?.panel.symbolOutput = symbol
                    self?.updateMenu()
                }
            })
        ])
    }
}
