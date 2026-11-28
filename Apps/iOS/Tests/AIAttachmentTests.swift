import XCTest
import PDFKit
import UIKit
import AICore
@testable import LearningReader

final class AIAttachmentTests: XCTestCase {
    func testPDFKeepsPageNumbersAndImageOnlyPDFExplainsHowToProceed() throws {
        let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 300))
        try renderer.writePDF(to: url) { context in
            context.beginPage()
            ("Page one text" as NSString).draw(at: CGPoint(x: 20, y: 20), withAttributes: [.font: UIFont.systemFont(ofSize: 16)])
            context.beginPage()
        }
        let attachment = try AIAttachmentFile.load(url)
        XCTAssertTrue(attachment.text.contains("第 1 页"))
        XCTAssertTrue(attachment.text.contains("另有 1 页"))
        let scanned = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("pdf")
        defer { try? FileManager.default.removeItem(at: scanned) }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 60)).image { context in
            context.cgContext.setFillColor(UIColor.black.cgColor)
            context.cgContext.fillEllipse(in: CGRect(x: 12, y: 12, width: 36, height: 36))
        }
        let scanRenderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 300))
        let scanData = scanRenderer.pdfData { context in
            context.beginPage()
            image.draw(at: CGPoint(x: 20, y: 20))
        }
        try scanData.write(to: scanned, options: .atomic)
        XCTAssertEqual(PDFDocument(url: scanned)?.pageCount, 1)
        XCTAssertThrowsError(try AIAttachmentFile.load(scanned)) {
            XCTAssertTrue($0.localizedDescription.contains("添加图片"), $0.localizedDescription)
        }
    }
    func testImportedMarkdownIsInTheModelContextWithOnlyItsNameInTheTranscript() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("lesson.md")
        try "# Private notes".write(to: url, atomically: true, encoding: .utf8)
        var draft = AIAttachmentDraft()
        let entry = try AIAttachmentFile.load(url)
        draft.files = [entry]
        let message = try draft.message("解释资料")
        XCTAssertTrue(message.text.contains("Private notes"))
        XCTAssertTrue(message.displayMarkdown().contains("lesson.md"))
        XCTAssertFalse(message.displayMarkdown().contains("Private notes"))
        XCTAssertFalse(StudyVersion(input: [message], model: "", service: "").transcript.contains("Private notes"))
    }
}


extension AIAttachmentTests {
    func testHomeChatMigrationAndIndependentConversationHistory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = AIMaterial(title: "第一章", text: "原来的提问", document: "旧会话全文")
        let old = AIConversationDraft(profileID: UUID(), record: StudyRecord(material: first, initial: try first.message(), system: "助教", action: .home))
        try JSONEncoder().encode(old).write(to: root.appendingPathComponent("home-conversation.json"))

        let store = HomeChatStore(root: root)
        var index = try store.loadIndex()
        XCTAssertEqual(index.selected, old.record.id)
        XCTAssertEqual(try store.load(old.record.id).record, old.record)

        let next = AIMaterial(title: "第二章", text: "新问题")
        let new = AIConversationDraft(profileID: old.profileID, record: StudyRecord(material: next, initial: try next.message(), system: "助教", action: .home))
        try store.save(new, in: &index)
        index.selected = new.record.id
        try store.select(index)
        XCTAssertEqual(try store.loadIndex().selected, new.record.id)
        XCTAssertEqual(Set(try store.loadIndex().entries.map(\.id)), Set([old.record.id, new.record.id]))
        XCTAssertEqual(try store.load(old.record.id).record.initial.requestDocument, "旧会话全文")
        XCTAssertNil(try store.load(new.record.id).record.initial.requestDocument)
    }
}
