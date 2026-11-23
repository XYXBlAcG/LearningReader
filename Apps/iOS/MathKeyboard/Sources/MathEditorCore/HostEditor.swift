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

    public init(port: HostTextPort) { self.port = port }

    public func insert(_ template: FormulaTemplate) {
        insert(template.generated)
    }

    public func insert(_ generated: GeneratedTemplate) {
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
                                            stops: generated.stops, active: 0, cursor: first.offset)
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

    func matches(_ host: HostSnapshot) -> Bool {
        guard host.documentID == documentID, host.selected?.isEmpty != false,
              let before = host.before, let after = host.after else { return false }
        return before.hasSuffix(String(text.prefix(cursor))) && after.hasPrefix(String(text.dropFirst(cursor)))
    }
}
