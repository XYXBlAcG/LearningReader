import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let icon: String
}

@MainActor
final class ToastCenter: ObservableObject {
    private let presenter = ToastPresenter()

    func show(_ text: String, icon: String = "checkmark.circle.fill") {
        presenter.show(text, icon: icon)
    }
}

@MainActor
private final class ToastPresenter: ObservableObject {
    @Published private(set) var message: ToastMessage?
    private var dismiss: Task<Void, Never>?

    func show(_ text: String, icon: String) {
        dismiss?.cancel()
        message = ToastMessage(text: text, icon: icon)
        present()
        dismiss = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy(duration: 0.25)) { self?.message = nil }
            try? await Task.sleep(for: .seconds(0.3))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    private func hide() {
        message = nil
        hideWindow()
    }

    #if os(iOS)
    private var window: UIWindow?

    private func present() {
        if let window {
            window.isHidden = false
            return
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.backgroundColor = .clear
        window.isUserInteractionEnabled = false
        let host = UIHostingController(rootView: ToastWindowView(presenter: self))
        host.view.backgroundColor = .clear
        switch AppearancePreference(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system {
        case .system: host.overrideUserInterfaceStyle = .unspecified
        case .light: host.overrideUserInterfaceStyle = .light
        case .dark: host.overrideUserInterfaceStyle = .dark
        }
        window.rootViewController = host
        window.isHidden = false
        self.window = window
    }

    private func hideWindow() {
        window?.isHidden = true
        window = nil
    }
    #elseif os(macOS)
    private var panel: NSPanel?

    private func present() {
        if let panel {
            panel.orderFrontRegardless()
            return
        }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 60),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: MacToastWindowView(presenter: self))
        host.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(host)
        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: container.topAnchor),
            host.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            host.widthAnchor.constraint(equalTo: container.widthAnchor),
        ])
        panel.contentView = container
        switch AppearancePreference(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system {
        case .system: panel.appearance = nil
        case .light: panel.appearance = NSAppearance(named: .aqua)
        case .dark: panel.appearance = NSAppearance(named: .darkAqua)
        }
        position(panel)
        panel.orderFrontRegardless()
        self.panel = panel
    }

    private func position(_ panel: NSPanel) {
        guard let screen = NSScreen.main else { return }
        let frame = screen.visibleFrame
        panel.setFrame(
            NSRect(x: frame.midX - 130, y: frame.maxY - 70, width: 260, height: 60),
            display: true
        )
    }

    private func hideWindow() {
        panel?.orderOut(nil)
        panel = nil
    }

    private struct MacToastWindowView: View {
        @ObservedObject var presenter: ToastPresenter
        @State private var last: ToastMessage?

        init(presenter: ToastPresenter) {
            self.presenter = presenter
            _last = State(initialValue: presenter.message)
        }

        var body: some View {
            let shown = presenter.message
            VStack(spacing: 0) {
                if let message = shown ?? last {
                    HStack(spacing: 8) {
                        Image(systemName: message.icon)
                            .foregroundStyle(StudyAppearance.accentText)
                        Text(message.text)
                            .font(.subheadline.weight(.medium))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .overlay { Capsule().strokeBorder(StudyAppearance.separator) }
                    .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
                    .padding(.top, 8)
                    .opacity(shown == nil ? 0 : 1)
                    .offset(y: shown == nil ? -6 : 0)
                    .animation(.snappy(duration: 0.25), value: shown?.id)
                }
                Spacer(minLength: 0)
            }
            .onChange(of: presenter.message) { _, new in
                if let new { last = new }
            }
            .allowsHitTesting(false)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
    #endif
}

#if os(iOS)
private struct ToastWindowView: View {
    @ObservedObject var presenter: ToastPresenter

    var body: some View {
        VStack(spacing: 0) {
            if let message = presenter.message {
                HStack(spacing: 8) {
                    Image(systemName: message.icon)
                        .foregroundStyle(AppTheme.accentText)
                    Text(message.text)
                        .font(.subheadline.weight(.medium))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(StudyAppearance.separator) }
                .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer(minLength: 0)
        }
        .animation(.snappy(duration: 0.25), value: presenter.message?.id)
        .allowsHitTesting(false)
    }
}
#endif
