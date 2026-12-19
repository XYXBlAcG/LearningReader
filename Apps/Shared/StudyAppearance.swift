import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

enum StudyAppearance {
    static let accent = Color(red: 0.06, green: 0.59, blue: 0.46)
    static let assistant = Color(red: 0.48, green: 0.45, blue: 0.78)
    static let classroom = Color(red: 0.37, green: 0.51, blue: 0.69)

    /// Semantic roles shared by native surfaces. Decorative `accent` stays available,
    /// while text, selected surfaces and primary actions use contrast-safe variants.
    static let accentText = adaptive(light: 0x06745C, dark: 0x51CBA5)
    static let accentSurface = adaptive(light: 0xE1F2EB, dark: 0x1E3A34)
    static let surfaceGrouped = adaptive(light: 0xF5F3ED, dark: 0x1C1C1E)
    static let settingsCanvas = adaptive(light: 0xF5F3ED, dark: 0x141618)
    static let surface = adaptive(light: 0xFFFFFF, dark: 0x23272D)
    static let warningText = adaptive(light: 0x9C5B0E, dark: 0xFFCF8A)
    static let warningSurface = adaptive(light: 0xFFF4E0, dark: 0x322717)
    static let dangerText = adaptive(light: 0xC8301F, dark: 0xFFA8A1)
    static let dangerSurface = adaptive(light: 0xFDECEA, dark: 0x3A1F1F)
    static let primaryFill = adaptive(light: 0x0A8468, dark: 0x51CBA5)
    static let primaryForeground = adaptive(light: 0xFFFFFF, dark: 0x191C20)
    static let separator = adaptive(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.09, darkAlpha: 0.12)

    static let radiusCard: CGFloat = 24
    static let radiusSecondaryCard: CGFloat = 22
    static let radiusNested: CGFloat = 16
    static let radiusInput: CGFloat = 16
    static let radiusSmallCard: CGFloat = 12
    static let radiusControl: CGFloat = 10

    // MARK: Mac 预览对齐（暖纸、半透明面板与紧凑圆角）

    static let macPaper = adaptive(light: 0xFFFDF9, dark: 0x171A1C)
    static let macCanvas = adaptive(light: 0xEFEBE2, dark: 0x121617)
    static let macSidebar = adaptive(light: 0xE9E6DD, dark: 0x1C1F21, lightAlpha: 0.80, darkAlpha: 0.88)
    static let macPanel = adaptive(light: 0xF7F4EE, dark: 0x202427, lightAlpha: 0.88, darkAlpha: 0.92)
    static let macTitlebar = adaptive(light: 0xF5F2EB, dark: 0x1D2123, lightAlpha: 0.88, darkAlpha: 0.92)
    static let macHair = adaptive(light: 0x1E2D26, dark: 0xFFFFFF, lightAlpha: 0.12, darkAlpha: 0.12)
    static let macField = adaptive(light: 0xFFFFFF, dark: 0x242A2E)
    static let macSegBg = adaptive(light: 0x173B33, dark: 0xFFFFFF, lightAlpha: 0.065, darkAlpha: 0.075)
    static let macSegActive = adaptive(light: 0xFFFDF9, dark: 0x343B3F)
    static let macPanelCard = adaptive(light: 0xFFFDF9, dark: 0x22282B)

    static let appInk = adaptive(light: 0x173B33, dark: 0xE2F1EC)
    static let appInkStrong = adaptive(light: 0x0E2620, dark: 0xF2F8F6)
    static let appMuted = adaptive(light: 0x63726C, dark: 0xA0ABA5)
    static let appFaint = adaptive(light: 0x173B33, dark: 0xE2F1EC, lightAlpha: 0.55, darkAlpha: 0.55)
    static let appSurface2 = adaptive(light: 0xFEFDF9, dark: 0x1F2422)
    static let appAccent = adaptive(light: 0x06745C, dark: 0x51CBA5)
    static let appAccentStrong = adaptive(light: 0x0A8468, dark: 0x51CBA5)
    static let appAccentSoft = adaptive(light: 0x06745C, dark: 0x51CBA5, lightAlpha: 0.10, darkAlpha: 0.14)
    static let appAccentSoftStrong = adaptive(light: 0x06745C, dark: 0x51CBA5, lightAlpha: 0.16, darkAlpha: 0.20)
    static let appAccentLine = adaptive(light: 0x06745C, dark: 0x51CBA5, lightAlpha: 0.18, darkAlpha: 0.24)
    static let appChip = adaptive(light: 0x173B33, dark: 0xFFFFFF, lightAlpha: 0.055, darkAlpha: 0.07)
    static let appSeparator = adaptive(light: 0x14322A, dark: 0xFFFFFF, lightAlpha: 0.09, darkAlpha: 0.11)
    static let glassStrong = adaptive(light: 0xFFFFFF, dark: 0x2E3336, lightAlpha: 0.78, darkAlpha: 0.78)
    static let glassBorder = adaptive(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.74, darkAlpha: 0.15)

