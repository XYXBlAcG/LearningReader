import Foundation
import XCTest
@testable import LearningCore

final class CETPrivateCatalogTests: XCTestCase {
    func testDecodesConvertedCatalog() throws {
        let catalog = try JSONDecoder().decode(CETConvertedCatalog.self,
                                               from: Data(Self.catalogJSON.utf8))
        XCTAssertEqual(catalog.papers.count, 2)
        XCTAssertEqual(catalog.papers[0].id, "cet4-2024-12-1")
        XCTAssertEqual(catalog.papers[0].band, .cet4)
        XCTAssertTrue(catalog.papers[0].hasAudioContent)
        XCTAssertEqual(catalog.papers[0].notes.count, 1)
        XCTAssertEqual(catalog.sessions.count, 1)
        XCTAssertEqual(catalog.sessions[0].papers.count, 2)
        XCTAssertEqual(catalog.sessions[0].title, "2024 年 12 月 · CET-4")
    }

    func testSessionsSortNewestFirstAndGroupBands() throws {
        let catalog = try JSONDecoder().decode(CETConvertedCatalog.self,
                                               from: Data(Self.catalogJSON.utf8))
        let sessions = CETConvertedCatalog(
            papers: [
                Self.paper(id: "cet6-2019-06-1", band: .cet6, year: 2019, month: 6),
                Self.paper(id: "cet4-2024-12-1", band: .cet4, year: 2024, month: 12),
                Self.paper(id: "cet4-2023-06-1", band: .cet4, year: 2023, month: 6),
            ]
        ).sessions
        XCTAssertEqual(sessions.map(\.id), ["cet4-2024-12", "cet4-2023-06", "cet6-2019-06"])
        XCTAssertEqual(catalog.sessions[0].papers.map(\.set), ["第一套", "第二套"])
    }

    func testRepositoryValidation() throws {
        let repository = try XCTUnwrap(CETPrivateRepository(slug: "XYXBlAcG/cet46-zhixu",
                                                            branch: "main"))
        XCTAssertEqual(repository.slug, "XYXBlAcG/cet46-zhixu")
        XCTAssertNil(CETPrivateRepository(slug: "no-slash", branch: "main"))
        XCTAssertNil(CETPrivateRepository(slug: "owner/", branch: "main"))
        XCTAssertNil(CETPrivateRepository(slug: "owner/repo/extra", branch: "main"))
        XCTAssertNil(CETPrivateRepository(slug: "owner/re po", branch: "main"))
        XCTAssertNil(CETPrivateRepository(slug: "owner/repo", branch: " "))
        XCTAssertNil(CETPrivateRepository(slug: "owner/repo", branch: "../main"))
        XCTAssertNotNil(CETPrivateRepository(slug: "owner/repo", branch: "release/2026"))
    }

    func testResolvesAudioRepositoryFromSlugAndURL() throws {
        var paper = Self.paper(id: "cet4-2024-12-1", band: .cet4, year: 2024, month: 12)
        XCTAssertEqual(paper.resolvedAudioRepository, CETPaperCatalog.primaryRepository)

        paper.audioRepository = "DieDiDi/CET4-6-past-exam-paper"
        XCTAssertEqual(paper.resolvedAudioRepository, "DieDiDi/CET4-6-past-exam-paper")

        paper.audioRepositoryResolved = "https://github.com/0609x/CET46-Resources"
        XCTAssertEqual(paper.resolvedAudioRepository, "0609x/CET46-Resources")

        paper.audioRepositoryResolved = "https://github.com/DieDiDi/CET4-6-past-exam-paper.git"
        XCTAssertEqual(paper.resolvedAudioRepository, "DieDiDi/CET4-6-past-exam-paper")
    }

