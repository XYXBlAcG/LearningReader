import Foundation

public struct FormulaCursor: Codable, Hashable, Sendable {
    public var slotID: UUID
    public var index: Int
}

public indirect enum FormulaNode: Codable, Equatable, Sendable {
    case text(String)
    case structure(FormulaPattern, [FormulaSlot])

    static func make(_ pattern: FormulaPattern) -> FormulaNode {
        .structure(pattern, pattern.parts.compactMap { part in
            if case .slot(let label) = part { return FormulaSlot(label: label) }
            return nil
        })
    }
}

public struct FormulaSlot: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var label: String
    public var nodes: [FormulaNode]
    public init(id: UUID = UUID(), label: String = "公式", nodes: [FormulaNode] = []) {
        self.id = id; self.label = label; self.nodes = nodes
    }

    func find(_ target: UUID) -> FormulaSlot? {
        if id == target { return self }
        for node in nodes {
            if case .structure(_, let children) = node {
                for child in children { if let found = child.find(target) { return found } }
            }
        }
        return nil
    }

    @discardableResult
    mutating func edit(_ target: UUID, _ change: (inout FormulaSlot) -> Void) -> Bool {
        if id == target { change(&self); return true }
        for index in nodes.indices {
            if case .structure(let pattern, var children) = nodes[index] {
                for child in children.indices {
                    if children[child].edit(target, change) {
                        nodes[index] = .structure(pattern, children)
                        return true
                    }
                }
            }
        }
        return false
    }

    func matrix(containing target: UUID) -> MatrixConfiguration? {
        matrixDetails(containing: target)?.configuration
    }

    func matrixDetails(containing target: UUID) -> (configuration: MatrixConfiguration, children: [FormulaSlot], activeIndex: Int)? {
        for node in nodes {
            if case .structure(let pattern, let children) = node {
                for child in children {
                    if let found = child.matrixDetails(containing: target) { return found }
                }
                if let matrix = pattern.matrix, let index = children.firstIndex(where: { $0.find(target) != nil }) {
                    return (matrix, children, index)
                }
            }
        }
        return nil
    }

    @discardableResult
    mutating func editMatrix(containing target: UUID, _ change: (FormulaPattern, [FormulaSlot]) -> FormulaNode?) -> Bool {
        for index in nodes.indices {
            if case .structure(let pattern, var children) = nodes[index] {
                for child in children.indices {
                    if children[child].editMatrix(containing: target, change) {
                        nodes[index] = .structure(pattern, children)
                        return true
                    }
                }
                if pattern.matrix != nil, children.contains(where: { $0.find(target) != nil }), let replacement = change(pattern, children) {
                    nodes[index] = replacement
                    return true
                }
            }
        }
        return false
    }
}

public struct FormulaDocument: Codable, Equatable, Sendable {
    public var root: FormulaSlot
    public var cursor: FormulaCursor
    public init() {
        root = FormulaSlot()
        cursor = FormulaCursor(slotID: root.id, index: 0)
    }
    public var isValid: Bool {
        guard let focused = root.find(cursor.slotID), (0...focused.nodes.count).contains(cursor.index) else { return false }
        var ids = Set<UUID>()
        func validate(_ slot: FormulaSlot) -> Bool {
            guard ids.insert(slot.id).inserted else { return false }
            return slot.nodes.allSatisfy { node in
                switch node {
                case .text(let text): return text.count == 1
                case .structure(let pattern, let children):
                    let count = pattern.parts.filter { if case .slot = $0 { return true }; return false }.count
                    if let matrix = pattern.matrix {
                        guard (1...6).contains(matrix.rows), (1...6).contains(matrix.columns), pattern == matrix.pattern else { return false }
                    }
                    return count == children.count && children.allSatisfy(validate)
                }
            }
        }
        return validate(root)
    }
}

struct FormulaNavigationStop {
    let cursor: FormulaCursor
    let offset: Int
    let label: String
}

struct FormulaRender {
    var text = ""
    private var offset = 0
    var positions: [FormulaCursor: Int] = [:]
    var stops: [FormulaNavigationStop] = []

    mutating func append(_ slot: FormulaSlot) {
        let start = FormulaCursor(slotID: slot.id, index: 0)
        stops.append(FormulaNavigationStop(cursor: start, offset: offset, label: slot.label))
        positions[start] = offset
        for (index, node) in slot.nodes.enumerated() {
            switch node {
            case .text(let value): text += value; offset += value.count
            case .structure(let pattern, let children):
                var childIndex = 0
                for part in pattern.parts {
                    switch part {
                    case .text(let value): text += value; offset += value.count
                    case .slot: append(children[childIndex]); childIndex += 1
                    }
                }
                let exit = FormulaCursor(slotID: slot.id, index: index + 1)
                stops.append(FormulaNavigationStop(cursor: exit, offset: offset, label: slot.label))
            }
            positions[FormulaCursor(slotID: slot.id, index: index + 1)] = offset
        }
    }
}
