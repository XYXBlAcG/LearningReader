import XCTest
@testable import LearningCore

final class CourseFileWriterTests:XCTestCase {
    func testCreatesNestedChineseExerciseAndKeepsExistingContent()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:root)}
        let path="数学练习/微积分/一致连续较难五题.md"
        let manifest=CourseManifest(schemaVersion:1,title:"数学",entry:"README.md",sections:[.init(kind:.exercise,path:"数学练习",title:"习题")],assets:[])
        try CourseFileWriter.validate(path:path,manifest:manifest,excluding:[])
        XCTAssertFalse(try CourseFileWriter.create(data:Data("# 习题\n\n答案".utf8),path:path,root:root))
        XCTAssertTrue(try CourseFileWriter.create(data:Data("# 习题\n\n答案".utf8),path:path,root:root))
        XCTAssertThrowsError(try CourseFileWriter.create(data:Data("覆盖".utf8),path:path,root:root))
        XCTAssertEqual(try String(contentsOf:root.appendingPathComponent(path),encoding:.utf8),"# 习题\n\n答案")
    }
    func testRejectsWrongSectionExcludedPathsAndSymlink()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:root)}
        let manifest=CourseManifest(schemaVersion:1,title:"数学",entry:"README.md",sections:[.init(kind:.exercise,path:"exercises",title:"习题")],assets:[])
        for path in ["../a.md","notes/a.md","exercises/.hidden/a.md","exercises/skip/a.md"] {
            XCTAssertThrowsError(try CourseFileWriter.validate(path:path,manifest:manifest,excluding:["exercises/skip"]))
        }
        try FileManager.default.createSymbolicLink(at:root.appendingPathComponent("exercises"),withDestinationURL:FileManager.default.temporaryDirectory)
        XCTAssertThrowsError(try CourseFileWriter.create(data:Data("题目".utf8),path:"exercises/a.md",root:root))
    }
}

extension CourseFileWriterTests {
    func testGitHubReadUsesTheImmutableBlobForLargeFiles() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CreationFixture.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let file = try await GitHubSyncClient(session: session).read(repository: Repository("course/math"),
            path: ".zhixu/english/attempts.json", branch: "pinned-commit", token: "fixture")
        XCTAssertEqual(file?.sha, "blob-sha")
        XCTAssertEqual(file?.data, Data("[{}]".utf8))
    }

    func testGitHubCreationNeverSendsOverwriteSHAAndDeduplicates()async throws {
        let configuration=URLSessionConfiguration.ephemeral
        configuration.protocolClasses=[CreationFixture.self]
        let session=URLSession(configuration:configuration)
        defer{session.invalidateAndCancel()}
        let client=GitHubSyncClient(session:session),data=Data("# 新题目".utf8)
        CreationFixture.exists=false;CreationFixture.writes=0
        let first=try await client.create(repository:Repository("course/math"),path:"数学练习/新题目#1?.md",branch:"master",message:"创建",data:data,token:"fixture")
        XCTAssertFalse(first.duplicate);XCTAssertEqual(CreationFixture.writes,1)
        let second=try await client.create(repository:Repository("course/math"),path:"数学练习/新题目#1?.md",branch:"master",message:"创建",data:data,token:"fixture")
        XCTAssertTrue(second.duplicate);XCTAssertEqual(CreationFixture.writes,1)
        do{_=try await client.create(repository:Repository("course/math"),path:"数学练习/新题目#1?.md",branch:"master",message:"覆盖",data:Data("不同".utf8),token:"fixture");XCTFail("must not overwrite")}catch{}
        XCTAssertEqual(CreationFixture.writes,1)
    }
}
private final class CreationFixture:URLProtocol {
    static var exists=false
    static var writes=0
    override class func canInit(with request:URLRequest)->Bool{request.url?.host=="api.github.com"}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        do{
            XCTAssertNil(request.url?.fragment)
            if request.httpMethod=="GET", request.url?.path.contains("/contents/") == true {
                let components=try XCTUnwrap(URLComponents(url:request.url!,resolvingAgainstBaseURL:false))
                let ref = components.path.hasSuffix("attempts.json") ? "pinned-commit" : "master"
                XCTAssertEqual(components.queryItems,[URLQueryItem(name:"ref",value:ref)])
            }
            let status:Int,data:Data
            if request.httpMethod=="PUT" {
                var body=request.httpBody ?? Data()
                if let stream=request.httpBodyStream {stream.open();defer{stream.close()};var bytes=[UInt8](repeating:0,count:4096);while stream.hasBytesAvailable{let count=stream.read(&bytes,maxLength:bytes.count);guard count>0 else{break};body.append(contentsOf:bytes.prefix(count))}}
                let object=try XCTUnwrap(JSONSerialization.jsonObject(with:body) as? [String:Any])
                XCTAssertNil(object["sha"]);XCTAssertEqual(object["branch"] as? String,"master")
                Self.writes+=1;Self.exists=true;status=201;data=Data(#"{"commit":{"sha":"created-commit"}}"#.utf8)
            }else if request.url?.path.hasSuffix("attempts.json") == true {
                XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github.object+json")
                status = 200
                data = Data(#"{"sha":"blob-sha","encoding":"none","content":""}"#.utf8)
            }else if request.url?.path.hasSuffix("/git/blobs/blob-sha") == true {
                XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github.raw+json")
                status = 200
                data = Data("[{}]".utf8)
            }else if Self.exists {
                status=200;data=try JSONSerialization.data(withJSONObject:["sha":"file-sha","encoding":"base64","content":Data("# 新题目".utf8).base64EncodedString()])
            }else{status=404;data=Data()}
            client?.urlProtocol(self,didReceive:HTTPURLResponse(url:request.url!,statusCode:status,httpVersion:nil,headerFields:["Content-Type":"application/json"])!,cacheStoragePolicy:.notAllowed)
            client?.urlProtocol(self,didLoad:data);client?.urlProtocolDidFinishLoading(self)
        }catch{client?.urlProtocol(self,didFailWithError:error)}
    }
    override func stopLoading(){}
}

extension CourseFileWriterTests {
    func testNativeFolderMoveAndDeletePreserveOtherFiles()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let data=Data("本地题目".utf8)
        _=try CourseFileWriter.create(data:data,path:"练习/原题.md",root:root)
        _=try CourseFileWriter.create(data:Data("其他题目".utf8),path:"练习/其他.md",root:root)
        XCTAssertThrowsError(try CourseFileWriter.move(path:"练习/原题.md",to:"练习/其他.md",root:root))
        try CourseFileWriter.move(path:"练习/原题.md",to:"练习/章节/新名.md",root:root)
        XCTAssertEqual(try Data(contentsOf:root.appendingPathComponent("练习/章节/新名.md")),data)
        XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent("练习/原题.md").path))
        try CourseFileWriter.delete(path:"练习/章节/新名.md",root:root)
        XCTAssertEqual(try String(contentsOf:root.appendingPathComponent("练习/其他.md"),encoding:.utf8),"其他题目")
        XCTAssertThrowsError(try CourseFileWriter.delete(path:"../outside.md",root:root))
    }
}
