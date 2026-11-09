import SwiftUI
import UIKit

enum AppTheme {
    static let accent = Color(red: 0.06, green: 0.59, blue: 0.46)
}

struct AppBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground)
            LinearGradient(
                colors: [
                    AppTheme.accent.opacity(colorScheme == .dark ? 0.24 : 0.16),
                    Color.clear,
                    Color.clear
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [AppTheme.accent.opacity(colorScheme == .dark ? 0.12 : 0.07), Color.clear],
                center: .topTrailing,
                startRadius: 0,
                endRadius: 520
            )
        }
        .ignoresSafeArea()
    }
}

extension View {
    @ViewBuilder
    func zhixuCard(radius: CGFloat = 28) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: .rect(cornerRadius: radius))
        } else {
            background(.regularMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.06), radius: 18, y: 8)
        }
    }

    @ViewBuilder
    func zhixuGlassBar() -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.tint(AppTheme.accent.opacity(0.10)).interactive(), in: .capsule)
        } else {
            background {
                ZStack {
                    Capsule().fill(.ultraThinMaterial)
                    Capsule().fill(AppTheme.accent.opacity(0.10))
                }
            }
            .overlay { Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1) }
        }
    }
}