    func testAudioBranchParticipatesInIdentity() throws {
        var paper = Self.paper(id: "cet4-2022-09-1", band: .cet4, year: 2022, month: 9)
        paper.hasAudio = true
        paper.audioPath = "public/library/cet4/2022_09_1/listening.mp3"
        paper.audioRepository = "whoamiARC/cettong1.0"

        XCTAssertEqual(paper.resolvedAudioBranch, "main")
        XCTAssertEqual(paper.audioIdentity,
                       "whoamiARC/cettong1.0#public/library/cet4/2022_09_1/listening.mp3")

        paper.audioBranch = "master"
        XCTAssertEqual(paper.resolvedAudioBranch, "master")
        XCTAssertEqual(paper.audioIdentity,
                       "whoamiARC/cettong1.0@master#public/library/cet4/2022_09_1/listening.mp3")
    }

    func testAssetRawURLCarriesBranch() throws {
        XCTAssertEqual(
            CETPaperCatalog.rawURL(for: "audio/listening.mp3",
                                   repository: "owner/repo",
                                   branch: "master")?.absoluteString,
            "https://raw.githubusercontent.com/owner/repo/master/audio/listening.mp3"
        )
    }

    func testPaperPathValidationRejectsTraversal() throws {
        XCTAssertEqual(try CETPrivateCatalogClient.validatedPaperPath("papers/cet4-1.json"),
                       "papers/cet4-1.json")
        for path in ["../catalog.json", "/papers/a.json", "papers/../../a.json",
                     "papers\\a.json", "papers/a.json?x=1", "papers/a.txt", "papers//a.json"] {
            XCTAssertThrowsError(try CETPrivateCatalogClient.validatedPaperPath(path), path)
        }
    }

    func testClientSendsTokenHeaderAndDecodesCatalog() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var captured: URLRequest?
        CETMockURLProtocol.setHandler { request in
            captured = request
            return (CETMockURLProtocol.response(for: request.url!, status: 200),
                    Data(Self.catalogJSON.utf8))
        }
        let client = CETPrivateCatalogClient(session: mockSession(), token: "secret-token",
                                             cacheDirectory: directory)
        let repository = try XCTUnwrap(CETPrivateRepository(slug: "XYXBlAcG/cet46-zhixu",
                                                            branch: "main"))
        let catalog = try await client.catalog(repository: repository)

