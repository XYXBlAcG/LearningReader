import Foundation

public struct KeyboardCaseController: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case lower
        case upper
        case capsLock
    }

    public static let doubleTapInterval: TimeInterval = 0.35

    public private(set) var state: State
    public private(set) var lastToggleTime: TimeInterval?

    public init(state: State = .lower) {
        self.state = state
    }

    public var isUppercased: Bool { state != .lower }
    public var isCapsLocked: Bool { state == .capsLock }

    public mutating func toggleShift(at time: TimeInterval) {
        defer { lastToggleTime = time }
        if state == .capsLock {
            state = .lower
            return
        }
        if let last = lastToggleTime, time - last <= Self.doubleTapInterval {
            state = .capsLock
        } else {
            state = state == .lower ? .upper : .lower
        }
    }

    public mutating func didInsertText(_ text: String) {
        guard state == .upper else { return }
        if text.contains(where: \.isLetter) {
            state = .lower
        }
    }
}
