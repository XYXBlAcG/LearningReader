import SwiftUI
import UIKit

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
    private var window: UIWindow?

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

    private func hide() {
        window?.isHidden = true
        window = nil
    }
}

private struct ToastWindowView: View {
    @ObservedObject var presenter: ToastPresenter

    var body: some View {
        VStack(spacing: 0) {
            if let message = presenter.message {
                HStack(spacing: 8) {
                    Image(systemName: message.icon)
                        .foregroundStyle(AppTheme.accent)
                    Text(message.text)
                        .font(.subheadline.weight(.medium))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(Color.primary.opacity(0.06)) }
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
