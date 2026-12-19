import Foundation
import LearningCore

enum BetaConsent {
    static let revision = LegalDocuments.revision
    static let storageKey = "zhixu.betaConsentRevision"

    static func isAccepted(in defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: storageKey) == revision
    }

    static func hasPreviousAcceptance(in defaults: UserDefaults = .standard) -> Bool {
        guard let stored = defaults.string(forKey: storageKey) else { return false }
        return !stored.isEmpty && stored != revision
    }

    static func requireAcceptance() throws {
        guard isAccepted() else { throw AcceptanceRequired() }
    }

    private struct AcceptanceRequired: LocalizedError {
        var errorDescription: String? { "请先在知序中阅读并接受测试服务条款和隐私政策。" }
    }
}
