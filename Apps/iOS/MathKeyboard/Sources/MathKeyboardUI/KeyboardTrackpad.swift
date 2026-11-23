#if canImport(UIKit)
import UIKit

final class KeyboardTrackpad: NSObject, UIGestureRecognizerDelegate {
    var onBegin: (() -> Void)?
    var onEnd: (() -> Void)?
    var onMove: ((Int, Int) -> Void)?
    var onPoint: ((CGPoint) -> Void)?
    private weak var container: UIView?
    private var gesture: UILongPressGestureRecognizer?
    private var active = false
    private var lastPoint = CGPoint.zero
    private var accumulatedX: CGFloat = 0
    private var accumulatedY: CGFloat = 0

    func attach(in container: UIView) {
        self.container = container
        let gesture = UILongPressGestureRecognizer(target: self, action: #selector(handle(_:)))
        gesture.minimumPressDuration = 0.32
        gesture.allowableMovement = .greatestFiniteMagnitude
        gesture.cancelsTouchesInView = true
        gesture.delegate = self
        container.addGestureRecognizer(gesture)
        self.gesture = gesture
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view = touch.view
        while let current = view, current !== container {
            if let key = current as? MathKeyButton { return key.allowsTrackpad && key.alternates.isEmpty }
            if current is UIControl { return false }
            view = current.superview
        }
        return view === container
    }

    func cancel() {
        if active {
            active = false
            onEnd?()
        }
        gesture?.isEnabled = false
        gesture?.isEnabled = true
    }

    @objc private func handle(_ gesture: UILongPressGestureRecognizer) {
        guard let container else { return }
        let point = gesture.location(in: container)
        switch gesture.state {
        case .began:
            active = true
            lastPoint = point
            accumulatedX = 0
            accumulatedY = 0
            onBegin?()
            onPoint?(point)
        case .changed:
            guard active else { return }
            accumulatedX += point.x - lastPoint.x
            accumulatedY += point.y - lastPoint.y
            let stepX = Int(accumulatedX / 6)
            let stepY = Int(accumulatedY / 20)
            if stepX != 0 || stepY != 0 {
                accumulatedX -= CGFloat(stepX) * 6
                accumulatedY -= CGFloat(stepY) * 20
                onMove?(stepX, stepY)
            }
            lastPoint = point
            onPoint?(point)
        case .ended, .cancelled, .failed:
            if active {
                active = false
                onEnd?()
            }
        default:
            break
        }
    }
}
#endif