        XCTAssertEqual(catalog.papers.count, 2)
        let request = try XCTUnwrap(captured)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret-token")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github.raw+json")
        XCTAssertEqual(request.url?.host, "api.github.com")
        XCTAssertEqual(request.url?.path, "/repos/XYXBlAcG/cet46-zhixu/contents/catalog.json")
        let components = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url),
                                                     resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.queryItems?.first { $0.name == "ref" }?.value, "main")
        XCTAssertFalse(request.url?.absoluteString.contains("secret-token") ?? true)
    }

    func testCatalogCacheIsReusedUntilRefresh() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var requests = 0
        CETMockURLProtocol.setHandler { request in
            requests += 1
            return (CETMockURLProtocol.response(for: request.url!, status: 200),
                    Data(Self.catalogJSON.utf8))
        }
        let client = CETPrivateCatalogClient(session: mockSession(), token: "token",
                                             cacheDirectory: directory)
        let repository = try XCTUnwrap(CETPrivateRepository(slug: "owner/repo", branch: "main"))
        _ = try await client.catalog(repository: repository)
        _ = try await client.catalog(repository: repository)
        XCTAssertEqual(requests, 1)
        _ = try await client.catalog(repository: repository, refresh: true)
        XCTAssertEqual(requests, 2)
    }

    func testCacheIsNamespacedByRepositoryAndBranch() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var requests = 0
        CETMockURLProtocol.setHandler { request in
            requests += 1
            return (CETMockURLProtocol.response(for: request.url!, status: 200),
                    Data(Self.catalogJSON.utf8))
        }
        let client = CETPrivateCatalogClient(session: mockSession(), token: "token",
                                             cacheDirectory: directory)
        let main = try XCTUnwrap(CETPrivateRepository(slug: "owner/a", branch: "main"))
        let other = try XCTUnwrap(CETPrivateRepository(slug: "owner/b", branch: "main"))
        let branch = try XCTUnwrap(CETPrivateRepository(slug: "owner/a", branch: "release"))
        _ = try await client.catalog(repository: main)
        _ = try await client.catalog(repository: main)
        XCTAssertEqual(requests, 1)
        _ = try await client.catalog(repository: other)
        XCTAssertEqual(requests, 2)
        _ = try await client.catalog(repository: branch)
        XCTAssertEqual(requests, 3)
    }

    func testPaperCacheIsReused() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var requests = 0
        CETMockURLProtocol.setHandler { request in
            requests += 1
            return (CETMockURLProtocol.response(for: request.url!, status: 200),
                    Data(Self.paperJSON.utf8))
        }
        let client = CETPrivateCatalogClient(session: mockSession(), token: "token",
                                             cacheDirectory: directory)
        let repository = try XCTUnwrap(CETPrivateRepository(slug: "owner/repo", branch: "main"))
        let paper = Self.paper(id: "cet4-2024-12-1", band: .cet4, year: 2024, month: 12)
        let first = try await client.paperMarkdown(paper, repository: repository)
        let second = try await client.paperMarkdown(paper, repository: repository)
        XCTAssertEqual(first, Self.paperJSON)
        XCTAssertEqual(second, Self.paperJSON)
        XCTAssertEqual(requests, 1)
    }

    func testAuthenticationAndMissingPathMessages() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try XCTUnwrap(CETPrivateRepository(slug: "owner/repo", branch: "main"))
        let client = CETPrivateCatalogClient(session: mockSession(), token: "token",
                                             cacheDirectory: directory)

        CETMockURLProtocol.setHandler { request in
            (CETMockURLProtocol.response(for: request.url!, status: 401), Data())
        }
        do {
            _ = try await client.catalog(repository: repository)
            XCTFail("401 should fail")
        } catch let error as CETPrivateCatalogError {
            XCTAssertTrue(error.localizedDescription.contains("登录已过期"))
        }

        CETMockURLProtocol.setHandler { request in
            (CETMockURLProtocol.response(for: request.url!, status: 404), Data())
        }
        do {
            _ = try await client.catalog(repository: repository)
            XCTFail("404 should fail")
        } catch let error as CETPrivateCatalogError {
            XCTAssertTrue(error.localizedDescription.contains("owner/repo"))
            XCTAssertTrue(error.localizedDescription.contains("main"))
        }
    }

    func testRejectsHTMLInsteadOfJSON() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        CETMockURLProtocol.setHandler { request in
            (CETMockURLProtocol.response(for: request.url!, status: 200),
             Data("<!doctype html><html>login</html>".utf8))
        }
        let client = CETPrivateCatalogClient(session: mockSession(), token: "token",
                                             cacheDirectory: directory)
        let repository = try XCTUnwrap(CETPrivateRepository(slug: "owner/repo", branch: "main"))
        do {
            _ = try await client.catalog(repository: repository)
            XCTFail("HTML should not decode")
        } catch let error as CETPrivateCatalogError {
            if case .invalidResponse = error {} else { XCTFail("unexpected error: \(error)") }
        }
    }

    func testConvertedPaperImportsThroughReadForImport() throws {
        let paper = try XCTUnwrap(try EnglishPaper.readForImport(markdown: Self.paperJSON))
        XCTAssertEqual(paper.id, "cet4-2024-12-1")
        XCTAssertEqual(paper.questions.count, 4)
        XCTAssertEqual(paper.sections.count, 3)
        XCTAssertEqual(paper.questions[0].item.correctChoiceID, "b")
        XCTAssertEqual(paper.questions.compactMap(\.item.correctChoiceID), ["b", "c", "n"])
        XCTAssertEqual(paper.questions.last?.item.kind, .writing)
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CETPrivateCatalogTests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func mockSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CETMockURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    private static func paper(id: String, band: EnglishPaper.Exam.Band,
                              year: Int, month: Int) -> CETConvertedCatalog.Paper {
        CETConvertedCatalog.Paper(
            id: id,
            band: band,
            year: year,
            month: month,
            set: id.hasSuffix("-2") ? "第二套" : "第一套",
            title: "测试真题",
            paperJSON: "papers/\(id).json"
        )
    }

    static let catalogJSON = """
    {
      "schemaVersion": 1,
      "generatedAt": "2026-12-14T12:38:15Z",
      "paperCount": 2,
      "papers": [
        {
          "id": "cet4-2024-12-1",
          "band": "cet4",
          "year": 2024,
          "month": 12,
          "set": "第一套",
          "title": "大学英语四级考试 2024 年 12 月真题（第一套）",
          "catalogTitle": "2024 年 12 月 · CET-4 · 第一套",
          "paperJSON": "papers/cet4-2024-12-1.json",
          "questionCount": 57,
          "objectiveCount": 55,
          "answerCount": 55,
          "hasAudio": true,
          "audioPath": "四级真题/2024.12/听力音频/test.mp3",
          "warnings": ["这个考次没有公开听力音频，导入后可手动绑定。"]
        },
        {
          "id": "cet4-2024-12-2",
          "band": "cet4",
          "year": 2024,
          "month": 12,
          "set": "第二套",
          "title": "大学英语四级考试 2024 年 12 月真题（第二套）",
          "paperJSON": "papers/cet4-2024-12-2.json",
          "questionCount": 57,
          "answerCount": 55,
          "hasAudio": false,
          "warnings": []
        }
      ]
    }
    """

    static let paperJSON = """
    {
      "schemaVersion": 1,
      "id": "cet4-2024-12-1",
      "revision": 1,
      "title": "测试四级真题",
      "mode": "exam",
      "exam": { "band": "cet4", "year": 2024, "month": 12, "set": "第一套" },
      "instructions": "测试试卷",
      "materials": [
        { "id": "reading-material", "markdown": "A short passage about choices." }
      ],
      "parts": [
        { "id": "listening", "title": "听力", "minutes": 25, "sectionIDs": ["listening"] },
        { "id": "reading", "title": "阅读", "minutes": 40, "sectionIDs": ["reading"] },
        { "id": "writing", "title": "写作", "minutes": 30, "sectionIDs": ["writing"] }
      ],
      "sections": [
        {
          "id": "listening",
          "title": "Part II Listening",
          "kind": "listening",
          "audio": [
            { "id": "listening-audio", "title": "听力音频", "questionIDs": ["q01", "q02"] }
          ],
          "items": [
            {
              "id": "q01",
              "kind": "singleChoice",
              "prompt": "Where was the black cat found?",
              "points": 1,
              "skills": ["listening"],
              "choices": [
                { "id": "a", "label": "A", "text": "Outside the office." },
                { "id": "b", "label": "B", "text": "Under the engine cover of a car." },
                { "id": "c", "label": "C", "text": "At the gate of a school." },
                { "id": "d", "label": "D", "text": "Inside a neighbour's car." }
              ],
              "correctChoiceID": "b"
            },
            {
              "id": "q02",
              "kind": "singleChoice",
              "prompt": "What do we learn about the cat?",
              "points": 1,
              "skills": ["listening"],
              "choices": [
                { "id": "a", "label": "A", "text": "It was injured." },
                { "id": "b", "label": "B", "text": "It became a pet." },
                { "id": "c", "label": "C", "text": "It reunited with its owner." },
                { "id": "d", "label": "D", "text": "It was placed in a charity." }
              ],
              "correctChoiceID": "c"
            }
          ]
        },
        {
          "id": "reading",
          "title": "Part III Reading",
          "materialID": "reading-material",
          "choices": [
            { "id": "a", "label": "A", "text": "option a" },
            { "id": "n", "label": "N", "text": "option n" }
          ],
          "items": [
            {
              "id": "q26",
              "kind": "bankChoice",
              "prompt": "第 26 空",
              "points": 1,
              "skills": ["reading.context"],
              "correctChoiceID": "n"
            }
          ]
        },
        {
          "id": "writing",
          "title": "Part I Writing",
          "items": [
            {
              "id": "writing-1",
              "kind": "writing",
              "prompt": "Write an essay about student life.",
              "points": 15,
              "skills": ["writing.task"],
              "minWords": 120,
              "maxWords": 180,
              "printLines": 12
            }
          ]
        }
      ]
    }
    """
}
