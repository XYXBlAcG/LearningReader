import SwiftUI

struct CatalogCard<Content: View>: View {
    let title: String
    let icon: String
    var subtitle: String?
    var tint: Color = AppTheme.accentText
    var accessory: AnyView?
    let content: Content

    init(title: String, icon: String, subtitle: String? = nil, tint: Color = AppTheme.accentText, accessory: AnyView? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.subtitle = subtitle
        self.tint = tint
        self.accessory = accessory
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                CatalogIcon(symbol: icon, tint: tint, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 8)
                accessory
            }
            content
        }
        .padding(18)
        .catalogCard()
    }
}


struct CatalogActionTile: View {
    let title: String
    let subtitle: String
    let symbol: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                CatalogIcon(symbol: symbol, tint: tint, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .catalogCard(radius: StudyAppearance.radiusSecondaryCard)
        }
        .buttonStyle(CatalogPressStyle())
    }
}


struct CatalogIcon: View {
    let symbol: String
    var tint: Color = AppTheme.accentText
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
    }
}


struct CatalogRow: View {
    let title: String
    var subtitle: String?
    let symbol: String
    var tint: Color = AppTheme.accentText
    var selected = false
    var subtitleLineLimit = 1
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                CatalogIcon(symbol: symbol, tint: tint, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? AppTheme.accentText : Color.primary)
                        .lineLimit(2)
                    if let subtitle { Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(subtitleLineLimit) }
                }
                Spacer(minLength: 8)
                if selected {
                    Circle()
                        .fill(AppTheme.accentText)
                        .frame(width: 7, height: 7)
                        .transition(.scale.combined(with: .opacity))
                } else {
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.quaternary)
                }
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(selected ? AppTheme.accentSurface : Color.clear, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous))
            .contentShape(Rectangle())
            .animation(.snappy(duration: 0.24), value: selected)
        }
        .buttonStyle(CatalogPressStyle())
    }
}


struct CatalogPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}

private struct CatalogCardModifier: ViewModifier {
    let radius: CGFloat

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            content
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(StudyAppearance.separator, lineWidth: 1)
                }
        }
    }
}

private struct CatalogRevealModifier: ViewModifier {
    func body(content: Content) -> some View {
        content.scrollTransition(.interactive, axis: .vertical) { content, phase in
            content
                .opacity(phase.isIdentity ? 1 : 0.86)
                .scaleEffect(phase.isIdentity ? 1 : 0.985, anchor: .top)
        }
    }
}


extension View {
    func catalogCard(radius: CGFloat = StudyAppearance.radiusCard) -> some View {
        modifier(CatalogCardModifier(radius: radius))
    }

    func catalogReveal() -> some View {
        modifier(CatalogRevealModifier())
    }
}
