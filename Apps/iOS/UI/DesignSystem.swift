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
    static let accentText = StudyAppearance.accentText
    static let accentSurface = StudyAppearance.accentSurface
    static let surfaceGrouped = StudyAppearance.surfaceGrouped
    static let surface = StudyAppearance.surface
    static let warningText = StudyAppearance.warningText
    static let warningSurface = StudyAppearance.warningSurface
    static let dangerText = StudyAppearance.dangerText
    static let dangerSurface = StudyAppearance.dangerSurface
    static let primaryFill = StudyAppearance.primaryFill
    static let primaryForeground = StudyAppearance.primaryForeground
    static let homeBackground = StudyAppearance.surfaceGrouped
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
    static let homeBorder = StudyAppearance.separator
    static let pageBackground = StudyAppearance.surfaceGrouped
    static let settingsBackground = StudyAppearance.settingsCanvas
}

struct AppBackground: View {
    var body: some View {
        AppTheme.pageBackground
            .ignoresSafeArea()
    }
}

extension View {
    /// Unified warm-paper page canvas for every iOS settings screen.
    func appSettingsChrome() -> some View {
        scrollContentBackground(.hidden)
            .background(AppTheme.settingsBackground.ignoresSafeArea())
    }

    @ViewBuilder
    func zhixuGlassChip(active: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.tint(active ? AppTheme.accent.opacity(0.18) : Color.clear).interactive(), in: .capsule)
        } else {
            background(.thinMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5) }
        }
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

struct SecondaryTextButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(AppTheme.accentText)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}

struct ReviewPaperSurface: ViewModifier {
    var radius: CGFloat = StudyAppearance.radiusSecondaryCard
    var padding: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(StudyAppearance.separator, lineWidth: 1)
            }
    }
}

extension View {
    func reviewPaperSurface(radius: CGFloat = StudyAppearance.radiusSecondaryCard, padding: CGFloat = 18) -> some View {
        modifier(ReviewPaperSurface(radius: radius, padding: padding))
    }
}


extension View {
    func studyChip(active: Bool) -> some View {
        background(active ? AppTheme.accentSurface : Color.primary.opacity(0.04), in: Capsule())
            .overlay {
                Capsule().strokeBorder(active ? AppTheme.accentText.opacity(0.55) : StudyAppearance.separator, lineWidth: 1)
            }
    }

    func studyInputSurface(radius: CGFloat = StudyAppearance.radiusInput) -> some View {
        background(AppTheme.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(StudyAppearance.separator, lineWidth: 1)
            }
    }
}

struct StudyEmptyState: View {
    let title: String
    let systemImage: String
    var description: String? = nil

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            if let description { Text(description) }
        }
    }
}

struct PanelCloseButton: View {
    var label = "关闭"
    var showsCircle = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.subheadline.weight(.semibold))
                .frame(width: 34, height: 34)
                .background {
                    if showsCircle {
                        if #available(iOS 26.0, *) {
                            Color.clear
                                .glassEffect(.regular.interactive(), in: .circle)
                        } else {
                            Circle().fill(AppTheme.surface)
                        }
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
