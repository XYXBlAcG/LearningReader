import XCTest
@testable import LearningCore

final class GitHubOAuthTests: XCTestCase {
    func testPKCEMatchesRFC7636Vector() {
        let pkce = GitHubOAuth.PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        XCTAssertEqual(pkce.challenge, "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        XCTAssertEqual(GitHubOAuth.PKCE.randomVerifier().count, 43)
    }

    func testAuthorizationURLContainsPKCEAndScope() throws {
        let pkce = GitHubOAuth.PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        let url = try GitHubOAuth().authorizationURL(
            clientID: "Iv1.abc123",
            redirectURI: "https://xyxblacg.github.io/zhixu-oauth/callback.html",
            state: "state-fixture",
            pkce: pkce
        )
        let items = Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["client_id"], "Iv1.abc123")
        XCTAssertEqual(items["state"], "state-fixture")
        XCTAssertEqual(items["code_challenge"], pkce.challenge)
        XCTAssertEqual(items["code_challenge_method"], "S256")
        XCTAssertEqual(items["redirect_uri"], "https://xyxblacg.github.io/zhixu-oauth/callback.html")
    }

    func testAuthorizationURLRejectsInsecureRedirect() {
        XCTAssertThrowsError(try GitHubOAuth().authorizationURL(
            clientID: "Iv1.abc123",
            redirectURI: "zhixu://github-oauth",
            state: "s",
            pkce: GitHubOAuth.PKCE()
        ))
    }

    func testCallbackExtractsCodeAndRejectsWrongState() throws {
        let oauth = GitHubOAuth()
        let url = URL(string: "zhixu://github-oauth?code=abc123&state=state-fixture")!
        XCTAssertEqual(try oauth.callbackCode(from: url, expectedState: "state-fixture"), "abc123")
        XCTAssertThrowsError(try oauth.callbackCode(from: url, expectedState: "other"))
    }

    func testCallbackMapsAccessDenied() {
        let url = URL(string: "zhixu://github-oauth?error=access_denied&state=s")!
        XCTAssertThrowsError(try GitHubOAuth().callbackCode(from: url, expectedState: "s")) { error in
            guard case AuthorizationError.declined = error else { return XCTFail("unexpected \(error)") }
        }
    }

    func testExchangeSendsVerifierAndParsesToken() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OAuthFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        OAuthFixtureProtocol.response = { request in
            XCTAssertEqual(request.url?.path, "/login/oauth/access_token")
            let body = try! JSONDecoder().decode([String: String].self, from: Self.bodyData(request)!)
            XCTAssertEqual(body["code"], "abc123")
            XCTAssertEqual(body["code_verifier"], "verifier-fixture")
            XCTAssertEqual(body["redirect_uri"], "https://example.test/callback")
            XCTAssertEqual(body["client_secret"], "secret-fixture")
            return (200, Data(#"{"access_token":"gho_fixture","token_type":"bearer","scope":"repo"}"#.utf8))
        }
        let credential = try await GitHubOAuth(session: session).exchange(
            code: "abc123", clientID: "Iv1.abc123", redirectURI: "https://example.test/callback",
            verifier: "verifier-fixture", clientSecret: "secret-fixture"
        )
        XCTAssertEqual(credential.accessToken, "gho_fixture")
        XCTAssertNil(credential.refreshToken)
    }

    func testExchangeThroughServiceKeepsSecretOffDevice() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OAuthFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        OAuthFixtureProtocol.response = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.zhixu.test/github/token")
            let body = try! JSONDecoder().decode([String: String].self, from: Self.bodyData(request)!)
            XCTAssertNil(body["client_secret"])
            XCTAssertEqual(body["code"], "abc123")
            XCTAssertEqual(body["code_verifier"], "verifier-fixture")
            return (200, Data(#"{"access_token":"gho_service","token_type":"bearer"}"#.utf8))
        }
        let credential = try await GitHubOAuth(session: session).exchange(
            code: "abc123", clientID: "Iv1.abc123", redirectURI: "https://example.test/callback",
            verifier: "verifier-fixture", serviceURL: URL(string: "https://api.zhixu.test/github/token")
        )
        XCTAssertEqual(credential.accessToken, "gho_service")
    }

    func testExchangeRequiresSecretOrService() async {
        let oauth = GitHubOAuth(session: URLSession(configuration: .ephemeral))
        do {
            _ = try await oauth.exchange(
                code: "abc123", clientID: "Iv1.abc123", redirectURI: "https://example.test/callback", verifier: "v"
            )
            XCTFail("exchange should refuse without a secret source")
        } catch AuthorizationError.oauth(let message) {
            XCTAssertTrue(message.contains("Client Secret"))
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testExchangeSurfacesGitHubError() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OAuthFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        OAuthFixtureProtocol.response = { _ in
            (200, Data(#"{"error":"bad_verification_code","error_description":"The code passed is incorrect or expired."}"#.utf8))
        }
        do {
            _ = try await GitHubOAuth(session: session).exchange(
                code: "stale", clientID: "Iv1.abc123", redirectURI: "https://example.test/callback", verifier: "v",
                clientSecret: "secret-fixture"
            )
            XCTFail("exchange should fail")
        } catch AuthorizationError.oauth(let message) {
            XCTAssertTrue(message.contains("incorrect or expired"))
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    private static func bodyData(_ request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let size = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: size)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

private final class OAuthFixtureProtocol: URLProtocol {
    static var response: ((URLRequest) -> (Int, Data))!
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (status, data) = Self.response(request)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { }
}
