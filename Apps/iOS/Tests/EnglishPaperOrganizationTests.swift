import XCTest
import LearningCore
import AICore
import PracticeCore
@testable import LearningReader

@MainActor
final class EnglishPaperOrganizationTests: XCTestCase {
    func testOrganizationsExplainTheirRelationship() {
        XCTAssertTrue(EnglishPaperOrganization.allCases.allSatisfy { !$0.title.isEmpty && !$0.instruction.isEmpty })
        XCTAssertNotEqual(EnglishPaperOrganization.independent.title, EnglishPaperOrganization.sharedReading.title)
    }

    func testSharedReadingRequiresOneMaterialForAllSections() throws {
        let shared = try paperJSON(materials: [["id": "m", "markdown": "A shared passage."]],
                                   sections: [section(materialID: "m"), section(id: "s2", materialID: "m")])
        XCTAssertNoThrow(try EnglishPaperRepair.validate(markdown(shared), mode: .practice,
                                                         counts: ["singleChoice": 2], organization: .sharedReading))
        let split = try paperJSON(materials: [["id": "m", "markdown": "A shared passage."]],
                                  sections: [section(materialID: "m"), section(id: "s2", materialID: nil)])
        XCTAssertThrowsError(try EnglishPaperRepair.validate(markdown(split), mode: .practice,
                                                             counts: ["singleChoice": 2], organization: .sharedReading))
        XCTAssertNoThrow(try EnglishPaperRepair.validate(markdown(split), mode: .practice,
                                                         counts: ["singleChoice": 2], organization: .byKind))
    }

    private func section(id: String = "s", materialID: String?) -> [String: Any] {
        var value: [String: Any] = [
            "id": id, "title": "Section",
            "items": [[
                "id": "q-\(id)", "kind": "singleChoice", "prompt": "Question \(id)", "points": 1,
                "skills": ["reading"], "explanation": "Because the passage says so.",
                "choices": [["id": "a", "label": "A", "text": "Yes"], ["id": "b", "label": "B", "text": "No"]],
                "correctChoiceID": "a"
            ]]
        ]
        if let materialID { value["materialID"] = materialID }
        return value
    }

    private func paperJSON(materials: [[String: Any]], sections: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "schemaVersion": 1, "id": "ai-test", "revision": 1, "title": "Test", "mode": "practice",
            "materials": materials, "sections": sections
        ])
    }

    private func markdown(_ data: Data) throws -> String {
        let paper = try JSONDecoder().decode(EnglishPaper.self, from: data)
        return try EnglishPaperGeneration.document(paper)
    }
}
