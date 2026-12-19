#if canImport(UIKit)
import UIKit
import MathEditorCore

final class MatrixShapePreviewView: UIView {
    private let rows: Int
    private let columns: Int

    init(rows: Int, columns: Int) {
        self.rows = rows
        self.columns = columns
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityLabel = "矩阵形状 \(rows) 行 \(columns) 列"
    }

    required init?(coder: NSCoder) { return nil }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard rows > 0, columns > 0, let context = UIGraphicsGetCurrentContext() else { return }
        let inset: CGFloat = 6
        let spacing: CGFloat = 2
        let availableWidth = max(1, rect.width - inset * 2 - CGFloat(columns - 1) * spacing)
        let availableHeight = max(1, rect.height - inset * 2 - CGFloat(rows - 1) * spacing)
        let cellWidth = min(12, floor(availableWidth / CGFloat(columns)))
        let cellHeight = min(10, floor(availableHeight / CGFloat(rows)))
        let totalWidth = CGFloat(columns) * cellWidth + CGFloat(columns - 1) * spacing
        let totalHeight = CGFloat(rows) * cellHeight + CGFloat(rows - 1) * spacing
        let originX = floor((rect.width - totalWidth) / 2)
        let originY = floor((rect.height - totalHeight) / 2)
        let tint = tintColor.resolvedColor(with: traitCollection)
        context.setFillColor(tint.withAlphaComponent(0.22).cgColor)
        context.setStrokeColor(tint.withAlphaComponent(0.75).cgColor)
        context.setLineWidth(1)
        for row in 0..<rows {
            for column in 0..<columns {
                let frame = CGRect(x: originX + CGFloat(column) * (cellWidth + spacing),
                                   y: originY + CGFloat(row) * (cellHeight + spacing),
                                   width: cellWidth, height: cellHeight)
                let path = UIBezierPath(roundedRect: frame, cornerRadius: min(3, min(cellWidth, cellHeight) / 4))
                context.addPath(path.cgPath)
                context.drawPath(using: .fillStroke)
            }
        }
    }
}

private final class MatrixCellButton: UIControl {
    var onTap: (() -> Void)?
    private let label = UILabel()
    private var isActive = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 8
        layer.cornerCurve = .continuous
        label.textAlignment = .center
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.55
        label.isUserInteractionEnabled = false
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2)
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (button: MatrixCellButton, _) in
            button.applyColors()
        }
        applyColors()
    }

    required init?(coder: NSCoder) { return nil }

    func configure(text: String, active: Bool, fontSize: CGFloat) {
        isActive = active
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        label.text = trimmed.isEmpty ? "·" : trimmed
        label.font = .systemFont(ofSize: fontSize, weight: active ? .semibold : .medium)
        label.textColor = trimmed.isEmpty ? .tertiaryLabel : .label
        accessibilityLabel = trimmed.isEmpty ? "空格" : trimmed
        accessibilityValue = active ? "当前格" : nil
        accessibilityTraits = active ? [.button, .selected] : .button
        applyColors()
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            alpha = isHighlighted ? 0.68 : 1
            if isHighlighted { KeyboardFeedback.shared.keyDown() }
        }
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        applyColors()
    }

    private func applyColors() {
        if isActive {
            backgroundColor = tintColor.withAlphaComponent(0.2)
            layer.borderColor = tintColor.cgColor
            layer.borderWidth = 1.5
        } else {
            backgroundColor = UIColor { trait in
                trait.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.12) : UIColor(white: 1, alpha: 0.92)
            }
            let border = UIColor { trait in
                trait.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.18) : UIColor(white: 0, alpha: 0.14)
            }
            layer.borderColor = border.resolvedColor(with: traitCollection).cgColor
            layer.borderWidth = 1
        }
    }

    @objc private func handleTap() { onTap?() }
}

private final class MatrixCellGridView: UIView {
    var onSelect: ((Int, Int) -> Void)?
    private var buttons: [MatrixCellButton] = []
    private var rows = 0
    private var columns = 0
    private var activeRow: Int?
    private var activeColumn: Int?
    private var cells: [String] = []

    func update(state: MatrixEditingState) {
        if state.rows != rows || state.columns != columns {
            rows = state.rows
            columns = state.columns
            rebuild()
        }
        activeRow = state.activeRow
        activeColumn = state.activeColumn
        cells = state.cells
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard rows > 0, columns > 0, buttons.count == rows * columns, bounds.width > 0, bounds.height > 0 else { return }
        let spacing: CGFloat = 4
        let widthLimit = (bounds.width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let heightLimit = (bounds.height - CGFloat(rows - 1) * spacing) / CGFloat(rows)
        let cellWidth = max(12, min(72, floor(widthLimit)))
        let cellHeight = max(12, min(52, floor(heightLimit)))
        let totalWidth = CGFloat(columns) * cellWidth + CGFloat(columns - 1) * spacing
        let totalHeight = CGFloat(rows) * cellHeight + CGFloat(rows - 1) * spacing
        let originX = floor((bounds.width - totalWidth) / 2)
        let originY = floor((bounds.height - totalHeight) / 2)
        let fontSize = min(22, max(12, min(cellHeight * 0.42, cellWidth * 0.28)))
        for index in buttons.indices {
            let row = index / columns
            let column = index % columns
            let button = buttons[index]
            button.frame = CGRect(x: originX + CGFloat(column) * (cellWidth + spacing),
                                  y: originY + CGFloat(row) * (cellHeight + spacing),
                                  width: cellWidth, height: cellHeight)
            button.configure(text: index < cells.count ? cells[index] : "",
                             active: row == activeRow && column == activeColumn,
                             fontSize: fontSize)
        }
    }

    private func rebuild() {
        buttons.forEach { $0.removeFromSuperview() }
        buttons = (0..<max(0, rows * columns)).map { _ in MatrixCellButton() }
        for index in buttons.indices {
            let row = index / max(1, columns)
            let column = index % max(1, columns)
            let button = buttons[index]
            button.onTap = { [weak self] in self?.onSelect?(row, column) }
            addSubview(button)
        }
    }
}

final class MatrixEditBodyView: UIView {
    var onSelectCell: ((Int, Int) -> Void)?
    var onResize: ((Int, Int) -> Void)?
    var onTranspose: (() -> Void)?