    static let macRadiusCard: CGFloat = 13
    static let macRadiusRecord: CGFloat = 12
    static let macRadiusInput: CGFloat = 10
    static let macRadiusSeg: CGFloat = 9
    static let macRadiusSegItem: CGFloat = 7
    static let macRadiusButton: CGFloat = 8

    private static func adaptive(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        #if canImport(UIKit)
        return Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            let alpha = traits.userInterfaceStyle == .dark ? darkAlpha : lightAlpha
            return UIColor(red: CGFloat((value >> 16) & 0xFF) / 255,
                           green: CGFloat((value >> 8) & 0xFF) / 255,
                           blue: CGFloat(value & 0xFF) / 255,
                           alpha: alpha)
        })
        #elseif canImport(AppKit)
        return Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
            let darkMatch = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let value = darkMatch ? dark : light
            let alpha = darkMatch ? darkAlpha : lightAlpha
            return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                           green: CGFloat((value >> 8) & 0xFF) / 255,
                           blue: CGFloat(value & 0xFF) / 255,
                           alpha: alpha)
        }))
        #else
        return Color(red: Double((light >> 16) & 0xFF) / 255,
                     green: Double((light >> 8) & 0xFF) / 255,
                     blue: Double(light & 0xFF) / 255)
        #endif
    }
}

extension View {
    func studyHitArea(minWidth: CGFloat = 44, minHeight: CGFloat = 44) -> some View {
        frame(minWidth: minWidth, minHeight: minHeight)
            .contentShape(Rectangle())
    }

    /// Shared warm-paper canvas for macOS settings tabs and sheets.
    func macSettingsChrome() -> some View {
        scrollContentBackground(.hidden)
            .background(StudyAppearance.macCanvas.ignoresSafeArea())
    }
}

struct PrimaryFillButtonStyle: ButtonStyle {
    var expandsWidth: Bool = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(StudyAppearance.primaryForeground)
            .frame(maxWidth: expandsWidth ? .infinity : nil, minHeight: 48)
            .padding(.horizontal, 16)
            .background(StudyAppearance.primaryFill.opacity(isEnabled ? 1 : 0.4), in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous))
            .opacity(configuration.isPressed ? 0.84 : 1)
            .contentShape(RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous))
    }
}

struct SecondaryFillButtonStyle: ButtonStyle {
    var expandsWidth: Bool = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(StudyAppearance.accentText)
            .frame(maxWidth: expandsWidth ? .infinity : nil, minHeight: 48)
            .padding(.horizontal, 18)
            .background(StudyAppearance.accentSurface.opacity(isEnabled ? 1 : 0.55), in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous)
                    .strokeBorder(StudyAppearance.appAccentLine, lineWidth: 1)
            }
            .opacity(configuration.isPressed ? 0.84 : 1)
            .contentShape(RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous))
    }
}

struct CompactPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(StudyAppearance.primaryForeground)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(StudyAppearance.primaryFill.opacity(isEnabled ? 1 : 0.4), in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous))
            .opacity(configuration.isPressed ? 0.84 : 1)
            .contentShape(RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous))
    }
}

struct MacCompactPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .foregroundStyle(StudyAppearance.primaryForeground)
            .padding(.horizontal, 14)
            .frame(minHeight: 32)
            .background(StudyAppearance.primaryFill.opacity(isEnabled ? 1 : 0.4), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .opacity(configuration.isPressed ? 0.82 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct PrimaryFillIconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(StudyAppearance.primaryForeground)
            .frame(width: 34, height: 34)
            .background(StudyAppearance.primaryFill.opacity(isEnabled ? 1 : 0.4), in: Circle())
            .opacity(configuration.isPressed ? 0.84 : 1)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}
