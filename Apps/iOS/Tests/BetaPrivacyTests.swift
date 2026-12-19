import Foundation
import XCTest
import LearningCore
@testable import LearningReader

final class BetaPrivacyTests: XCTestCase {
    func testConsentRequiresCurrentRevisionAndPersistsOnThisDevice() throws {
        let name = "Zhixu.BetaPrivacyTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertFalse(BetaConsent.isAccepted(in: defaults))
        XCTAssertFalse(BetaConsent.hasPreviousAcceptance(in: defaults))
        defaults.set("old-revision", forKey: BetaConsent.storageKey)
        XCTAssertFalse(BetaConsent.isAccepted(in: defaults))
        XCTAssertTrue(BetaConsent.hasPreviousAcceptance(in: defaults))
        defaults.set(BetaConsent.revision, forKey: BetaConsent.storageKey)
        XCTAssertTrue(BetaConsent.isAccepted(in: defaults))
        XCTAssertFalse(BetaConsent.hasPreviousAcceptance(in: defaults))
    }

    func testSharedPolicyDocumentsCoverBothKindsWithConsentRevision() {
        XCTAssertEqual(BetaConsent.revision, LegalDocuments.revision)
        XCTAssertEqual(LegalDocumentKind.allCases, [.terms, .privacy])
        for kind in LegalDocumentKind.allCases {
            let document = LegalDocuments.document(kind)
            XCTAssertEqual(document.kind, kind)
            XCTAssertFalse(document.title.isEmpty)
            XCTAssertFalse(document.subtitle.isEmpty)
            XCTAssertFalse(document.sections.isEmpty)
            XCTAssertEqual(document.effectiveDate, LegalDocuments.effectiveDate)
            XCTAssertEqual(Set(document.sections.map(\.id)).count, document.sections.count)
            XCTAssertTrue(document.sections.contains { !$0.paragraphs.isEmpty || !$0.bullets.isEmpty })
        }
        XCTAssertEqual(LegalDocuments.document(.privacy).sections.count, 9)
        XCTAssertEqual(LegalDocuments.document(.terms).sections.count, 5)
    }

    func testPrivacyGuideDescribesLocalFirstFlowsAndAIRequests() {
        XCTAssertFalse(PrivacyGuide.promises.isEmpty)
        XCTAssertEqual(PrivacyGuide.flows.count, 5)
        XCTAssertEqual(PrivacyGuide.flows.first?.tag, "始终")
        XCTAssertEqual(PrivacyGuide.flows.dropFirst().map(\.tag), ["按需", "主动开启", "主动开启", "主动开启"])
        XCTAssertEqual(PrivacyGuide.aiRequestItems.count, 3)
        XCTAssertFalse(PrivacyGuide.aiRequestNote.isEmpty)
        XCTAssertEqual(Set(PrivacyGuide.flows.map(\.id)).count, PrivacyGuide.flows.count)
        XCTAssertEqual(Set(PrivacyGuide.promises.map(\.id)).count, PrivacyGuide.promises.count)
        XCTAssertTrue(PrivacyGuide.promises.allSatisfy { !$0.detail.isEmpty && !$0.symbol.isEmpty })
    }
}
