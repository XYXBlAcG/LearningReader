import Foundation

public enum FormulaEdit {
    case text(String), template(FormulaTemplate), matrix(MatrixConfiguration)
    case move(Int), nextSlot, previousSlot, deleteBackward
    case clear, transposeMatrix, resizeMatrix(rows: Int, columns: Int), matrixCell(row: Int, column: Int)
}

public struct FormulaBuffer {
    public private(set) var document: FormulaDocument
    private var past: [FormulaDocument] = []
    private var future: [FormulaDocument] = []
    public init(document: FormulaDocument = FormulaDocument()) {
        precondition(document.isValid)
        self.document = document
    }
    var rendered: FormulaRender {
        var result = FormulaRender()
        result.append(document.root)
        return result
    }
    public var matrixConfiguration: MatrixConfiguration? { document.root.matrix(containing: document.cursor.slotID) }
    public var matrixEditingState: MatrixEditingState? {
        guard let details = document.root.matrixDetails(containing: document.cursor.slotID) else { return nil }
        let cells = details.children.map { child -> String in
            var render = FormulaRender()
            render.append(child)
            return render.text
        }
        return MatrixEditingState(configuration: details.configuration, activeIndex: details.activeIndex, cells: cells)
    }
    public var latex: String { rendered.text }
    public var caretOffset: Int { rendered.positions[document.cursor] ?? 0 }
    public var activeSlot: String { document.root.find(document.cursor.slotID)?.label ?? "" }
    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }
    public var canGoNext: Bool {
        let render = rendered
        let offset = render.positions[document.cursor] ?? 0
        return render.stops.contains { $0.offset > offset }
    }
    public var canGoPrevious: Bool { previousStop != nil }
    public var caretContext: String {
        let text = latex
        let offset = caretOffset
        let start = max(0, offset - 26)
        let end = min(text.count, offset + 26)
        return (start > 0 ? "…" : "") + String(text.dropFirst(start).prefix(offset - start)) + "▏"
            + String(text.dropFirst(offset).prefix(end - offset)) + (end < text.count ? "…" : "")
    }
    public var markedLatex: String {
        let text = latex
        let index = text.index(text.startIndex, offsetBy: caretOffset)
        return String(text[..<index]) + "▏" + String(text[index...])
    }
    public mutating func moveVertically(_ direction:Int){
        let offset=CaretNavigation.verticalOffset(before:String(latex.prefix(caretOffset)),after:String(latex.dropFirst(caretOffset)),direction:direction)
        if offset==0 {apply(direction<0 ? .previousSlot:.nextSlot);return}
        let target=caretOffset+offset
        if let stop=rendered.stops.min(by:{abs($0.offset-target)<abs($1.offset-target)}) {document.cursor=stop.cursor}
    }
    private var previousStop: FormulaNavigationStop? {
        let render = rendered
        if let exact = render.stops.lastIndex(where: { $0.cursor == document.cursor }) {
            return exact > 0 ? render.stops[exact - 1] : nil
        }
        let offset = render.positions[document.cursor] ?? 0
        return render.stops.last { stop in
            stop.offset < offset && (stop.cursor.slotID != document.cursor.slotID || stop.cursor.index > 0)
        }
    }
    public mutating func apply(_ command: FormulaEdit) {
        let before = document
        var recordsHistory = true
        switch command {
        case .clear: document = FormulaDocument()
        case .text(let value):
            guard !value.isEmpty else { return }
            let left = String(latex.prefix(caretOffset))
            let insertion = LatexBoundary.insertion(value, after: left)
            let cursor = document.cursor
            let nodes = insertion.map { FormulaNode.text(String($0)) }
            document.root.edit(cursor.slotID) { $0.nodes.insert(contentsOf: nodes, at: cursor.index) }
            document.cursor.index += nodes.count
        case .template(let template): insert(template.pattern)
        case .matrix(let configuration): insert(configuration.pattern)
        case .deleteBackward:
            let cursor = document.cursor
            guard cursor.index > 0 else { return }
            document.root.edit(cursor.slotID) { $0.nodes.remove(at: cursor.index - 1) }
            document.cursor.index -= 1
        case .move(let amount):
            recordsHistory = false
            if let slot = document.root.find(document.cursor.slotID) {
                document.cursor.index = max(0, min(slot.nodes.count, document.cursor.index + amount))
            }
        case .nextSlot:
            recordsHistory = false
            let render = rendered
            let offset = render.positions[document.cursor] ?? 0
            if let next = render.stops.first(where: { $0.offset > offset }) { document.cursor = next.cursor }
        case .previousSlot:
            recordsHistory = false
            if let stop = previousStop { document.cursor = stop.cursor }
        case .transposeMatrix:
            let target = document.cursor.slotID
            document.root.editMatrix(containing: target) { pattern, cells in
                guard let old = pattern.matrix,
                      let configuration = try? MatrixConfiguration(rows: old.columns, columns: old.rows, environment: old.environment) else { return nil }
                var transposed = (0..<old.columns).flatMap { column in (0..<old.rows).map { cells[$0 * old.columns + column] } }
                let labels = configuration.pattern.parts.compactMap { if case .slot(let label) = $0 { return label }; return nil }
                for index in transposed.indices { transposed[index].label = labels[index] }
                return .structure(configuration.pattern, transposed)
            }
        case .resizeMatrix(let rows, let columns):
            let target = document.cursor.slotID
            var replacementFocus: UUID?
            document.root.editMatrix(containing: target) { pattern, cells in
                guard let old = pattern.matrix,
                      let configuration = try? MatrixConfiguration(rows: rows, columns: columns, environment: old.environment),
                      case .structure(_, var fresh) = FormulaNode.make(configuration.pattern) else { return nil }
                for row in 0..<min(rows, old.rows) {
                    for column in 0..<min(columns, old.columns) { fresh[row * columns + column] = cells[row * old.columns + column] }
                }
                let labels = configuration.pattern.parts.compactMap { if case .slot(let label) = $0 { return label }; return nil }
                for index in fresh.indices { fresh[index].label = labels[index] }
                if !fresh.contains(where: { $0.find(target) != nil }) { replacementFocus = fresh.first?.id }
                return .structure(configuration.pattern, fresh)
            }
            if let replacementFocus { document.cursor = FormulaCursor(slotID: replacementFocus, index: 0) }
        case .matrixCell(let row, let column):
            recordsHistory = false
            if let details = document.root.matrixDetails(containing: document.cursor.slotID),
               (0..<details.configuration.rows).contains(row),
               (0..<details.configuration.columns).contains(column) {
                let child = details.children[row * details.configuration.columns + column]
                document.cursor = FormulaCursor(slotID: child.id, index: child.nodes.count)
            }
        }
        if recordsHistory, document != before {
            past.append(before)
            if past.count > 100 { past.removeFirst() }
            future.removeAll()
        }
    }
    private mutating func insert(_ pattern: FormulaPattern) {
        let cursor = document.cursor
        let node = FormulaNode.make(pattern)
        document.root.edit(cursor.slotID) { $0.nodes.insert(node, at: cursor.index) }
        if case .structure(_, let children) = node, let child = children.first {
            document.cursor = FormulaCursor(slotID: child.id, index: 0)
        } else { document.cursor.index += 1 }
    }
    public mutating func undo() {
        guard let previous = past.popLast() else { return }
        future.append(document); document = previous
    }
    public mutating func redo() {
        guard let next = future.popLast() else { return }
        past.append(document); document = next
    }
}
