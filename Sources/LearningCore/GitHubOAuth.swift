import CryptoKit
import Foundation

/// GitHub OAuth web flow with PKCE, so login can happen inside the app.
public struct GitHubOAuth: Sendable {
    public struct PKCE: Sendable {
        public let verifier: String
        public let challenge: String

        public init(verifier: String = PKCE.randomVerifier()) {
            self.verifier = verifier
            self.challenge = PKCE.challenge(for: verifier)
        }

        public static func randomVerifier() -> String {
            var generator = SystemRandomNumberGenerator()
            let bytes = (0..<32).map { _ in UInt8.random(in: 0...255, using: &generator) }
            return Data(bytes).base64URLEncodedString()
        }

        public static func challenge(for verifier: String) -> String {
            Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
        }
    }

    public static let authorizeURL = URL(string: "https://github.com/login/oauth/authorize")!
    public static let tokenURL = URL(string: "https://github.com/login/oauth/access_token")!

    private let session: URLSession

    public init(session: URLSession? = nil) {
        self.session = session ?? NetworkSession.make()
    }

    public func authorizationURL(clientID: String, redirectURI: String, state: String, pkce: PKCE, scope: String = "repo read:user") throws -> URL {
        guard clientID.range(of: "^[A-Za-z0-9._-]{6,128}$", options: .regularExpression) != nil,
              let redirect = URL(string: redirectURI), redirect.scheme == "https" else {
            throw AuthorizationError.invalidClient
        }
        var components = URLComponents(url: Self.authorizeURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "scope", value: scope),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        guard let url = components.url else { throw AuthorizationError.invalidResponse }
        return url
    }

    /// Extracts `code` from the bounce redirect, verifying `state`.
    public func callbackCode(from url: URL, expectedState: String) throws -> String {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems else { throw AuthorizationError.invalidResponse }
        let values = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        if let error = values["error"], !error.isEmpty {
            if error == "access_denied" { throw AuthorizationError.declined }
            throw AuthorizationError.oauth(values["error_description"]?.isEmpty == false ? values["error_description"]! : error)
        }
        guard values["state"] == expectedState else { throw AuthorizationError.invalidResponse }
        guard let code = values["code"], !code.isEmpty else { throw AuthorizationError.invalidResponse }
        return code
    }

    /// Exchanges the callback code for a token.
    /// GitHub requires the client secret on this endpoint (PKCE alone is not enough),
    /// so production apps should point `serviceURL` at a small server that holds the secret.
    public func exchange(code: String, clientID: String, redirectURI: String, verifier: String,
                         clientSecret: String? = nil, serviceURL: URL? = nil) async throws -> GitHubCredential {
        guard serviceURL != nil || clientSecret != nil else {
            throw AuthorizationError.oauth("缺少 GitHub OAuth 兑换服务或 Client Secret，网页登录无法完成")
        }
        let endpoint = serviceURL ?? Self.tokenURL
        var payload = [
            "client_id": clientID,
            "code": code,
            "redirect_uri": redirectURI,
            "code_verifier": verifier,
        ]
        if let clientSecret { payload["client_secret"] = clientSecret }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 30
        request.httpBody = try JSONEncoder().encode(payload)
        let (data, response) = try await session.data(for: request)
        try NetworkSession.validate(response)
        let token = try JSONDecoder().decode(Response.self, from: data)
        if let error = token.error, !error.isEmpty {
            throw AuthorizationError.oauth(token.error_description ?? error)
        }
        guard let accessToken = token.access_token, !accessToken.isEmpty else { throw AuthorizationError.invalidResponse }
        return GitHubCredential(
            accessToken: accessToken,
            refreshToken: token.refresh_token,
            expiresAt: token.expires_in.map { Date().addingTimeInterval(TimeInterval($0)) },
            clientID: clientID
        )
    }

    private struct Response: Decodable {
        let access_token: String?
        let refresh_token: String?
        let expires_in: Int?
        let error: String?
        let error_description: String?
    }
}

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
