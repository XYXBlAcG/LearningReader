import SwiftUI
import UIKit

enum AppTheme {
    static let accent = Color(red: 0.06, green: 0.59, blue: 0.46)
    static let pageBackground = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
        ? UIColor(red: 0.055, green: 0.075, blue: 0.068, alpha: 1)
        : UIColor(red: 0.90, green: 0.95, blue: 0.93, alpha: 1)
    })
}

struct AppBackground: View {
    var body: some View {
        AppTheme.pageBackground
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
