import XCTest
@testable import LearningCore

final class CETPaperParserTests: XCTestCase {
    private let root = URL(fileURLWithPath: "/tmp/cet-test")

    func testParse2024RealPaper() throws {
        try parse(name: "2024.12 第一套",
                  paper: "cet4_2024_12_1.pdf",
                  answer: "2024年12月四级真题原卷及答案（第1套）.pdf",
                  year: 2024, month: 12, set: "第一套")
    }

    func testParse2021RealPaper() throws {
        try parse(name: "2021.06 第一套",
                  paper: "sample_cet4_2021_06_1.pdf",
                  answer: "sample_cet4_2021_06_1_ans.pdf",
                  year: 2021, month: 6, set: "第一套")
    }

    func testParse2022RealPaper() throws {
        try parse(name: "2022.12 第一套",
                  paper: "sample_cet4_2022_12_1.pdf",
                  answer: "sample_cet4_2022_12_1_ans.pdf",
                  year: 2022, month: 12, set: "第一套")
    }

    func testParse2025RealPaper() throws {
        try parse(name: "2025.12 第一套",
                  paper: "sample_cet4_2025_12_1.pdf",
                  answer: "sample_cet4_2025_12_1_ans.pdf",
                  year: 2025, month: 12, set: "第一套")
    }

    func testParse2014LegacyPaper() throws {
        try parse(name: "2014.06 四级（旧题型）",
                  paper: "legacy/2014.06_cet4_paper.pdf",
                  answer: "legacy/2014.06_cet4_answer.pdf",
                  year: 2014, month: 6, set: "第一套", sections: 8)
    }

    func testParse2013LegacyPaper() throws {
        try parse(name: "2013.06 六级（旧题型）",
                  paper: "legacy/2013.06_cet6_paper.pdf",
                  answer: "legacy/2013.06_cet6_answer.pdf",
                  year: 2013, month: 6, set: "第一套", band: .cet6, sections: 8)
    }

    private func parse(name: String, paper: String, answer: String,
                       year: Int, month: Int, set: String,
                       band: EnglishPaper.Exam.Band = .cet4, sections: Int = 9) throws {
        let paperURL = root.appendingPathComponent(paper)
        let answerURL = root.appendingPathComponent(answer)
        try XCTSkipUnless(FileManager.default.fileExists(atPath: paperURL.path),
                          "缺少本地真题样本 \(paper)")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: answerURL.path),
                          "缺少本地答案样本 \(answer)")
        let input = CETPaperParser.Input(
            paperPDF: paperURL, answerPDF: answerURL,
            band: band, year: year, month: month, set: set,
            id: "cet-\(year)-\(month)-1"
        )
        do {
            let output = try CETPaperParser.parse(input)
            print("=== \(name) ===")
            print("questions:", output.paper.questions.count,
                  "sections:", output.paper.sections.count,
                  "answers:", output.answerCount)
            print("warnings:", output.warnings)
            for material in output.paper.materials ?? [] {
                print("  material \(material.id): \(material.markdown?.count ?? 0) chars")
                if material.id == "reading-b-material" {
                    print("    head:", material.markdown?.prefix(120) ?? "")
                    print("    tail:", material.markdown?.suffix(400) ?? "")
                }
            }
            for section in output.paper.sections {
                print("  \(section.id): \(section.items.count) items, material=\(section.materialID ?? "-")")
                print("    items:", section.items.map(\.id).joined(separator: ","))
                if let choices = section.choices {
                    print("    choices:", choices.map(\.label).joined(separator: ","))
                }
            }
            XCTAssertEqual(output.paper.questions.count, 57, "\(name) 题目对象数（55 客观题 + 写作 + 翻译）")
            XCTAssertEqual(output.answerCount, 55, "\(name) 答案数")
            XCTAssertEqual(output.paper.sections.count, sections, "\(name) 题组数")
            XCTAssertEqual(output.paper.parts?.count, 4, "\(name) 部分数")
            for question in output.paper.questions {
                if question.item.kind == .singleChoice || question.item.kind == .bankChoice {
                    XCTAssertNotNil(question.item.correctChoiceID, "\(name) \(question.id) 缺少答案")
                }
            }
        } catch {
            XCTFail("\(name) 解析失败：\(error.localizedDescription)")
        }
    }
}
