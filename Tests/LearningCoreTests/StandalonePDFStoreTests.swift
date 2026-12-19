import XCTest
@testable import LearningCore

final class StandalonePDFStoreTests: XCTestCase {
    func testNormalizedRectUsesDisplayTopLeftForFlippedView() {
        let page = CGRect(x: 100, y: 40, width: 400, height: 500)
        let selection = CGRect(x: 200, y: 140, width: 100, height: 200)
        let rect = try! XCTUnwrap(StandalonePDFRect.normalize(selection: selection, in: page, flipped: true))
        XCTAssertEqual(rect.x, 0.25, accuracy: 0.0001)
        XCTAssertEqual(rect.y, 0.2, accuracy: 0.0001)
        XCTAssertEqual(rect.width, 0.25, accuracy: 0.0001)
        XCTAssertEqual(rect.height, 0.4, accuracy: 0.0001)
        let restored = rect.viewRect(in: page, flipped: true)
        XCTAssertEqual(restored.minX, selection.minX, accuracy: 0.01)
        XCTAssertEqual(restored.minY, selection.minY, accuracy: 0.01)
        XCTAssertEqual(restored.width, selection.width, accuracy: 0.01)
        XCTAssertEqual(restored.height, selection.height, accuracy: 0.01)
        let pixels = rect.imageRect(in: CGSize(width: 400, height: 500))
        XCTAssertEqual(pixels.minX, 100, accuracy: 0.01)
        XCTAssertEqual(pixels.minY, 100, accuracy: 0.01)
    }

    func testNormalizedRectUsesTopLeftForUnflippedView() {
        let page = CGRect(x: 0, y: 0, width: 200, height: 100)
        let selection = CGRect(x: 50, y: 10, width: 100, height: 20)
        let rect = try! XCTUnwrap(StandalonePDFRect.normalize(selection: selection, in: page, flipped: false))
        XCTAssertEqual(rect.x, 0.25, accuracy: 0.0001)
        XCTAssertEqual(rect.y, 0.7, accuracy: 0.0001)
        let restored = rect.viewRect(in: page, flipped: false)
        XCTAssertEqual(restored.minX, selection.minX, accuracy: 0.01)
        XCTAssertEqual(restored.minY, selection.minY, accuracy: 0.01)
        XCTAssertEqual(restored.width, selection.width, accuracy: 0.01)
        XCTAssertEqual(restored.height, selection.height, accuracy: 0.01)
    }

    func testNormalizeClampsToPageAndRejectsTinySelection() {
        let page = CGRect(x: 0, y: 0, width: 100, height: 100)
        let outside = StandalonePDFRect.normalize(selection: CGRect(x: -50, y: 80, width: 80, height: 50), in: page, flipped: true)
        XCTAssertEqual(outside?.x, 0)
        XCTAssertEqual(try XCTUnwrap(outside?.y), 0.8, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(outside?.width), 0.3, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(outside?.height), 0.2, accuracy: 0.0001)
        XCTAssertNil(StandalonePDFRect.normalize(selection: CGRect(x: 120, y: 120, width: 20, height: 20), in: page, flipped: true))
        XCTAssertNil(StandalonePDFRect.normalize(selection: CGRect(x: 10, y: 10, width: 0.2, height: 30), in: page, flipped: true))
    }

    func testLibraryKeepsRecentFilesAndDropsOverflow() {
        var library = StandalonePDFLibrary()
        var ids: [UUID] = []
        let base = Date(timeIntervalSince1970: 1_000)
        for index in 0..<(StandalonePDFLibrary.maximumFiles + 2) {
            let file = StandalonePDFFile(bookmark: Data([UInt8(index)]), sourcePath: "/tmp/\(index).pdf",
                                         title: "\(index).pdf", pageCount: 2,
                                         openedAt: base.addingTimeInterval(Double(index)))
            ids.append(file.id)
            library.upsert(file)
        }
        XCTAssertEqual(library.files.count, StandalonePDFLibrary.maximumFiles)
        XCTAssertEqual(library.files.first?.title, "\(StandalonePDFLibrary.maximumFiles + 1).pdf")
        XCTAssertEqual(library.files.last?.title, "2.pdf")
        XCTAssertEqual(library.selectedFileID, ids.last)
        library.remove(ids.last!)
        XCTAssertEqual(library.files.count, StandalonePDFLibrary.maximumFiles - 1)
        XCTAssertNotNil(library.selectedFileID)
    }

    func testRepositoryRoundTripsRecordsOutlineAndSuggestions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("StandalonePDF-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let repo = StandalonePDFRepository(directory: directory)
        var record = StandalonePDFRecord(pageIndex: 11, rect: StandalonePDFRect(x: 0.1, y: 0.2, width: 0.5, height: 0.3),
                                         quote: "Scaled Dot-Product Attention", thumbnail: Data([1, 2, 3]))
        record.turns = [StandalonePDFTurn(question: "为什么除以 √d？", answer: "因为……", model: "text")]
        record.suggestions = ["多头注意力有什么好处？"]
        var file = StandalonePDFFile(bookmark: Data([9, 8]), sourcePath: "/tmp/attention.pdf",
                                     title: "Attention.pdf", pageCount: 34, fileSize: 1_400_000,
                                     lastPageIndex: 11, lastScale: 1.25, records: [record])
        file.outline = StandalonePDFOutline(model: "text", sourceHash: "hash",
                                            items: [StandalonePDFOutlineItem(title: "引言", pageIndex: 0, level: 1, summary: "背景")])
        file.pageSuggestions["11"] = StandalonePDFSuggestionCache(contextHash: "h", items: ["多头注意力是什么？"])
        var library = StandalonePDFLibrary()
        library.upsert(file)
        try repo.save(library)
        let loaded = try repo.load()
        XCTAssertEqual(loaded, library)
        XCTAssertEqual(loaded.selectedFile?.records.first?.turns.first?.question, "为什么除以 √d？")
        XCTAssertEqual(loaded.selectedFile?.outline?.items.first?.title, "引言")
        XCTAssertEqual(loaded.selectedFile?.pageSuggestions["11"]?.items, ["多头注意力是什么？"])
    }

    func testRepositoryReturnsEmptyLibraryWhenMissing() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Missing-\(UUID().uuidString)")
        let repo = StandalonePDFRepository(directory: directory)
        XCTAssertEqual(try repo.load(), StandalonePDFLibrary())
    }
}
