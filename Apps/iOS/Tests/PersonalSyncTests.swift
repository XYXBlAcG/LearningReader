import Foundation
import XCTest
import LearningCore
@testable import LearningReader

final class PersonalSyncTests: XCTestCase {
    func testOneRequestContainsAllFilesAndTheExpectedBranchHead() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [BatchSyncFixture.self]
        let client = GitHubSyncClient(session: URLSession(configuration: config))
        let additions = [
            ".zhixu/data.json": Data("data".utf8),
            ".zhixu/manifest.json": Data("manifest".utf8),
            ".zhixu/config/ai.json": Data("config".utf8),
        ]
        let revision = try await client.commitPersonalData(repository: Repository("local/learning"), branch: "personal/test",
            expectedHead: "parent", message: "知序同步", files: additions, token: "fixture")
        XCTAssertEqual(revision, "one-commit")
    }

    func testEnglishReportUploadDoesNotSelectRawAttempts() {
        let id = UUID()
        let report = EnglishReportUpload(attemptID: id, markdown: "# 成绩摘要")
        let publication = PersonalSyncScope.englishReport(report)
        XCTAssertEqual(report.path, ".zhixu/english/reports/" + id.uuidString.lowercased() + ".md")
        XCTAssertTrue(publication.englishOnly)
        XCTAssertFalse(publication.readsEnglishRecords)
        XCTAssertEqual(publication.report?.markdown, "# 成绩摘要")
        XCTAssertTrue(PersonalSyncScope.englishRecords.readsEnglishRecords)
        XCTAssertNil(PersonalSyncScope.englishRecords.report)
    }

    func testConfiguredTimeUsesTargetZoneForTodayAndTomorrow() throws {
        let formatter = ISO8601DateFormatter()
        let now = try XCTUnwrap(formatter.date(from: "2026-11-24T12:29:00Z"))
        let time = PersonalSyncTime(hour: 20, minute: 30)
        let today = PersonalSyncDay.earliest(now, zone: "Asia/Shanghai", time: time, tomorrow: false)
        XCTAssertEqual(today, now.addingTimeInterval(60))
        XCTAssertEqual(PersonalSyncDay.earliest(now, zone: "Asia/Shanghai", time: time, tomorrow: true),
                       now.addingTimeInterval(86_460))
    }

    func testSameDayOnlyAutomaticUploadsAreCoalescedAcrossDevices() throws {
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-24T16:15:00Z"))
        let key = PersonalSyncDay.key(date, zone: "Asia/Shanghai")
        XCTAssertEqual(key, "2026-11-25")
        XCTAssertFalse(PersonalSyncDay.permitsUpload(date, zone: "Asia/Shanghai", previousDay: key, automatic: true))
        XCTAssertTrue(PersonalSyncDay.permitsUpload(date, zone: "Asia/Shanghai", previousDay: key, automatic: false))
        XCTAssertTrue(PersonalSyncDay.permitsUpload(date.addingTimeInterval(86400), zone: "Asia/Shanghai", previousDay: key, automatic: true))
    }

    func testSyncIgnoresPerDeviceMetadataAndDetectsRealChanges() throws {
        let local = SyncPayload()
        var remote = SyncPayload()
        remote.courseKey = "legacy"
        remote.updatedAt = Date.distantPast
        XCTAssertEqual(try local.comparisonData(), try remote.comparisonData())
        remote.deletedKeys = ["chapter:deleted": .now]
        XCTAssertNotEqual(try local.comparisonData(), try remote.comparisonData())
    }

    func testSyncDestinationUsesTheExactBranchAndKeepsPublicUploadsOptIn() throws {
        let repo = try Repository("local/learning")
        let value = try PersonalSyncConfiguration(repository: repo, branch: "个人/同步", timeZoneID: "Asia/Shanghai",
                                                   automatic: true, assessments: true)
        XCTAssertEqual(value.key, "local/learning:个人/同步")
        XCTAssertNil(value.allowPublic)
        XCTAssertThrowsError(try PersonalSyncConfiguration(repository: repo, branch: "draft@{edit}", timeZoneID: "Asia/Shanghai",
                                                           automatic: true, assessments: true))
    }
}

private final class BatchSyncFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.path == "/graphql" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            let data: Data
            if let bytes = request.httpBody {
                data = bytes
            } else if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var output = Data(), buffer = [UInt8](repeating: 0, count: 4096)
                while true {
                    let size = stream.read(&buffer, maxLength: buffer.count)
                    guard size >= 0 else { throw URLError(.cannotDecodeRawData) }
                    if size == 0 { break }
                    output.append(contentsOf: buffer.prefix(size))
                }
                data = output
            } else {
                throw URLError(.cannotDecodeRawData)
            }
            let requestBody = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let variables = try XCTUnwrap(requestBody["variables"] as? [String: Any])
            let input = try XCTUnwrap(variables["input"] as? [String: Any])
            let branch = try XCTUnwrap(input["branch"] as? [String: String])
            let changes = try XCTUnwrap(input["fileChanges"] as? [String: [[String: String]]])
            XCTAssertEqual(input["expectedHeadOid"] as? String, "parent")
            XCTAssertEqual(branch["branchName"], "personal/test")
            XCTAssertNil(branch["refName"])
            let files = try XCTUnwrap(changes["additions"])
            XCTAssertEqual(files.count, 3)
            let paths = Set(files.compactMap { $0["path"] })
            XCTAssertEqual(paths, [".zhixu/data.json", ".zhixu/config/ai.json", ".zhixu/manifest.json"])
            let response = try XCTUnwrap(HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"]))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(#"{"data":{"createCommitOnBranch":{"commit":{"oid":"one-commit"}}}}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
}
