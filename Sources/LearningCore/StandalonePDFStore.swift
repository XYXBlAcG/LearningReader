import Foundation
import CoreGraphics

/// 单文件 PDF 的独立存储：不进入课程仓库、不复制原 PDF，只记住书签、阅读位置与提问记录。
public struct StandalonePDFRect: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var clamped: StandalonePDFRect {
        let nx = min(max(x, 0), 1)
        let ny = min(max(y, 0), 1)
        let nw = min(max(width, 0), 1 - nx)
        let nh = min(max(height, 0), 1 - ny)
        return StandalonePDFRect(x: nx, y: ny, width: nw, height: nh)
    }

    public var isEmpty: Bool { width <= 0.0001 || height <= 0.0001 }

    /// `rect` 为页面的显示空间矩形（左上角原点归一化）。
    /// `selection` 与 `pageRect` 使用同一个视图坐标系；`flipped` 为对应视图的 `isFlipped`。
    public static func normalize(selection: CGRect, in pageRect: CGRect, flipped: Bool) -> StandalonePDFRect? {
        guard pageRect.width > 0, pageRect.height > 0 else { return nil }
        let clipped = selection.intersection(pageRect)
        guard !clipped.isNull, clipped.width > 0.5, clipped.height > 0.5 else { return nil }
        let x = (clipped.minX - pageRect.minX) / pageRect.width
        let width = clipped.width / pageRect.width
        let y: CGFloat
        if flipped {
            y = (clipped.minY - pageRect.minY) / pageRect.height
        } else {
            y = (pageRect.maxY - clipped.maxY) / pageRect.height
        }
        let height = clipped.height / pageRect.height
        let rect = StandalonePDFRect(x: Double(x), y: Double(y), width: Double(width), height: Double(height)).clamped
        return rect.isEmpty ? nil : rect
    }

    public func viewRect(in pageRect: CGRect, flipped: Bool) -> CGRect {
        let r = clamped
        let width = CGFloat(r.width) * pageRect.width
        let height = CGFloat(r.height) * pageRect.height
        let x = pageRect.minX + CGFloat(r.x) * pageRect.width
        let y: CGFloat
        if flipped {
            y = pageRect.minY + CGFloat(r.y) * pageRect.height
        } else {
            y = pageRect.maxY - (CGFloat(r.y) + CGFloat(r.height)) * pageRect.height
        }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// 用于左上角为原点的位图（例如 PDF 页缩略图）裁剪。
    public func imageRect(in size: CGSize) -> CGRect {
        let r = clamped
        return CGRect(x: CGFloat(r.x) * size.width, y: CGFloat(r.y) * size.height,
                      width: max(1, CGFloat(r.width) * size.width),
                      height: max(1, CGFloat(r.height) * size.height))
    }
}

public struct StandalonePDFTurn: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var question: String
    public var answer: String
    public var error: String?
    public var createdAt: Date
    public var model: String?

    public init(id: UUID = UUID(), question: String, answer: String = "", error: String? = nil,
                createdAt: Date = Date(), model: String? = nil) {
        self.id = id
        self.question = question
        self.answer = answer
        self.error = error
        self.createdAt = createdAt
        self.model = model
    }
}

public struct StandalonePDFRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var pageIndex: Int
    public var rect: StandalonePDFRect
    public var quote: String?
    public var thumbnail: Data?
    public var createdAt: Date
    public var updatedAt: Date
    public var turns: [StandalonePDFTurn]
    public var suggestions: [String]

    public init(id: UUID = UUID(), pageIndex: Int, rect: StandalonePDFRect, quote: String? = nil,
                thumbnail: Data? = nil, createdAt: Date = Date(), updatedAt: Date = Date(),
                turns: [StandalonePDFTurn] = [], suggestions: [String] = []) {
        self.id = id
        self.pageIndex = pageIndex
        self.rect = rect
        self.quote = quote
        self.thumbnail = thumbnail
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.turns = turns
        self.suggestions = suggestions
    }

    public var firstQuestion: String { turns.first?.question ?? "" }
    public var lastQuestion: String { turns.last?.question ?? "" }
    public var lastAnswer: String { turns.last?.answer ?? "" }
    public var isAnswered: Bool { !lastAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

public struct StandalonePDFOutlineItem: Codable, Equatable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var title: String
    public var pageIndex: Int
    public var level: Int
    public var summary: String?

    public init(id: UUID = UUID(), title: String, pageIndex: Int, level: Int = 1, summary: String? = nil) {
        self.id = id
        self.title = title
        self.pageIndex = pageIndex
        self.level = level
        self.summary = summary
    }
}