    private let grid = MatrixCellGridView()
    private let side = UIStackView()
    private let controls = UIStackView()
    private let infoLabel = UILabel()
    private let rowMinus = MathKeyButton(title: "−行", accessibility: "减少行数", style: .key, fontSize: 13)
    private let rowPlus = MathKeyButton(title: "+行", accessibility: "增加行数", style: .key, fontSize: 13)
    private let colMinus = MathKeyButton(title: "−列", accessibility: "减少列数", style: .key, fontSize: 13)
    private let colPlus = MathKeyButton(title: "+列", accessibility: "增加列数", style: .key, fontSize: 13)
    private let transposeButton = MathKeyButton(title: "转置", accessibility: "转置矩阵", style: .key, fontSize: 13)
    private var state: MatrixEditingState?
    private var canTransform = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        grid.onSelect = { [weak self] row, column in self?.onSelectCell?(row, column) }
        rowMinus.onTap = { [weak self] in self?.resize(rowsDelta: -1, columnsDelta: 0) }
        rowPlus.onTap = { [weak self] in self?.resize(rowsDelta: 1, columnsDelta: 0) }
        colMinus.onTap = { [weak self] in self?.resize(rowsDelta: 0, columnsDelta: -1) }
        colPlus.onTap = { [weak self] in self?.resize(rowsDelta: 0, columnsDelta: 1) }
        transposeButton.onTap = { [weak self] in self?.onTranspose?() }
        controls.axis = .vertical
        controls.spacing = 5
        controls.distribution = .fillEqually
        controls.addArrangedSubview(pair(rowMinus, rowPlus))
        controls.addArrangedSubview(pair(colMinus, colPlus))
        controls.addArrangedSubview(transposeButton)
        infoLabel.numberOfLines = 0
        infoLabel.textAlignment = .center
        side.axis = .vertical
        side.spacing = 5
        side.distribution = .fillEqually
        side.addArrangedSubview(controls)
        side.addArrangedSubview(infoLabel)
        for view in [grid, side] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: leadingAnchor),
            grid.topAnchor.constraint(equalTo: topAnchor),
            grid.bottomAnchor.constraint(equalTo: bottomAnchor),
            side.leadingAnchor.constraint(equalTo: grid.trailingAnchor, constant: 6),
            side.trailingAnchor.constraint(equalTo: trailingAnchor),
            side.topAnchor.constraint(equalTo: topAnchor),
            side.bottomAnchor.constraint(equalTo: bottomAnchor),
            side.widthAnchor.constraint(equalToConstant: 118)
        ])
    }

    required init?(coder: NSCoder) { return nil }

    func update(state: MatrixEditingState, canTransform: Bool) {
        self.state = state
        self.canTransform = canTransform
        grid.update(state: state)
        controls.isHidden = !canTransform
        infoLabel.isHidden = canTransform
        rowMinus.isEnabled = canTransform && state.rows > 1
        rowPlus.isEnabled = canTransform && state.rows < 6
        colMinus.isEnabled = canTransform && state.columns > 1
        colPlus.isEnabled = canTransform && state.columns < 6
        transposeButton.isEnabled = canTransform
        if !canTransform {
            let text = NSMutableAttributedString(string: "\(state.rows) × \(state.columns)\n",
                                                 attributes: [.font: UIFont.systemFont(ofSize: 22, weight: .semibold),
                                                              .foregroundColor: UIColor.label])
            text.append(NSAttributedString(string: "点格跳转\n",
                                           attributes: [.font: UIFont.systemFont(ofSize: 12, weight: .medium),
                                                        .foregroundColor: UIColor.secondaryLabel]))
            text.append(NSAttributedString(string: "草稿模式可调尺寸",
                                           attributes: [.font: UIFont.systemFont(ofSize: 10, weight: .regular),
                                                        .foregroundColor: UIColor.tertiaryLabel]))
            infoLabel.attributedText = text
            infoLabel.accessibilityLabel = "\(state.rows) 行 \(state.columns) 列，点格跳转，草稿模式可调尺寸"
        }
    }

    private func pair(_ first: UIView, _ second: UIView) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: [first, second])
        stack.axis = .horizontal
        stack.spacing = 5
        stack.distribution = .fillEqually
        return stack
    }

    private func resize(rowsDelta: Int, columnsDelta: Int) {
        guard let state else { return }
        let rows = min(6, max(1, state.rows + rowsDelta))
        let columns = min(6, max(1, state.columns + columnsDelta))
        guard rows != state.rows || columns != state.columns else { return }
        KeyboardFeedback.shared.selectionChanged()
        onResize?(rows, columns)
    }
}
#endif
