import XCTest
import ZIPFoundation
@testable import LearningReader

final class ClassroomInboxTests: XCTestCase {
    func testSharedQuizSurvivesUntilImportIsAcknowledged() throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = EnglishQuizShareInbox(root: root)
        let data = Data("# Lesson\n\n```quiz-review\n{}\n```".utf8)
        XCTAssertThrowsError(try inbox.enqueue(Data("Ordinary text".utf8), name: "notes.md"))
        let entry = try inbox.enqueue(data, name: "lesson.md")
        let reopened = EnglishQuizShareInbox(root: root)
        XCTAssertEqual(try reopened.pending().first?.id, entry.id)
        XCTAssertEqual(try reopened.load(entry), data)
        try reopened.remove(entry)
        XCTAssertTrue(try reopened.pending().isEmpty)
    }
    @MainActor
    func testCaptureGroupsByDayAndCourseAndReplaysIdempotently() throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = ClassroomInbox(root: root.appendingPathComponent("incoming"))
        let course = ClassroomInboxCourse(id: "math", key: "math-key", title: "微积分")
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-25T06:00:00Z"))
        let photo = root.appendingPathComponent("board.jpg")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data([0xff, 0xd8, 0xff]).write(to: photo)

        let workspace = ClassroomWorkspace(root: root.appendingPathComponent("classroom"))
        let packet = try inbox.enqueue(course: course, date: date, notes: "先检查端点", files: [.init(url: photo, name: photo.lastPathComponent, kind: .image)])
        let contents = inbox.contents(of: packet)
        let lesson = try workspace.receive(packet, files: contents)
        _ = try workspace.receive(packet, files: contents)
        XCTAssertEqual(workspace.lessons.count, 1)
        XCTAssertEqual(workspace.lessons.first?.notes?.map(\.text), ["先检查端点"])
        XCTAssertEqual(workspace.lessons.first?.attachments.map(\.name), ["board.jpg"])
        XCTAssertEqual(try Data(contentsOf: workspace.file(try XCTUnwrap(lesson.attachments.first))), Data([0xff, 0xd8, 0xff]))
        XCTAssertEqual(try workspace.today(course: course, source: nil, at: date.addingTimeInterval(30)).id, lesson.id)
        XCTAssertNotEqual(try workspace.today(course: .init(id: "en", key: "en", title: "英语"), source: nil, at: date).id, lesson.id)
    }

    func testPendingPresentsValidCapturesEvenWithAnInvalidPacket() throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = ClassroomInbox(root: root)
        let valid = try inbox.enqueue(course: nil, notes: "关键词", files: [])
        let broken = root.appendingPathComponent(UUID().uuidString).appendingPathExtension("classroom")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data("not a packet".utf8).write(to: broken.appendingPathComponent("packet.json"))
        let waiting = try inbox.pending()
        XCTAssertEqual(waiting.count, 2)
        XCTAssertEqual(try waiting.first?.packet.get().id, valid.id)
        XCTAssertThrowsError(try waiting.last?.packet.get())
    }

    @MainActor
    func testPPTXUsesPresentationOrderAndKeepsSourcePageNumbers() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("lecture.pptx")
        let archive = try Archive(url: file, accessMode: .create)
        let entries = [
            "ppt/presentation.xml": #"<p:presentation xmlns:p="urn:pres" xmlns:r="urn:rel"><p:sldIdLst><p:sldId id="11" r:id="front"/><p:sldId id="10" r:id="back"/></p:sldIdLst></p:presentation>"#,
            "ppt/_rels/presentation.xml.rels": #"<Relationships><Relationship Id="back" Type="types/slide" Target="slides/slide1.xml"/><Relationship Id="front" Type="types/slide" Target="slides/slide2.xml"/></Relationships>"#,
            "ppt/slides/slide1.xml": #"<p:sld xmlns:p="urn:pres" xmlns:a="urn:draw"><a:p><a:r><a:t>定理</a:t></a:r><a:r><a:t>的证明</a:t></a:r></a:p></p:sld>"#,
            "ppt/slides/slide2.xml": #"<p:sld xmlns:p="urn:pres" xmlns:a="urn:draw"><a:p><a:r><a:t>课程提纲</a:t></a:r></a:p></p:sld>"#
        ]
        for (path, text) in entries {
            let data = Data(text.utf8)
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { position, size in
                data.subdata(in: Int(position)..<(Int(position) + size))
            }
        }

        let pages = try ClassroomPresentation(url: file).pages()
        XCTAssertEqual(pages.map(\.text), ["课程提纲", "定理的证明"])
        XCTAssertEqual(try ClassroomPresentation(url: file).pages([2]).first?.number, 2)

        let workspace = ClassroomWorkspace(root: root.appendingPathComponent("classroom"))
        let lesson = try workspace.today(course: nil, source: nil)
        let captured = try workspace.record(notes: "复盘证明", files: [.init(url: file, name: "lecture.pptx", kind: .presentation)], lessonID: lesson.id)
        var attached = try XCTUnwrap(captured.attachments.first)
        attached.selectedPages = [2]
        let messages = try await workspace.contextMessages(captured, sources: [attached])
        XCTAssertTrue(messages.contains { $0.text.contains("复盘证明") })
        XCTAssertTrue(messages.contains { $0.text.contains("[S1 p2]") && $0.text.contains("定理的证明") })
        XCTAssertFalse(messages.contains { $0.text.contains("[S1 p1]") || $0.text.contains("课程提纲") })
    }

    func testCitationLinksOnlyResolvePagesActuallyProvidedToTheModel() throws {
        let slides = ClassroomAttachment(id: UUID(), name: "Slides.pptx", filename: "slides.pptx", kind: .presentation, selectedPages: [2, 5])
        let photo = ClassroomAttachment(id: UUID(), name: "Photo.jpg", filename: "photo.jpg", kind: .image)
        let text = "定义 [S1 p2]，幻灯片 [S1 p3]，照片 [S2 p1]。[外部](https://classroom-source.zhixu.invalid/2/8)"
        let markdown = ClassroomCitation.markdown(text, sources: [slides, photo], pages: [slides.id: [2, 5], photo.id: [1]])
        XCTAssertTrue(markdown.contains("https://classroom-source.zhixu.invalid/1/2"))
        XCTAssertFalse(markdown.contains("https://classroom-source.zhixu.invalid/1/3"))
        XCTAssertTrue(markdown.contains("https://classroom-source.zhixu.invalid/2/1"))
        let url = try XCTUnwrap(URL(string: "https://classroom-source.zhixu.invalid/2/8"))
        XCTAssertNil(ClassroomCitation.resolve(url, sources: [slides, photo], pages: [slides.id: [2, 5], photo.id: [1]]))
    }
}
