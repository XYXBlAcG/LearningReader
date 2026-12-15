import XCTest
@testable import AICore

final class StudyRecordTests:XCTestCase {
    func testAutomaticSavingDefaultsOnForExistingSettings() throws {
        var object=try JSONSerialization.jsonObject(with:JSONEncoder().encode(AISettings())) as! [String:Any]
        object.removeValue(forKey:"autoSaveExplanations")
        let settings=try JSONDecoder().decode(AISettings.self,from:JSONSerialization.data(withJSONObject:object))
        XCTAssertTrue(settings.autoSaveExplanations)
    }
    func testSocraticDefaultsOffAndStageRoundTrip() throws {
        var object=try JSONSerialization.jsonObject(with:JSONEncoder().encode(AISettings())) as! [String:Any]
        object.removeValue(forKey:"socraticExplanations")
        let settings=try JSONDecoder().decode(AISettings.self,from:JSONSerialization.data(withJSONObject:object))
        XCTAssertFalse(settings.socraticExplanations)
        let version=StudyVersion(input:[],model:"m",service:"s",stage:.hint)
        let restored=try JSONDecoder().decode(StudyVersion.self,from:JSONEncoder().encode(version))
        XCTAssertEqual(restored.stage?.rawValue,"hint")
        XCTAssertTrue(AIPrompts.system(settings:AISettings(),image:false,socratic:true).contains("苏格拉底"))
    }
    func testOldVersionWithoutHintLevelStillDecodes() throws {
        let json = """
        {"id":"33333333-3333-3333-3333-333333333333","date":0,"input":[],"answer":"旧回答","status":"complete","model":"m","service":"s"}
        """
        let version = try JSONDecoder().decode(StudyVersion.self, from: Data(json.utf8))
        XCTAssertEqual(version.answer, "旧回答")
        XCTAssertNil(version.hintLevel)
        XCTAssertNil(version.stage)
    }
    func testArchiveRoundTripKeepsQuestionContextVersionsAndNoCredential() throws {
        let material=AIMaterial(title:"文件",text:"选区",document:"全文",question:"完整题干")
        let record=StudyRecord(material:material,initial:try material.message(),system:"教学规范",action:.explain)
        let data=try JSONEncoder().encode(record)
        let restored=try JSONDecoder().decode(StudyRecord.self,from:data)
        XCTAssertEqual(restored.question,"完整题干")
        XCTAssertTrue(restored.initial.text.contains("全文"))
        XCTAssertFalse(String(decoding:data,as:UTF8.self).contains("apiKey"))
        XCTAssertFalse(record.hasAnswer)
    }
}
extension StudyRecordTests {
    func testStructuredQuotePreservesFullMathInChatAndKeepsFileTextInTheRequest() throws {
        let quote = String(repeating: "推导", count: 120) + #" $\frac{1}{2}$"#
        let presentation = AIMessage.Presentation(quote: quote, attachments: ["course.md"])
        let chapter = AIMessage.Chapter(source: .init(courseID: "course", kind: "note", path: "chapter.md"), title: "本章")
        let material = AIMaterial(title: "跟进", text: "这一项怎么变形？", document: "附件原始正文",
                                  presentation: presentation, chapter: chapter)
        let message = try material.message()
        let decoded = try JSONDecoder().decode(AIMessage.self, from: JSONEncoder().encode(message))
        let visible = decoded.displayMarkdown()
        XCTAssertTrue(visible.contains(quote))
        XCTAssertTrue(visible.contains("course.md"))
        XCTAssertFalse(visible.contains("附件原始正文"))
        XCTAssertTrue(decoded.text.contains("附件原始正文"))
        XCTAssertEqual(decoded.requestDocument, "附件原始正文")
        XCTAssertEqual(decoded.chapter, chapter)
        XCTAssertNil(try material.message(includeDocument: false).chapter)
        let plain = AIMessage(role: .user, text: #"示例 {"讲解重点":"foo"}"#)
        XCTAssertEqual(plain.displayMarkdown(), plain.text)
    }

    func testChatKeepsStableTurnIdentitiesAndDisplaysOnlyTheVisibleUserText() {
        let first = AIChatTurn.thread(question: "最初的问题", input: [], answer: "回答一")
        let second = AIChatTurn.thread(question: "最初的问题", input: [
            .init(role: .assistant, text: "回答一"),
            .init(role: .user, text: "{file payload}", visibleText: "我的追问")
        ], answer: "回答二")
        XCTAssertEqual(Array(second.prefix(2)), first)
        XCTAssertEqual(second.map(\.role), [.user, .assistant, .user, .assistant])
        XCTAssertEqual(second[2].text, "我的追问")
    }
}
