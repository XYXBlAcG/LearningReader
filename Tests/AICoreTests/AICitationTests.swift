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
        XCTAssertTrue(AICitationBuilder.instruction(sources).contains("[S2] 定义"))
        XCTAssertEqual(AICitationBuilder.cited(in:"定义 [S2]，再引用 [S2]，伪造 [S9]。",sources).map(\.id),["S2"])
        XCTAssertTrue(AICitationBuilder.sources(for:AIMaterial(title:"选段",text:"选段")).isEmpty)
    }
}
