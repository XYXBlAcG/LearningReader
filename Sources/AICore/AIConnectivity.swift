import Foundation

public enum AIConnectivity {
    public static func permitsResume(_ error: Error) -> Bool {
        if (error as? AIError) == .streamDisconnected { return true }
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .networkConnectionLost, .notConnectedToInternet, .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
            return true
        default:
            return false
        }
    }
}
