import XCTest
@testable import AICore

final class AICitationTests:XCTestCase {
    func testMarkdownHeadingsBecomeStableSourceIDsAndInvalidCitationsAreDropped() {
        let source=StudySource(courseID:"c",kind:"note",path:"lesson.md",anchor:"sel")
        let material=AIMaterial(title:"课程",text:"选段",document:"# 标题\n正文\n## 定义\n内容\n## 例子\n内容",source:source)
        let sources=AICitationBuilder.sources(for:material)
        XCTAssertEqual(sources.map(\.id),["S1","S2","S3"])
        XCTAssertEqual(sources.map(\.title),["标题","定义","例子"])
        XCTAssertEqual(sources.map(\.path),["lesson.md","lesson.md","lesson.md"])
        XCTAssertEqual(sources.map(\.anchor),["标题","定义","例子"])
        XCTAssertEqual(sources.map(\.courseID),["c","c","c"])
        XCTAssertEqual(sources.map(\.kind),["note","note","note"])
        XCTAssertEqual(sources.map(\.snippet),["正文","内容","内容"])
        XCTAssertTrue(AICitationBuilder.instruction(sources).contains("[S2] 定义"))
        XCTAssertEqual(AICitationBuilder.cited(in:"定义 [S2]，再引用 [S2]，伪造 [S9]。",sources).map(\.id),["S2"])
        XCTAssertTrue(AICitationBuilder.sources(for:AIMaterial(title:"选段",text:"选段")).isEmpty)
    }

    func testDuplicateHeadingsKeepReaderCompatibleAnchors() {
        let material=AIMaterial(title:"课程",text:"选段",document:"# 定义\n甲\n## 定义\n乙")
        let sources=AICitationBuilder.sources(for:material)
        XCTAssertEqual(sources.map(\.anchor),["定义","定义-2"])
        XCTAssertEqual(sources.map(\.snippet),["甲","乙"])
    }

    func testHeadingsInsideFencedCodeAndQuotesMatchReaderOutline() {
        let document = "# 真标题\n正文\n```md\n# 假标题\n```\n> ## 引用小节\n引用内容"
        let sources = AICitationBuilder.sources(for: AIMaterial(title: "课程", text: "选段", document: document))
        XCTAssertEqual(sources.map(\.title), ["真标题", "引用小节"])
        XCTAssertEqual(sources.map(\.anchor), ["真标题", "引用小节"])
        XCTAssertEqual(sources[0].snippet, "正文")
    }

    func testOldCitationSourceStillDecodesWithoutCourseFields() throws {
        let data=try XCTUnwrap(#"{"id":"S1","title":"旧来源","path":"a.md","anchor":"sel"}"#.data(using:.utf8))
        let source=try JSONDecoder().decode(AICitationSource.self,from:data)
        XCTAssertEqual(source.title,"旧来源")
        XCTAssertNil(source.courseID)
        XCTAssertNil(source.snippet)
        XCTAssertFalse(source.canOpen)
    }

    func testBuiltCitationsCanOpenTheCourseDocument() {
        let source=StudySource(courseID:"c",kind:"note",path:"lesson.md",anchor:"sel")
        let material=AIMaterial(title:"课程",text:"选段",document:"# 标题\n正文",source:source)
        let citation=AICitationBuilder.sources(for:material).first
        XCTAssertEqual(citation?.courseID,"c")
        XCTAssertEqual(citation?.kind,"note")
        XCTAssertTrue(citation?.canOpen == true)
    }
}