public struct StandalonePDFOutline: Codable, Equatable, Sendable {
    public var generatedAt: Date
    public var model: String
    public var sourceHash: String
    public var items: [StandalonePDFOutlineItem]

    public init(generatedAt: Date = Date(), model: String, sourceHash: String, items: [StandalonePDFOutlineItem]) {
        self.generatedAt = generatedAt
        self.model = model
        self.sourceHash = sourceHash
        self.items = items
    }
}

public struct StandalonePDFSuggestionCache: Codable, Equatable, Sendable {
    public var generatedAt: Date
    public var contextHash: String
    public var items: [String]

    public init(generatedAt: Date = Date(), contextHash: String, items: [String]) {
        self.generatedAt = generatedAt
        self.contextHash = contextHash
        self.items = items
    }
}

public enum StandalonePDFAnnotationStyle: String, Codable, CaseIterable, Sendable {
    case highlight, underline

    public var title: String { self == .highlight ? "高亮" : "下划线" }
    public var defaultColor: String { self == .highlight ? "#FFE08A" : "#7FA8E8" }
}

public struct StandalonePDFTextSegment: Codable, Equatable, Hashable, Sendable {
    /// UTF-16 offsets in `PDFPage.string`, matching PDFKit's selection ranges.
    public var pageIndex: Int
    public var quote: String
    public var prefix: String
    public var suffix: String
    public var location: Int
    public var length: Int

    public init(pageIndex: Int, quote: String, prefix: String = "", suffix: String = "",
                location: Int, length: Int) {
        self.pageIndex = pageIndex
        self.quote = quote
        self.prefix = prefix
        self.suffix = suffix
        self.location = location
        self.length = length
    }
}

public struct StandalonePDFTextAnnotation: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var segments: [StandalonePDFTextSegment]
    public var style: StandalonePDFAnnotationStyle
    public var color: String
    public var note: String
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: UUID = UUID(), segments: [StandalonePDFTextSegment],
                style: StandalonePDFAnnotationStyle = .highlight,
                color: String? = nil, note: String = "",
                createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.id = id
        self.segments = segments
        self.style = style
        self.color = color ?? style.defaultColor
        self.note = note
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var quote: String { segments.map(\.quote).joined(separator: "\n") }
    public var pageIndex: Int { segments.first?.pageIndex ?? 0 }
    public var firstPageIndex: Int { segments.map(\.pageIndex).min() ?? 0 }
}

