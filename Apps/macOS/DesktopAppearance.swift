import AppKit
import SwiftUI

enum DesktopAppearance {
    static let canvas = Color(nsColor: .textBackgroundColor)
    static let sidebar = Color(nsColor: .windowBackgroundColor)
    static let separator = Color.primary.opacity(0.07)
}

struct DesktopSidebarLink: View {
    let title: String
    let icon: String
    var selected = false
    var tint = StudyAppearance.accent
    var trailingIcon: String?
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .frame(width: 17)
                    .foregroundStyle(selected ? tint : Color.secondary)
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
                if let trailingIcon {
                    Image(systemName: trailingIcon).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 13, weight: selected ? .semibold : .regular))
            .padding(.horizontal, 10)
            .frame(height: 32)
            .contentShape(Rectangle())
            .background {
                RoundedRectangle(cornerRadius: 8)
                    .fill(selected ? tint.opacity(0.12) : Color.primary.opacity(hovered ? 0.055 : 0))
            }
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct DesktopIconTile: View {
    let icon: String
    let tint: Color

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 36, height: 36)
            .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityHidden(true)
    }
}
