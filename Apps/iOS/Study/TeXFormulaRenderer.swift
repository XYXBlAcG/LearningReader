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
            let size = CGFloat(max(6, min(72, request.fontSize)))
            let math = MTMathImage(latex: normalized(request.source), fontSize: size, textColor: .black, labelMode: request.block ? .display : .text, textAlignment: .left)
            let (error, rendered) = math.asImage()
            guard error == nil, let rendered else { return nil }
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 3
            format.opaque = true
            let image = UIGraphicsImageRenderer(size: rendered.size, format: format).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: rendered.size))
                rendered.draw(in: CGRect(origin: .zero, size: rendered.size))
            }
            guard let data = image.pngData() else { return nil }
            return TeXFormulaImage(id: request.id, data: "data:image/png;base64," + data.base64EncodedString(), width: Double(rendered.size.width), height: Double(rendered.size.height), block: request.block)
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
