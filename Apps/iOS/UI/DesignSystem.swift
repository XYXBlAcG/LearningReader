import SwiftUI
import UIKit

enum AppTheme {
    static let accent = StudyAppearance.accent
    static let assistant = StudyAppearance.assistant
    static let review = Color(red: 0.88, green: 0.56, blue: 0.22)
    static let favorite = Color(red: 0.84, green: 0.63, blue: 0.24)
    static let localFile = Color(red: 0.74, green: 0.42, blue: 0.40)
    static let classroom = StudyAppearance.classroom
    static let neutral = Color(red: 0.45, green: 0.50, blue: 0.48)
    static let homeBackground = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.045, green: 0.068, blue: 0.063, alpha: 1)
            : UIColor(red: 0.964, green: 0.963, blue: 0.938, alpha: 1)
    })
    static let homeInk = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.88, green: 0.97, blue: 0.93, alpha: 1)
            : UIColor(red: 0.09, green: 0.23, blue: 0.20, alpha: 1)
    })
    static let homeSurface = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.118, green: 0.142, blue: 0.130, alpha: 1)
            : UIColor(red: 0.998, green: 0.998, blue: 0.990, alpha: 1)
    })
    static let homeBorder = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.075)
            : UIColor.black.withAlphaComponent(0.055)
    })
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

extension View {
    func appMenuIcon() -> some View {
        font(.system(size: 20, weight: .regular))
    }
}
