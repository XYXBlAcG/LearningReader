import Foundation
import XCTest
@testable import LearningReader

final class BetaPrivacyTests: XCTestCase {
    func testConsentRequiresCurrentRevisionAndPersistsOnThisDevice() throws {
        let name = "Zhixu.BetaPrivacyTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertFalse(BetaConsent.isAccepted(in: defaults))
        defaults.set("old-revision", forKey: BetaConsent.storageKey)
        XCTAssertFalse(BetaConsent.isAccepted(in: defaults))
        defaults.set(BetaConsent.revision, forKey: BetaConsent.storageKey)
        XCTAssertTrue(BetaConsent.isAccepted(in: defaults))
    }
}
