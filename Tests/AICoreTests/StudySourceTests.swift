import XCTest
@testable import AICore

final class StudySourceTests: XCTestCase {
    func testOldPayloadWithoutCourseKeyStillDecodes() throws {
        let data = Data(#"{"courseID":"local","kind":"note","path":"a.md","anchor":"h","fingerprint":"f"}"#.utf8)
        let source = try JSONDecoder().decode(StudySource.self, from: data)
        XCTAssertEqual(source.courseID, "local")
        XCTAssertEqual(source.courseKey, "")
    }

    func testCourseKeyRoundTrips() throws {
        let source = StudySource(courseID: "local", kind: "note", path: "a.md", anchor: "h", fingerprint: "f", courseKey: "github:1:main:")
        let restored = try JSONDecoder().decode(StudySource.self, from: JSONEncoder().encode(source))
        XCTAssertEqual(restored, source)
        XCTAssertEqual(restored.courseKey, "github:1:main:")
    }
}
