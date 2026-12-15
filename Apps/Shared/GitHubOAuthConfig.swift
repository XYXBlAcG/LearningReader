import Foundation

/// Built-in GitHub OAuth configuration. Values come from Info.plist so the app
/// ships with one-tap login; UserDefaults overrides let developers test without
/// rebuilding.
///
/// GitHub's token endpoint always requires the OAuth client secret, so the web
/// flow needs either a small exchange service that holds the secret
/// (`GitHubOAuthExchangeURL`) or, for local development only, a secret typed
/// into `githubWebClientSecret` (never shipped in the repository).
enum GitHubOAuthConfig {
    static var clientID: String { value(plistKey: "GitHubOAuthClientID", overrideKey: "githubWebClientID") }
    static var redirectURI: String { value(plistKey: "GitHubOAuthRedirect", overrideKey: "githubWebRedirect") }
    static var exchangeURL: String { value(plistKey: "GitHubOAuthExchangeURL", overrideKey: "githubWebExchangeURL") }
    static var devSecret: String {
        UserDefaults.standard.string(forKey: "githubWebClientSecret")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// A built-in Client ID alone enables one-tap device-flow login.
    static var hasBuiltInClient: Bool { !clientID.isEmpty }
    /// The web flow additionally needs the https callback page and a secret source.
    static var webConfigured: Bool {
        hasBuiltInClient && !redirectURI.isEmpty && (!exchangeURL.isEmpty || !devSecret.isEmpty)
    }

    private static func value(plistKey: String, overrideKey: String) -> String {
        let override = UserDefaults.standard.string(forKey: overrideKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !override.isEmpty { return override }
        let bundled = (Bundle.main.object(forInfoDictionaryKey: plistKey) as? String) ?? ""
        return bundled.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
