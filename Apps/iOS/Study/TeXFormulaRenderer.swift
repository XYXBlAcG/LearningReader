import UIKit
import SwiftMath

struct TeXFormulaRequest: Decodable {
    let id: String
    let source: String
    let block: Bool
    let fontSize: Double
    let maxWidth: Double?
}

struct TeXFormulaImage: Encodable {
    let id: String
    let data: String
    let width: Double
    let height: Double
    let block: Bool
}

@MainActor
enum TeXFormulaRenderer {
    static func render(_ requests: [TeXFormulaRequest]) -> [TeXFormulaImage] {
        requests.compactMap { request in
            let label = MTMathUILabel()
            label.latex = normalized(request.source)
            label.labelMode = request.block ? .display : .text
            label.textColor = .black
            label.textAlignment = .left
            let size = CGFloat(max(6, min(72, request.fontSize)))
            label.fontSize = size
            label.font = MTFontManager().font(withName: MathFont.latinModernFont.rawValue, size: size)
            let limit = CGFloat(request.maxWidth ?? 0)
            let fitted = label.sizeThatFits(CGSize(width: limit > 0 ? limit : .greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
            print("TEX_FORMULA source=\(normalized(request.source)) error=\(String(describing: label.error)) size=\(fitted) font=\(String(describing: label.font))")
            guard fitted.width > 0, fitted.height > 0, label.error == nil else { return nil }
            label.frame = CGRect(origin: .zero, size: fitted)
            label.setNeedsLayout()
            label.layoutIfNeeded()
            label.layoutSubviews()
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 3
            format.opaque = true
            let image = UIGraphicsImageRenderer(size: fitted, format: format).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: fitted))
                label.layer.render(in: context.cgContext)
            }
            guard let data = image.pngData() else { return nil }
            return TeXFormulaImage(id: request.id, data: "data:image/png;base64," + data.base64EncodedString(), width: Double(fitted.width), height: Double(fitted.height), block: request.block)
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
