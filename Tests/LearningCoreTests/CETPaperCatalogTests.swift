import Foundation
import XCTest
@testable import LearningCore

final class CETPaperCatalogTests: XCTestCase {
    func testDecodesCatalogFixture() throws {
        let json = """
        {
          "sessions": [
            {
              "band": "cet4",
              "year": 2024,
              "month": 12,
              "sets": [
                {
                  "id": "cet4-2024-12-1",
                  "title": "2024 年 12 月 · CET-4 · 第一套",
                  "paperPath": "四级真题/2024.12/真题PDF/cet4_2024_12_1.pdf",
                  "answerPath": "四级真题/2024.12/答案解析/cet4_2024_12_1_ans.pdf",
                  "audioPath": "四级真题/2024.12/听力音频/2024年12月英语四级听力（第一套）.mp3",
                  "paperSHA": "abc",
                  "answerSHA": "def",
                  "audioSHA": "ghi",
                  "paperBytes": 10,
                  "answerBytes": 20,
                  "audioBytes": 30
                }
              ]
            }
          ]
        }
        """
        let catalog = try JSONDecoder().decode(CETPaperCatalog.self, from: Data(json.utf8))
        XCTAssertEqual(catalog.sessions.count, 1)
        XCTAssertEqual(catalog.sessions[0].id, "cet4-2024-12")
        XCTAssertEqual(catalog.sessions[0].sets[0].id, "cet4-2024-12-1")
        XCTAssertEqual(catalog.sessions[0].sets[0].audioBytes, 30)
        XCTAssertEqual(catalog.sessions[0].sets[0].audioRepository, nil)
    }

    func testRawURLPercentEncodesChineseAndSpaces() throws {
        let catalog = CETPaperCatalog(sessions: [])
        let url = try XCTUnwrap(catalog.rawURL(for: "四级真题/2024.12/真题 PDF/cet4 1.pdf"))
        let value = url.absoluteString
        XCTAssertTrue(value.hasPrefix("https://raw.githubusercontent.com/0609x/CET46-Resources/main/"))
        XCTAssertTrue(value.contains("%E5%9B%9B%E7%BA%A7%E7%9C%9F%E9%A2%98"))
        XCTAssertTrue(value.contains("%20"))
        XCTAssertTrue(value.hasSuffix("cet4%201.pdf"))
    }

    func testBundledCatalogHasUniqueSessionAndSetIDs() throws {
        let catalog = try CETPaperCatalog.bundled()
        XCTAssertFalse(catalog.sessions.isEmpty)
        XCTAssertEqual(Set(catalog.sessions.map(\.id)).count, catalog.sessions.count)
        let sets = catalog.sessions.flatMap(\.sets)
        XCTAssertEqual(Set(sets.map(\.id)).count, sets.count)
        XCTAssertTrue(sets.contains { $0.audioPath != nil })
        XCTAssertTrue(sets.contains { $0.answerPath != nil })
    }

    func testDownloaderUsesRawFirstAndDoesNotOverwrite() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let set = makeSet()
        var requests = 0
        CETMockURLProtocol.setHandler { request in
            requests += 1
            if request.url?.host == "raw.githubusercontent.com" {
                return (CETMockURLProtocol.response(for: request.url!, status: 200), Data("%PDF-1.4 test".utf8))
            }
            return (CETMockURLProtocol.response(for: request.url!, status: 404), Data())
        }
        let downloader = CETPaperDownloader(session: mockSession())
        let first = try await downloader.download(set, to: directory)
        XCTAssertEqual(requests, 2)
        let firstPaper = try Data(contentsOf: first.paperURL)
        XCTAssertEqual(firstPaper, Data("%PDF-1.4 test".utf8))
        let firstAnswer = try XCTUnwrap(first.answerURL)
        let firstAnswerData = try Data(contentsOf: firstAnswer)
        XCTAssertEqual(firstAnswerData, Data("%PDF-1.4 test".utf8))

        let second = try await downloader.download(set, to: directory)
        XCTAssertEqual(requests, 2, "existing files must be reused")
        XCTAssertEqual(second.paperURL, first.paperURL)
    }

    func testDownloaderFallsBackToContentsAPI() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let set = makeSet()
        let payload = Data("%PDF-1.4 fallback".utf8)
        let encoded = payload.base64EncodedString()
        CETMockURLProtocol.setHandler { request in
            guard request.url?.host == "api.github.com" else {
                return (CETMockURLProtocol.response(for: request.url!, status: 404), Data())
            }
            let json = """
            {"content":"\(encoded)","encoding":"base64","sha":"abc","size":\(payload.count)}
            """
            return (CETMockURLProtocol.response(for: request.url!, status: 200), Data(json.utf8))
        }
        let downloader = CETPaperDownloader(session: mockSession())
        let result = try await downloader.download(set, to: directory)
        let paper = try Data(contentsOf: result.paperURL)
        XCTAssertEqual(paper, payload)
        let answerURL = try XCTUnwrap(result.answerURL)
        let answer = try Data(contentsOf: answerURL)
        XCTAssertEqual(answer, payload)
    }

    func testDownloaderFallsBackToMirrorWhenRawIsBlocked() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let set = makeSet()
        let payload = Data("%PDF-1.4 mirror".utf8)
        CETMockURLProtocol.setHandler { request in
            let host = request.url?.host ?? ""
            if host == "raw.githubusercontent.com" {
                return (CETMockURLProtocol.response(for: request.url!, status: 404), Data())
            }
            if host == "gh-proxy.com" {
                return (CETMockURLProtocol.response(for: request.url!, status: 200), payload)
            }
            return (CETMockURLProtocol.response(for: request.url!, status: 404), Data())
        }
        let downloader = CETPaperDownloader(session: mockSession())
        let result = try await downloader.download(set, to: directory)
        let paper = try Data(contentsOf: result.paperURL)
        XCTAssertEqual(paper, payload)
    }

    func testDownloaderReportsFailureWhenAllSourcesFail() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let set = makeSet()
        CETMockURLProtocol.setHandler { request in
            (CETMockURLProtocol.response(for: request.url!, status: 404), Data())
        }
        let downloader = CETPaperDownloader(session: mockSession())
        do {
            _ = try await downloader.download(set, to: directory)
            XCTFail("download should fail")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("下载失败"))
        }
    }

    private func makeSet() -> CETPaperCatalog.PaperSet {
        CETPaperCatalog.PaperSet(
            id: "cet4-2024-12-1",
            title: "2024 年 12 月 · CET-4 · 第一套",
            paperPath: "四级真题/2024.12/真题PDF/cet4_2024_12_1.pdf",
            answerPath: "四级真题/2024.12/答案解析/cet4_2024_12_1_ans.pdf",
            audioPath: nil,
            paperSHA: "abc",
            answerSHA: "def",
            audioSHA: nil,
            paperBytes: nil,
            answerBytes: nil,
            audioBytes: nil,
            audioRepository: nil
        )
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CETPaperCatalogTests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func mockSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CETMockURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

final class CETMockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var storedHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static func setHandler(_ handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?) {
        lock.lock()
        storedHandler = handler
        lock.unlock()
    }

    static func response(for url: URL, status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                        headerFields: ["Content-Type": "application/octet-stream"])!
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        CETMockURLProtocol.lock.lock()
        let handler = CETMockURLProtocol.storedHandler
        CETMockURLProtocol.lock.unlock()
        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
