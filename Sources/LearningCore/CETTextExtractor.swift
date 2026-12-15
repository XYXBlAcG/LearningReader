import Foundation

#if canImport(PDFKit)
import PDFKit
#endif
#if canImport(Vision)
import Vision
#endif
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// Extracts text from CET paper and answer PDFs. Text-layer PDFs are read
/// directly; scanned pages are recognised with Vision and reconstructed by
/// column so two-column answer pages keep each question's explanation together.
public enum CETTextExtractor {
    /// Paper pages put each question's A/C and B/D options in two columns, so
    /// they must be read row by row. Answer books put a whole explanation in
    /// one column, so they are read column by column.
    public enum Layout: Sendable {
        case rows
        case columns
    }

    public struct Page: Sendable {
        public let number: Int
        public let text: String
    }

    public static func text(from url: URL,
                            progress: ((Double, String) -> Void)? = nil,
                            layout: Layout = .columns,
                            forceOCR: Bool = false) throws -> String {
        guard let document = PDFDocument(url: url) else {
            throw ReaderError.course("无法打开 PDF：\(url.lastPathComponent)")
        }
        return try text(from: document, progress: progress, layout: layout, forceOCR: forceOCR)
    }

    public static func pages(from url: URL,
                             progress: ((Double, String) -> Void)? = nil,
                             layout: Layout = .columns,
                             forceOCR: Bool = false) throws -> [Page] {
        guard let document = PDFDocument(url: url) else {
            throw ReaderError.course("无法打开 PDF：\(url.lastPathComponent)")
        }
        return try pages(from: document, progress: progress, layout: layout, forceOCR: forceOCR)
    }

    public static func text(from document: PDFDocument,
                            progress: ((Double, String) -> Void)? = nil,
                            layout: Layout = .columns,
                            forceOCR: Bool = false) throws -> String {
        try pages(from: document, progress: progress, layout: layout, forceOCR: forceOCR)
            .map(\.text).joined(separator: "\n\n")
    }

    public static func pages(from document: PDFDocument,
                             progress: ((Double, String) -> Void)? = nil,
                             layout: Layout = .columns,
                             forceOCR: Bool = false) throws -> [Page] {
        guard document.pageCount > 0 else { throw ReaderError.course("PDF 没有页面。") }
        let documentHasText = !forceOCR && documentHasTextLayer(document)
        var result: [Page] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let value: String
            if documentHasText, let text = page.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                value = text
            } else {
                value = try recognize(page: page, layout: layout)
            }
            result.append(Page(number: index + 1, text: value))
            progress?(Double(index + 1) / Double(document.pageCount), "读取第 \(index + 1) 页")
        }
        return result
    }

    /// Decides once for the whole document. A text-layer paper often has pages
    /// without the words `Part` or `Section`; deciding per page would send those
    /// pages through OCR and lose punctuation such as paragraph labels.
    static func documentHasTextLayer(_ document: PDFDocument) -> Bool {
        let sampleCount = min(3, document.pageCount)
        let sample = (0..<sampleCount).compactMap { document.page(at: $0)?.string }.joined(separator: "\n")
        let letters = sample.unicodeScalars.reduce(0) { count, scalar in
            CharacterSet.letters.contains(scalar) ? count + 1 : count
        }
        guard letters > 500 else { return false }
        return sample.contains("Part") || sample.contains("Directions") || sample.contains("Section")
            || sample.contains("Writing") || sample.contains("Comprehension")
    }

    static func hasTextLayer(_ text: String) -> Bool {
        let letters = text.unicodeScalars.reduce(0) { count, scalar in
            CharacterSet.letters.contains(scalar) ? count + 1 : count
        }
        guard letters > 400 else { return false }
        return text.contains("Part") || text.contains("Directions") || text.contains("Section")
    }

    static func recognize(page: PDFPage, layout: Layout = .columns) throws -> String {
        #if canImport(Vision)
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 1, bounds.height > 1 else { return "" }
        let scale: CGFloat = 2
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let image = page.thumbnail(of: size, for: .mediaBox)
        let cgImage: CGImage
        #if canImport(AppKit)
        var rect = CGRect(origin: .zero, size: size)
        guard let value = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
            throw ReaderError.course("无法渲染 PDF 页面。")
        }
        cgImage = value
        #elseif canImport(UIKit)
        guard let value = image.cgImage else {
            throw ReaderError.course("无法渲染 PDF 页面。")
        }
        cgImage = value
        #else
        throw ReaderError.course("当前平台不支持 PDF 识别。")
        #endif

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request])

        struct Line {
            let text: String
            let box: CGRect
        }
        let lines = (request.results ?? []).compactMap { observation -> Line? in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            return Line(text: text, box: observation.boundingBox)
        }
        let rows: () -> String = {
            lines.sorted { left, right in
                if abs(left.box.maxY - right.box.maxY) > 0.004 { return left.box.maxY > right.box.maxY }
                return left.box.minX < right.box.minX
            }.map(\.text).joined(separator: "\n")
        }
        let columns: () -> String = {
            let spanning = lines.filter { $0.box.width > 0.55 }
                .sorted { $0.box.maxY > $1.box.maxY }
            let left = lines.filter { $0.box.width <= 0.55 && $0.box.midX < 0.5 }
                .sorted { $0.box.maxY > $1.box.maxY }
            let right = lines.filter { $0.box.width <= 0.55 && $0.box.midX >= 0.5 }
                .sorted { $0.box.maxY > $1.box.maxY }
            return (spanning + left + right).map(\.text).joined(separator: "\n")
        }
        switch layout {
        case .rows:
            return rows()
        case .columns:
            return columns()
        }
        #else
        throw ReaderError.course("当前平台不支持 PDF 识别。")
        #endif
    }
}
