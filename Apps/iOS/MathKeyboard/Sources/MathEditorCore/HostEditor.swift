import Foundation

public struct HostSnapshot {
    public let documentID: UUID
    public let before: String?
    public let after: String?
    public let selected: String?
    public init(documentID: UUID, before: String?, after: String?, selected: String?) {
        self.documentID = documentID
        self.before = before
        self.after = after
        self.selected = selected
    }
}

public protocol HostTextPort: AnyObject {
    var snapshot: HostSnapshot { get }
    func insert(_ text: String)
    func deleteBackward()
    func moveCaret(by offset: Int)
}

public final class HostEditor {
    private let port: HostTextPort
    private var session: HostTemplateSession?
    public var activeSlot: String? { session.map { $0.stops[$0.active].label } }
    public var canGoBack: Bool { (session?.active ?? 0) > 0 }
    public var matrixEditingState: MatrixEditingState? {
        hostDidChange()
        guard let current = session, let matrix = current.matrix,
              current.active >= 0, current.active < matrix.rows * matrix.columns else { return nil }
        return MatrixEditingState(configuration: matrix, activeIndex: current.active,
                                  cells: matrixCellContents(text: current.text, stops: current.stops, matrix: matrix))
    }

    public init(port: HostTextPort) { self.port = port }

    public func insert(_ template: FormulaTemplate) {
        insert(template.generated)
    }

    public func insert(_ matrix: MatrixConfiguration) {
        insert(matrix.pattern.generated, matrix: matrix)
    }

    public func insert(_ generated: GeneratedTemplate) {
        insert(generated, matrix: nil)
    }

    private func insert(_ generated: GeneratedTemplate, matrix: MatrixConfiguration?) {
        session = nil
        let before = port.snapshot
        port.insert(generated.text)
        let inserted = port.snapshot
        guard before.selected?.isEmpty != false,
              before.documentID == inserted.documentID,
              inserted.before?.hasSuffix(generated.text) == true,
              inserted.after != nil,
              let first = generated.stops.first else { return }
        port.moveCaret(by: first.offset - generated.text.count)
        let candidate = HostTemplateSession(documentID: before.documentID, text: generated.text,
                                            stops: generated.stops, active: 0, cursor: first.offset,
                                            matrix: matrix)
        if candidate.matches(port.snapshot) { session = candidate }
    }

    public func insert(_ text: String) {
        hostDidChange()
        let insertion = LatexBoundary.insertion(text, after: port.snapshot.before)
        var updated = session
        if var current = updated, insertion.utf8.allSatisfy({ $0 < 128 }) {
            current.text.insert(contentsOf: insertion, at: current.text.index(current.text.startIndex, offsetBy: current.cursor))
            for index in current.stops.indices where index > current.active {
                let stop = current.stops[index]
                current.stops[index] = TemplateStop(offset: stop.offset + insertion.count, label: stop.label)
            }
            current.cursor += insertion.count
            updated = current
        } else { updated = nil }
        session = nil
        port.insert(insertion)
        if let updated, updated.matches(port.snapshot) { session = updated }
    }

    public func deleteBackward() {
        hostDidChange()
        var updated = session
        if var current = updated, current.cursor > current.stops[current.active].offset {
            current.cursor -= 1
            current.text.remove(at: current.text.index(current.text.startIndex, offsetBy: current.cursor))
            for index in current.stops.indices where index > current.active {
                let stop = current.stops[index]
                current.stops[index] = TemplateStop(offset: stop.offset - 1, label: stop.label)
            }
            updated = current
        } else { updated = nil }
        session = nil
        port.deleteBackward()
        if let updated, updated.matches(port.snapshot) { session = updated }
    }

    public func moveCaret(by offset: Int) {
        session = nil
        port.moveCaret(by: offset)
    }

    public func nextSlot() { jump(by: 1) }
    public func previousSlot() { jump(by: -1) }
    public func endSession() { session = nil }

    @discardableResult
    public func selectMatrixCell(row: Int, column: Int) -> Bool {
        hostDidChange()
        guard let current = session, let matrix = current.matrix,
              (0..<matrix.rows).contains(row), (0..<matrix.columns).contains(column) else { return false }
        let count = matrix.rows * matrix.columns
        let index = row * matrix.columns + column
        guard current.stops.count > count else { return false }
        let target = matrixCellEnd(index: index, text: current.text, stops: current.stops, matrix: matrix)
        var next = current
        next.active = index
        next.cursor = target
        session = nil
        port.moveCaret(by: target - current.cursor)
        guard next.matches(port.snapshot) else { return false }
        session = next
        return true
    }

    private func matrixCellEnd(index: Int, text: String, stops: [TemplateStop], matrix: MatrixConfiguration) -> Int {
        let count = matrix.rows * matrix.columns
        guard stops.indices.contains(index), stops.count > count else { return 0 }
        let start = stops[index].offset
        let limit: Int
        if index < count - 1 {
            let separator = (index + 1) % matrix.columns == 0 ? " \\\\\n" : " & "
            limit = stops[index + 1].offset - separator.count
        } else {
            let footer = "\n\\end{\(matrix.environment.rawValue)}"
            limit = stops[count].offset - footer.count
        }
        return max(start, min(limit, text.count))
    }

    private func matrixCellContents(text: String, stops: [TemplateStop], matrix: MatrixConfiguration) -> [String] {
        let count = matrix.rows * matrix.columns
        guard stops.count > count else { return Array(repeating: "", count: count) }
        let characters = Array(text)
        return (0..<count).map { index in
            let start = stops[index].offset
            let end = matrixCellEnd(index: index, text: text, stops: stops, matrix: matrix)
            guard start >= 0, end >= start, end <= characters.count else { return "" }
            return String(characters[start..<end])
        }
    }

    public func hostDidChange() {
        if session?.matches(port.snapshot) == false { session = nil }
    }

    private func jump(by step: Int) {
        hostDidChange()
        guard var current = session else { return }
        let target = current.active + step
        guard current.stops.indices.contains(target) else { return }
        let offset = current.stops[target].offset
        session = nil
        port.moveCaret(by: offset - current.cursor)
        current.active = target
        current.cursor = offset
        if target < current.stops.count - 1, current.matches(port.snapshot) { session = current }
    }
}

private struct HostTemplateSession {
    let documentID: UUID
    var text: String
    var stops: [TemplateStop]
    var active: Int
    var cursor: Int
    let matrix: MatrixConfiguration?

    func matches(_ host: HostSnapshot) -> Bool {
        guard host.documentID == documentID, host.selected?.isEmpty != false,
              let before = host.before, let after = host.after else { return false }
        return before.hasSuffix(String(text.prefix(cursor))) && after.hasPrefix(String(text.dropFirst(cursor)))
    }
}
