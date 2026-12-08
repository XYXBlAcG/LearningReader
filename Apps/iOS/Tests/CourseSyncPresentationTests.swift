import XCTest
import LearningCore
import ZIPFoundation
@testable import LearningReader

final class CourseSyncPresentationTests:XCTestCase {
    @MainActor func testBrowserIconsUseTheNativeSymbols()throws {
        let icons=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(QuestionActionIcon.browserJSON.utf8)) as? [String:String])
        XCTAssertEqual(icons.count,QuestionActionIcon.allCases.count)
        XCTAssertEqual(QuestionActionIcon.copy.symbol,"doc.on.doc")
        for icon in QuestionActionIcon.allCases {
            let encoded=try XCTUnwrap(icons[icon.rawValue]?.split(separator:",").last)
            XCTAssertNotNil(Data(base64Encoded:String(encoded)))
        }
    }

    @MainActor func testManualCheckAndDownloadFailureKeepOfflineSnapshot()async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let repository=root.appendingPathComponent("repository")
        try FileManager.default.createDirectory(at:repository.appendingPathComponent("notes"),withIntermediateDirectories:true)
        try Data("# 课程".utf8).write(to:repository.appendingPathComponent("README.md"))
        try Data("# 第一课".utf8).write(to:repository.appendingPathComponent("notes/a.md"))
        let manifest=CourseManifest(schemaVersion:1,title:"课程",entry:"README.md",sections:[.init(kind:.note,path:"notes",title:"笔记")],assets:[])
        try JSONEncoder().encode(manifest).write(to:repository.appendingPathComponent("course.json"))
        let archive=root.appendingPathComponent("course.zip");try FileManager.default.zipItem(at:repository,to:archive)
        let source=CourseSource.remote(repository:try Repository("fixture/course"),repositoryID:44,branch:"main",configuration:.standard)
        let modelRoot=root.appendingPathComponent("model")
        _=try SnapshotStore(directory:modelRoot.appendingPathComponent("courses/"+source.id)).install(archive:archive,revision:String(repeating:"a",count:40),configuration:.standard)
        var library=CourseLibrary();library.sources=[source];library.selectedID=source.id;try library.save(at:modelRoot.appendingPathComponent("library.json"))
        let config=URLSessionConfiguration.ephemeral;config.protocolClasses=[SyncPresentationFixture.self]
        SyncPresentationFixture.updated=true
        let model=ReaderModel(directory:modelRoot,client:GitHubClient(session:URLSession(configuration:config)))
        await model.start()
        for _ in 0..<500{if !model.syncing{break};try await Task.sleep(for:.milliseconds(10))}
        XCTAssertNil(model.syncPresentation,"automatic update must not present progress")
        XCTAssertNotNil(model.lastSyncFailure,"automatic failure must remain visible")
        XCTAssertNil(model.issue)
        XCTAssertEqual(model.snapshot?.revision,String(repeating:"a",count:40))
        model.sync()
        XCTAssertEqual(model.syncPresentation?.phase,.checking)
        let presentationID=model.syncPresentation?.id
        for _ in 0..<500{if !model.syncing{break};try await Task.sleep(for:.milliseconds(10))}
        XCTAssertEqual(model.syncPresentation?.phase,.failed)
        XCTAssertEqual(model.syncPresentation?.failureStage,.downloading)
        XCTAssertTrue(model.syncPresentation?.detail?.contains("离线内容仍可阅读")==true)
        XCTAssertNotNil(model.lastSyncFailure)
        SyncPresentationFixture.updated=false;model.sync()
        XCTAssertEqual(model.syncPresentation?.id,presentationID)
        for _ in 0..<500{if !model.syncing{break};try await Task.sleep(for:.milliseconds(10))}
        XCTAssertEqual(model.syncPresentation?.phase,.completed)
        XCTAssertEqual(model.syncPresentation?.upToDate,true)
        XCTAssertNil(model.lastSyncFailure)
    }
}
private final class SyncPresentationFixture:URLProtocol {
    static var updated=false
    override class func canInit(with request:URLRequest)->Bool{request.url?.host=="api.github.com"}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        if request.url!.path.contains("zipball"){client?.urlProtocol(self,didFailWithError:URLError(.networkConnectionLost));return}
        let data=Data(("[{\"sha\":\""+String(repeating:Self.updated ? "b":"a",count:40)+"\"}]").utf8)
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:nil)!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:data);client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading(){}
}
