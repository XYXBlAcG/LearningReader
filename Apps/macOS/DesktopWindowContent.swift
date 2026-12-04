import AppKit

@MainActor
final class DesktopWindowContent: NSView {
    private let logs: NSView
    private let logHeight: NSLayoutConstraint

    var showsLogs = false {
        didSet {
            logs.isHidden = !showsLogs
            logHeight.constant = showsLogs ? 180 : 0
        }
    }

    init(content: NSView, logs: NSView) {
        self.logs = logs
        logHeight = logs.heightAnchor.constraint(equalToConstant: 0)
        super.init(frame: .zero)
        logs.isHidden = true
        for view in [content, logs] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.bottomAnchor.constraint(equalTo: logs.topAnchor),
            logs.leadingAnchor.constraint(equalTo: leadingAnchor),
            logs.trailingAnchor.constraint(equalTo: trailingAnchor),
            logs.bottomAnchor.constraint(equalTo: bottomAnchor),
            logHeight
        ])
    }

    required init?(coder: NSCoder) { nil }
}
