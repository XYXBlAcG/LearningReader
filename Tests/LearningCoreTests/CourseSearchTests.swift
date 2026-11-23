import XCTest
@testable import LearningCore

final class CourseSearchTests: XCTestCase {
    func testRanksConceptAndAnchorsAboveIncidentalMentions() throws {
        let data = Data(#"{"sections":[{"kind":"note","path":"plan.md","heading":"备考规划","text":"今天阅读一致连续，明天复习"},{"kind":"exercise","path":"practice.md","heading":"一致连续练习","text":"判断一致连续"},{"kind":"note","path":"lesson.md","heading":"2. 一致连续","anchor":"definition","text":"一致连续的定义"},{"kind":"note","path":"lesson.md","heading":"例题","text":"用一致连续求解"}]}"#.utf8)
        let index = try CourseSearchIndex(data: data)
        XCTAssertEqual(index.results(for: "一致连续").map(\.path), ["lesson.md", "practice.md", "plan.md"])
        XCTAssertEqual(index.results(for: "一致连续").first?.anchor, "definition")
        XCTAssertEqual(index.results(for: "一致连续", excluding: { $0.path == "lesson.md" }).first?.path, "practice.md")
    }

    func testMathLearningIndexWhenAvailable() throws {
        guard let path = ProcessInfo.processInfo.environment["COURSE_SEARCH_FIXTURE"] else {
            throw XCTSkip("Set COURSE_SEARCH_FIXTURE to a course search index")
        }
        let index = try CourseSearchIndex(data: Data(contentsOf: URL(fileURLWithPath: path)))
        let queries = ["一致连续", "洛必达 前置条件", "积分", "分部积分"]
        for query in queries {
            let hits = index.results(for: query, limit: 3)
            XCTAssertFalse(hits.isEmpty, query)
            let term = String(query.split(separator: " ")[0])
            XCTAssertTrue(hits.contains { $0.title.contains(term) || $0.documentLabel?.contains(term) == true || $0.path.contains(term) }, query)
            print("\(query): \(hits.map(\.title))")
        }
    }

    func testFindsSeparatedKeywordsAndMathAliases() throws {
        let data = Data(#"{"sections":[{"kind":"note","path":"limits.md","heading":"洛必达法则","text":"五条前置条件。令 x \\to \\infty。"},{"kind":"note","path":"review.md","heading":"复习前置条件","text":"包含定积分与求导"}]}"#.utf8)
        let index = try CourseSearchIndex(data: data)
        XCTAssertEqual(index.results(for: "洛必达 前置条件").map(\.path), ["limits.md"])
        XCTAssertEqual(index.results(for: "洛必达 ∞").map(\.path), ["limits.md"])
        XCTAssertTrue(index.results(for: "洛必达 不存在的词").isEmpty)
    }
}
