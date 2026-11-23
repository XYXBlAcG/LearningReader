import UIKit
import SwiftMath

@MainActor
enum TeXFormulaRenderer {
    static func image(latex: String, fontSize: Double, block: Bool, textColor: UIColor, background: UIColor? = nil) -> UIImage? {
        let size = CGFloat(max(6, min(96, fontSize)))
        let math = MTMathImage(latex: normalized(latex), fontSize: size, textColor: textColor, labelMode: block ? .display : .text, textAlignment: .left)
        let (error, rendered) = math.asImage()
        guard error == nil, let rendered else { return nil }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 3
        format.opaque = background != nil
        return UIGraphicsImageRenderer(size: rendered.size, format: format).image { context in
            if let background {
                background.setFill()
                context.fill(CGRect(origin: .zero, size: rendered.size))
            }
            rendered.draw(in: CGRect(origin: .zero, size: rendered.size))
        }
    }

    private static func normalized(_ source: String) -> String {
        var value = source.trimmingCharacters(in: .whitespacesAndNewlines)
        for (open, close) in [("$$", "$$"), ("\\[", "\\]"), ("\\(", "\\)"), ("$", "$")] where value.hasPrefix(open) && value.hasSuffix(close) {
            value = String(value.dropFirst(open.count).dropLast(close.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        return value
    }
}
