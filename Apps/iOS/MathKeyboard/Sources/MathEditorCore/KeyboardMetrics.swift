import CoreGraphics

public enum KeyboardMetrics {
    public static let spacing: CGFloat = 5
    public static let keySpacing: CGFloat = 6
    public static let rowSpacing: CGFloat = 6
    public static let sideInset: CGFloat = 8
    public static let categoryHeight: CGFloat = 32
    public static let favoritesHeight: CGFloat = 36
    public static let symbolsHeight: CGFloat = 30
    public static let navigationHeight: CGFloat = 34
    public static let bottomHeight: CGFloat = 46
    public static let bodyNormalHeight: CGFloat = 186
    public static let bodyCompactHeight: CGFloat = 132
    public static let keyCornerRadius: CGFloat = 8
    public static let keyFontSize: CGFloat = 20
    public static let symbolFontSize: CGFloat = 19
    public static let templateFontSize: CGFloat = 18
    public static let categoryFontSize: CGFloat = 13
    public static let draftBarHeight: CGFloat = 34

    public static func bodyHeight(compact: Bool) -> CGFloat {
        compact ? bodyCompactHeight : bodyNormalHeight
    }

    public static func rowSpacing(compact: Bool) -> CGFloat {
        compact ? 4 : rowSpacing
    }

    public static func keyHeight(rows: Int, compact: Bool) -> CGFloat {
        guard rows > 0 else { return 0 }
        return (bodyHeight(compact: compact) - CGFloat(rows - 1) * rowSpacing(compact: compact)) / CGFloat(rows)
    }

    public static func panelHeight(compact: Bool, showsFavorites: Bool, showsSymbols: Bool, showsNavigation: Bool) -> CGFloat {
        var lines: [CGFloat] = [categoryHeight, bodyHeight(compact: compact), bottomHeight]
        if showsFavorites { lines.append(favoritesHeight) }
        if showsSymbols { lines.append(symbolsHeight) }
        if showsNavigation { lines.append(navigationHeight) }
        return lines.reduce(0, +) + CGFloat(lines.count - 1) * spacing
    }
}
