import SwiftUI

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let icon: String
}

@MainActor
final class ToastCenter: ObservableObject {
    @Published private(set) var message: ToastMessage?
    private var dismiss: Task<Void, Never>?

    func show(_ text: String, icon: String = "checkmark.circle.fill") {
        dismiss?.cancel()
        message = ToastMessage(text: text, icon: icon)
        dismiss = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            self?.message = nil
        }
    }
}

private struct ToastOverlay: ViewModifier {
    @EnvironmentObject private var center: ToastCenter

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let message = center.message {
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
            }
            .animation(.snappy(duration: 0.25), value: center.message?.id)
            .sensoryFeedback(.success, trigger: center.message?.id)
    }
}

extension View {
    func toastOverlay() -> some View {
        modifier(ToastOverlay())
    }
}