public struct StandalonePDFFile: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var bookmark: Data
    public var sourcePath: String
    public var title: String
    public var pageCount: Int
    public var fileSize: Int64?
    public var addedAt: Date
    public var openedAt: Date
    public var lastPageIndex: Int
    public var lastScale: Double?
    public var records: [StandalonePDFRecord]
    public var textAnnotations: [StandalonePDFTextAnnotation]
    public var outline: StandalonePDFOutline?
    /// 按页码（String(pageIndex)）缓存的“猜你想问”，用于尚无提问记录或刚翻到新页时。
    public var pageSuggestions: [String: StandalonePDFSuggestionCache]

    public init(id: UUID = UUID(), bookmark: Data, sourcePath: String, title: String, pageCount: Int,
                fileSize: Int64? = nil, addedAt: Date = Date(), openedAt: Date = Date(),
                lastPageIndex: Int = 0, lastScale: Double? = nil,
                records: [StandalonePDFRecord] = [], textAnnotations: [StandalonePDFTextAnnotation] = [],
                outline: StandalonePDFOutline? = nil,
                pageSuggestions: [String: StandalonePDFSuggestionCache] = [:]) {
        self.id = id
        self.bookmark = bookmark
        self.sourcePath = sourcePath
        self.title = title
        self.pageCount = pageCount
        self.fileSize = fileSize
        self.addedAt = addedAt
        self.openedAt = openedAt
        self.lastPageIndex = lastPageIndex
        self.lastScale = lastScale
        self.records = records
        self.textAnnotations = textAnnotations
        self.outline = outline
        self.pageSuggestions = pageSuggestions
    }

    private enum CodingKeys: String, CodingKey {
        case id, bookmark, sourcePath, title, pageCount, fileSize, addedAt, openedAt, lastPageIndex, lastScale
        case records, textAnnotations, outline, pageSuggestions
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        bookmark = try container.decode(Data.self, forKey: .bookmark)
        sourcePath = try container.decode(String.self, forKey: .sourcePath)
        title = try container.decode(String.self, forKey: .title)
        pageCount = try container.decode(Int.self, forKey: .pageCount)
        fileSize = try container.decodeIfPresent(Int64.self, forKey: .fileSize)
        addedAt = try container.decode(Date.self, forKey: .addedAt)
        openedAt = try container.decode(Date.self, forKey: .openedAt)
        lastPageIndex = try container.decode(Int.self, forKey: .lastPageIndex)
        lastScale = try container.decodeIfPresent(Double.self, forKey: .lastScale)
        records = try container.decodeIfPresent([StandalonePDFRecord].self, forKey: .records) ?? []
        textAnnotations = try container.decodeIfPresent([StandalonePDFTextAnnotation].self, forKey: .textAnnotations) ?? []
        outline = try container.decodeIfPresent(StandalonePDFOutline.self, forKey: .outline)
        pageSuggestions = try container.decodeIfPresent([String: StandalonePDFSuggestionCache].self, forKey: .pageSuggestions) ?? [:]
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(bookmark, forKey: .bookmark)
        try container.encode(sourcePath, forKey: .sourcePath)
        try container.encode(title, forKey: .title)
        try container.encode(pageCount, forKey: .pageCount)
        try container.encodeIfPresent(fileSize, forKey: .fileSize)
        try container.encode(addedAt, forKey: .addedAt)
        try container.encode(openedAt, forKey: .openedAt)
        try container.encode(lastPageIndex, forKey: .lastPageIndex)
        try container.encodeIfPresent(lastScale, forKey: .lastScale)
        try container.encode(records, forKey: .records)
        if !textAnnotations.isEmpty { try container.encode(textAnnotations, forKey: .textAnnotations) }
        try container.encodeIfPresent(outline, forKey: .outline)
        if !pageSuggestions.isEmpty { try container.encode(pageSuggestions, forKey: .pageSuggestions) }
    }

    public var displayName: String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "未命名 PDF" : name
    }

    public var displayFileSize: String? {
        guard let fileSize else { return nil }
        return ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }

    public var recordCount: Int { records.count }
    public var annotationCount: Int { textAnnotations.count }
}

public struct StandalonePDFLibrary: Codable, Equatable, Sendable {
    public static let maximumFiles = 16
    public var files: [StandalonePDFFile]
    public var selectedFileID: UUID?

    public init(files: [StandalonePDFFile] = [], selectedFileID: UUID? = nil) {
        self.files = files
        self.selectedFileID = selectedFileID
    }

    public var selectedFile: StandalonePDFFile? {
        get { files.first { $0.id == selectedFileID } }
        set {
            guard let newValue, let index = files.firstIndex(where: { $0.id == newValue.id }) else { return }
            files[index] = newValue
        }
    }

    public mutating func upsert(_ file: StandalonePDFFile) {
        if let index = files.firstIndex(where: { $0.id == file.id }) {
            files[index] = file
        } else {
            files.insert(file, at: 0)
        }
        selectedFileID = file.id
        files.sort { $0.openedAt > $1.openedAt }
        if files.count > Self.maximumFiles {
            let removed = files.suffix(files.count - Self.maximumFiles)
            files.removeLast(files.count - Self.maximumFiles)
            if let selected = selectedFileID, removed.contains(where: { $0.id == selected }) {
                selectedFileID = files.first?.id
            }
        }
    }

    public mutating func remove(_ id: UUID) {
        files.removeAll { $0.id == id }
        if selectedFileID == id { selectedFileID = files.first?.id }
    }
}

public struct StandalonePDFRepository: Sendable {
    public let directory: URL
    public var libraryURL: URL { directory.appendingPathComponent("library.json") }

    public init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.directory = support.appendingPathComponent("LearningReader/StandalonePDF")
        }
    }

    public func load() throws -> StandalonePDFLibrary {
        guard FileManager.default.fileExists(atPath: libraryURL.path) else { return StandalonePDFLibrary() }
        let data = try Data(contentsOf: libraryURL)
        return try JSONDecoder().decode(StandalonePDFLibrary.self, from: data)
    }

    public func save(_ library: StandalonePDFLibrary) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(library)
        try data.write(to: libraryURL, options: .atomic)
    }
}
