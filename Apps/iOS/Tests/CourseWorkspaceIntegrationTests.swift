import XCTest
import ZIPFoundation
import LearningCore
import AICore
@testable import LearningReader

final class CourseWorkspaceIntegrationTests:XCTestCase {
    @MainActor func testRemoteCourseCreatesAndManagesLocalFilesWithoutAuthorization()async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let repository=root.appendingPathComponent("repository")
        try FileManager.default.createDirectory(at:repository.appendingPathComponent("练习"),withIntermediateDirectories:true)
        try Data("# 课程".utf8).write(to:repository.appendingPathComponent("README.md"))
        try Data("# 原有题目".utf8).write(to:repository.appendingPathComponent("练习/原有.md"))
        let manifest=CourseManifest(schemaVersion:1,title:"数学",entry:"README.md",sections:[.init(kind:.exercise,path:"练习",title:"习题")],assets:[])
        try JSONEncoder().encode(manifest).write(to:repository.appendingPathComponent("course.json"))
        let archive=root.appendingPathComponent("course.zip")
        try FileManager.default.zipItem(at:repository,to:archive)
        let source=CourseSource.remote(repository:try Repository("fixture/private-course"),repositoryID:76543210,branch:"master",configuration:.standard,isPrivate:true)
        let modelRoot=root.appendingPathComponent("model")
        let store=SnapshotStore(directory:modelRoot.appendingPathComponent("courses/"+source.id))
        _=try store.install(archive:archive,revision:String(repeating:"a",count:40),configuration:.standard)
        var library=CourseLibrary();library.sources=[source];library.selectedID=source.id
        try library.save(at:modelRoot.appendingPathComponent("library.json"))
        let model=ReaderModel(directory:modelRoot)
        await model.start()
        XCTAssertFalse(model.authorized)
        XCTAssertFalse(model.syncing)
        let tools=AgentToolWorkspace(draftsURL:root.appendingPathComponent("agent/exercises.json"))
        let ai=AIWorkspace(),classroom=ClassroomWorkspace(),journal=LearningJournal()
        tools.connect(model:model,ai:ai,classroom:classroom,journal:journal)
        let previous=UserDefaults.standard.string(forKey:"agentApprovalMode")
        UserDefaults.standard.set(ApprovalMode.all.rawValue,forKey:"agentApprovalMode")
        defer{if let previous{UserDefaults.standard.set(previous,forKey:"agentApprovalMode")}else{UserDefaults.standard.removeObject(forKey:"agentApprovalMode")}}
        let outcome=await tools.execute(tool:"create_course_exercise",arguments:["courseID":source.id,"targetPath":"练习/新建.md","title":"一致连续","question":"证明题","answer":"答案"])
        XCTAssertEqual(outcome?.status,.ok,outcome?.output ?? "")
        XCTAssertTrue(outcome?.output.contains("\"savedLocally\":true")==true)
        XCTAssertTrue(outcome?.output.contains("\"uploadedToGitHub\":false")==true)
        XCTAssertNil(model.issue)
        XCTAssertTrue(model.snapshot?.course.documents.contains{$0.path=="练习/新建.md"}==true)
        XCTAssertFalse(try XCTUnwrap(store.current()).course.documents.contains{$0.path=="练习/新建.md"})
        let savedFiles=try await model.localCourseFiles(source)
        let file=try XCTUnwrap(savedFiles.first)
        try await model.moveLocalCourseFile(file,source:source,to:"练习/子目录/移动.md")
        XCTAssertTrue(model.snapshot?.course.documents.contains{$0.path=="练习/子目录/移动.md"}==true)
        _=try store.install(archive:archive,revision:String(repeating:"b",count:40),configuration:.standard)
        try await model.reloadLocalCourse(source)
        XCTAssertTrue(model.snapshot?.course.documents.contains{$0.path=="练习/子目录/移动.md"}==true)
        await model.select(source)
        XCTAssertFalse(model.syncing)
        XCTAssertTrue(model.snapshot?.course.documents.contains{$0.path=="练习/子目录/移动.md"}==true)
        let reopened=ReaderModel(directory:modelRoot)
        await reopened.start()
        XCTAssertTrue(reopened.snapshot?.course.documents.contains{$0.path=="练习/子目录/移动.md"}==true)
        let movedFiles=try await reopened.localCourseFiles(source)
        let moved=try XCTUnwrap(movedFiles.first)
        do{try await model.submitLocalCourseFile(moved,source:source);XCTFail("should require explicit GitHub login")}catch{}
        let retainedFiles=try await model.localCourseFiles(source)
        XCTAssertEqual(retainedFiles.count,1)
        try await model.deleteLocalCourseFile(moved,source:source)
        let remainingFiles=try await model.localCourseFiles(source)
        XCTAssertTrue(remainingFiles.isEmpty)
        XCTAssertFalse(model.snapshot?.course.documents.contains{$0.path==moved.path}==true)
        XCTAssertFalse(model.syncing)
    }
}
