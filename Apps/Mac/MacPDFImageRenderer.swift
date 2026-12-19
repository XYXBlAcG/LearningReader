import Foundation
import PDFKit
import AppKit
import ImageIO
import UniformTypeIdentifiers
import AICore
import LearningCore

/// 从 PDF 页面截取归一化区域并编码成 AI 可用的 JPEG，同时生成记录列表使用的小缩略图。
enum MacPDFImageRenderer {
    struct Crop {
        let image: AIImage
        let thumbnail: Data?
        let pixelSize: CGSize
    }

    static let maximumImageBytes = 8_000_000

    static func crop(page: PDFPage, rect: StandalonePDFRect, maxDimension: CGFloat = 1600) -> Crop? {
        let box: PDFDisplayBox = .mediaBox
        let bounds = page.bounds(for: box)
        guard bounds.width > 0, bounds.height > 0, !rect.isEmpty else { return nil }
        let rotation = ((page.rotation % 360) + 360) % 360
        let cg: CGImage?
        if rotation % 90 == 0, rotation != 0 {
            cg = rotatedCrop(page: page, rect: rect, box: box, maxDimension: maxDimension)
        } else {
            cg = directCrop(page: page, rect: rect, box: box, maxDimension: maxDimension)
        }
        guard let cg, cg.width > 0, cg.height > 0 else { return nil }
        guard var data = jpegData(from: cg, quality: 0.82) else { return nil }
        if data.count > maximumImageBytes {
            guard let smaller = jpegData(from: cg, quality: 0.6) else { return nil }
            data = smaller
        }
        guard data.count <= maximumImageBytes else { return nil }
        return Crop(image: AIImage(data: data, mimeType: "image/jpeg"),
                    thumbnail: thumbnailData(from: cg, maxDimension: 160, quality: 0.72),
                    pixelSize: CGSize(width: cg.width, height: cg.height))
    }

    static func thumbnailOnly(page: PDFPage, rect: StandalonePDFRect) -> Data? {
        let box: PDFDisplayBox = .mediaBox
        let bounds = page.bounds(for: box)
        guard bounds.width > 0, bounds.height > 0, !rect.isEmpty else { return nil }
        let rotation = ((page.rotation % 360) + 360) % 360
        let cg: CGImage?
        if rotation % 90 == 0, rotation != 0 {
            cg = rotatedCrop(page: page, rect: rect, box: box, maxDimension: 320)
        } else {
            cg = directCrop(page: page, rect: rect, box: box, maxDimension: 320)
        }
        guard let cg else { return nil }
        return thumbnailData(from: cg, maxDimension: 160, quality: 0.72)
    }

    static func quote(page: PDFPage, selection: PDFSelection?) -> String? {
        guard let text = selection?.string else { return nil }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(2_000))
    }

    // MARK: - Rendering

    private static func directCrop(page: PDFPage, rect: StandalonePDFRect, box: PDFDisplayBox, maxDimension: CGFloat) -> CGImage? {
        let bounds = page.bounds(for: box)
        let r = rect.clamped
        let selection = CGRect(x: bounds.minX + CGFloat(r.x) * bounds.width,
                               y: bounds.minY + (1 - CGFloat(r.y) - CGFloat(r.height)) * bounds.height,
                               width: max(1, CGFloat(r.width) * bounds.width),
                               height: max(1, CGFloat(r.height) * bounds.height))
        let scale = max(0.6, min(maxDimension / max(selection.width, selection.height), 3.0))
        let pixelWidth = max(32, Int((selection.width * scale).rounded()))
        let pixelHeight = max(32, Int((selection.height * scale).rounded()))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                      bitmapInfo: info) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        context.interpolationQuality = .high
        context.saveGState()
        context.scaleBy(x: CGFloat(pixelWidth) / selection.width, y: CGFloat(pixelHeight) / selection.height)
        context.translateBy(x: -selection.minX, y: -selection.minY)
        page.draw(with: box, to: context)
        context.restoreGState()
        return context.makeImage()
    }

    private static func rotatedCrop(page: PDFPage, rect: StandalonePDFRect, box: PDFDisplayBox, maxDimension: CGFloat) -> CGImage? {
        let bounds = page.bounds(for: box)
        let rotation = ((page.rotation % 360) + 360) % 360
        let swapped = rotation == 90 || rotation == 270
        let displayWidth = swapped ? bounds.height : bounds.width
        let displayHeight = swapped ? bounds.width : bounds.height
        guard displayWidth > 0, displayHeight > 0 else { return nil }
        let r = rect.clamped
        let selectionPoints = max(CGFloat(r.width) * displayWidth, CGFloat(r.height) * displayHeight)
        let desired = max(1.2, min(maxDimension / max(selectionPoints, 1), 4.0))
        let fullWidth = min(4_200, max(600, Int((displayWidth * desired).rounded())))
        let fullHeight = max(1, Int((CGFloat(fullWidth) * displayHeight / displayWidth).rounded()))
        let image = page.thumbnail(of: CGSize(width: fullWidth, height: fullHeight), for: box)
        var proposed = CGRect(origin: .zero, size: image.size)
        guard let base = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else { return nil }
        let imageSize = CGSize(width: base.width, height: base.height)
        let crop = r.imageRect(in: imageSize).integral.intersection(CGRect(origin: .zero, size: imageSize))
        guard !crop.isNull, crop.width >= 1, crop.height >= 1 else { return nil }
        return base.cropping(to: crop)
    }

    private static func thumbnailData(from image: CGImage, maxDimension: CGFloat, quality: Double) -> Data? {
        let longest = CGFloat(max(image.width, image.height))
        guard longest > maxDimension else { return jpegData(from: image, quality: quality) }
        let ratio = maxDimension / longest
        let width = max(1, Int((CGFloat(image.width) * ratio).rounded()))
        let height = max(1, Int((CGFloat(image.height) * ratio).rounded()))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: colorSpace,
                                      bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let thumb = context.makeImage() else { return nil }
        return jpegData(from: thumb, quality: quality)
    }

    static func jpegData(from image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
