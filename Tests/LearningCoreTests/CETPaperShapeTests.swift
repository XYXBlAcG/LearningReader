import Foundation
import XCTest
@testable import LearningCore

final class CETPaperShapeTests: XCTestCase {
    func testOfficialPaperShapesForReadingTranslationAndWriting() throws {
        for (band, lower, upper) in [(4, 120, 180), (6, 150, 200)] {
            let paper = try sample(band: band, lower: lower, upper: upper)
            XCTAssertEqual(paper.submissionParts.map(\.minutes), [30, 40, 30])
            XCTAssertEqual(paper.questions.filter { $0.item.kind == .bankChoice }.count, 20)
            XCTAssertEqual(paper.questions.filter { $0.item.kind == .singleChoice }.count, 10)
            XCTAssertEqual(paper.questions.first?.item.minWords, lower)
            XCTAssertEqual(paper.questions.first?.item.maxWords, upper)
            let writing = try XCTUnwrap(paper.sections.first)
            XCTAssertEqual(paper.illustration(for: writing)?.image.mimeType, band == 4 ? "image/png" : nil)
            XCTAssertEqual(paper.sections.first(where: { $0.id == "bank" })?.choices?.count, 15)
            let bank = paper.questions.filter { $0.section.id == "bank" }
            var attempt = EnglishAttempt(courseKey: "shape", paper: paper)
            for question in bank { try attempt.answer("option-\(question.number - 1)", to: question.id) }
            try attempt.submit("reading")
            XCTAssertEqual(attempt.results.filter { $0.status == .correct }.count, 10)
            XCTAssertEqual(attempt.results.filter { $0.status == .draft }.count, 2)
        }
    }

    func testPersonalReportDoesNotMixRetakesWithIndependentEvidence() throws {
        let paper = try sample(band: 4, lower: 120, upper: 180)
        let firstDate = Date(timeIntervalSince1970: 1000)
        let question = try XCTUnwrap(paper.questions.first { $0.section.id == "single" })
        var first = EnglishAttempt(courseKey: "course", paper: paper, now: firstDate)
        try first.answer("option-2", to: question.id)
        try first.submit("reading")
        var retake = EnglishAttempt(courseKey: "course", paper: paper, now: firstDate.addingTimeInterval(1))
        try retake.answer("option-1", to: question.id)
        try retake.submit("reading")
        let report = EnglishReport(attempts: [retake, first])
        XCTAssertEqual(report.attempts.count, 2)
        XCTAssertEqual(report.independent.map(\.id), [first.id])
        XCTAssertEqual(report.skills.first?.incorrect, 1)
        XCTAssertTrue(report.markdown.contains("## 下一步"))
        XCTAssertEqual(EnglishWordCount.count("I can't re-read it."), 4)
    }

    private func sample(band: Int, lower: Int, upper: Int) throws -> EnglishPaper {
        typealias Object = [String: Any]
        let options: (Int) -> [Object] = { count in
            (1...count).map { ["id": "option-\($0)", "label": String($0), "text": "Option \($0)"] }
        }
        var writing: Object = ["id": "writing", "title": "Writing", "items": [
            ["id": "writing-1", "kind": "writing", "prompt": "Explain a change you would make.", "points": 15,
             "minWords": lower, "maxWords": upper, "skills": ["writing.task"],
             "rubric": [["id": "task", "label": "Task", "points": 15, "criteria": "Explain the change."]]]
        ]]
        if band == 4 { writing["materialID"] = "cartoon" }
        let translation: Object = ["id": "translation", "title": "Translation", "items": [
            ["id": "translation-1", "kind": "translation", "prompt": "将原句翻译为英文。", "points": 15,
             "skills": ["translation.meaning"], "rubric": [["id": "meaning", "label": "Meaning", "points": 15, "criteria": "Preserve meaning."]]]
        ]]
        let reading: [Object] = [
            ["id": "bank", "title": "Banked cloze", "materialID": "cloze-text", "reuseChoices": false, "choices": options(15),
             "items": (1...10).map { ["id": "b\($0)", "kind": "bankChoice", "prompt": "Fill blank \($0).", "points": 1,
                                      "skills": ["reading.context"], "correctChoiceID": "option-\($0)", "explanation": "Word use."] }],
            ["id": "matching", "title": "Matching", "materialID": "matching-text", "reuseChoices": true, "choices": options(12),
             "items": (1...10).map { ["id": "m\($0)", "kind": "bankChoice", "prompt": "Match statement \($0).", "points": 1,
                                      "skills": ["reading.detail"], "correctChoiceID": "option-1", "explanation": "Textual evidence."] }],
            ["id": "single", "title": "Careful reading", "materialID": "reading-text", "items": (1...10).map {
                ["id": "s\($0)", "kind": "singleChoice", "prompt": "Choose an answer \($0).", "points": 1, "skills": ["reading.inference"],
                 "choices": options(4), "correctChoiceID": "option-1", "explanation": "Textual evidence."] as Object
            }]
        ]
        var materials: [Object] = [
            ["id": "cloze-text", "markdown": (1...10).map { "{{b\($0)}}" }.joined(separator: " ")],
            ["id": "matching-text", "markdown": "Shared matching passage."],
            ["id": "reading-text", "markdown": "Shared reading passage."]
        ]
        if band == 4 { materials.append(["id": "cartoon", "imagePath": "cartoon.png", "imageAlt": "A student at a desk."]) }
        let data: Object = ["schemaVersion": 1, "revision": 1, "id": "cet-\(band)", "title": "CET \(band) shape",
                            "materials": materials,
                            "sections": [writing] + reading + [translation], "parts": [
                                ["id": "writing", "title": "Writing", "sectionIDs": ["writing"], "minutes": 30],
                                ["id": "reading", "title": "Reading", "sectionIDs": ["bank", "matching", "single"], "minutes": 40],
                                ["id": "translation", "title": "Translation", "sectionIDs": ["translation"], "minutes": 30]
                            ]]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: data), as: UTF8.self)
        return try XCTUnwrap(EnglishPaper.read(markdown: "```paper\n" + json + "\n```", loadImage: { path in
            XCTAssertEqual(path, "cartoon.png")
            return try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/p9sAAAAASUVORK5CYII="))
        }))
    }
}
