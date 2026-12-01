import XCTest
import ZIPFoundation
@testable import LearningReader

final class ClassroomArchiveTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testNotesMarkdownKeepsRepositoryStyleAndNormalizesLegacyFormat() {
        let draft = ClassroomDraft(text: "# 微积分 · 定积分\n\n由 \\(x^2\\) 与\n\\[\n\\int_0^1 f(x)\\,dx\n\\]\n可得。[S1 p1]", sources: [])
        XCTAssertEqual(ClassroomArchive.notesMarkdown(draft),
                       "# 微积分 · 定积分\n\n由 $x^2$ 与\n\n$$\n\\int_0^1 f(x)\\,dx\n$$\n\n可得。\n")
    }

    func testNotesMarkdownDoesNotPrependTitleOrMetadata() {
        let draft = ClassroomDraft(text: "# 微积分 · 定积分\n\n2026 年 11 月 30 日课堂笔记。", sources: [])
        let notes = ClassroomArchive.notesMarkdown(draft)
        XCTAssertEqual(notes.components(separatedBy: "\n").filter { $0.hasPrefix("# ") }.count, 1)
        XCTAssertFalse(notes.contains("关键词："))
        XCTAssertFalse(notes.contains("章节："))
        XCTAssertFalse(notes.contains("日期："))
    }

    func testPackageWritesNotesManifestAndSources() throws {
        let attachment = ClassroomAttachment(id: UUID(), name: "板书.jpg", filename: "board.jpg",
                                             kind: .image, selectedPages: [1])
        let source = root.appendingPathComponent("board.jpg")
        try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: source)
        let date = ISO8601DateFormatter().date(from: "2026-11-30T00:25:24Z")!
        var draft = ClassroomDraft(text: "# 微积分 · 定积分\n\n2026 年 11 月 30 日课堂笔记。", sources: [attachment])
        draft.keywords = "定积分"
        draft.model = "deepseek-v4.1-flash"
        draft.confirmed = true
        let lesson = ClassroomLesson(id: UUID(), title: "定积分", source: nil, date: date)
        let data = try ClassroomArchive.package(lesson: lesson, draft: draft, file: { _ in source })
        let zip = root.appendingPathComponent("classroom.zip")
        try data.write(to: zip)
        let output = root.appendingPathComponent("out")
        try FileManager.default.unzipItem(at: zip, to: output)
        let folder = output.appendingPathComponent("知序课堂")
        let notes = try String(contentsOf: folder.appendingPathComponent("notes.md"), encoding: .utf8)
        XCTAssertEqual(notes, "# 微积分 · 定积分\n\n2026 年 11 月 30 日课堂笔记。\n")
        let manifestData = try Data(contentsOf: folder.appendingPathComponent("manifest.json"))
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: manifestData) as? [String: Any])
        XCTAssertEqual(manifest["title"] as? String, "定积分")
        XCTAssertEqual(manifest["keywords"] as? String, "定积分")
        XCTAssertEqual(manifest["model"] as? String, "deepseek-v4.1-flash")
        XCTAssertEqual(manifest["confirmed"] as? Bool, true)
        let sources = try XCTUnwrap(manifest["sources"] as? [[String: Any]])
        XCTAssertEqual(sources.count, 1)
        XCTAssertEqual(sources.first?["label"] as? String, "S1")
        XCTAssertEqual(sources.first?["kind"] as? String, "image")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("sources/S1-板书.jpg").path))
    }
}
