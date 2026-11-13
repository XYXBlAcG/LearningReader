import XCTest
import AICore
import LearningCore
import PracticeCore
@testable import LearningReader

final class SyncMergeTests:XCTestCase {
    func testNewerEditSurvivesOlderDeletionTombstone() {
        let id=UUID(),key="lesson:"+id.uuidString
        var lesson=ClassroomLesson(title:"新内容")
        lesson.id=id
        lesson.updatedAt=Date(timeIntervalSince1970:20)
        var local=SyncPayload();local.lessons=[lesson]
        var remote=SyncPayload();remote.deletedKeys=[key:Date(timeIntervalSince1970:10)]
        for merged in [local.merged(with:remote),remote.merged(with:local)] {
            XCTAssertEqual(merged.lessons.first?.title,"新内容")
            XCTAssertNil(merged.deletedKeys?[key])
        }
    }

    func testNewerDeletionTombstoneRemovesOlderEdit() {
        let id=UUID(),key="lesson:"+id.uuidString
        var lesson=ClassroomLesson(title:"旧内容")
        lesson.id=id
        lesson.updatedAt=Date(timeIntervalSince1970:10)
        var local=SyncPayload();local.lessons=[lesson]
        var remote=SyncPayload();remote.deletedKeys=[key:Date(timeIntervalSince1970:20)]
        for merged in [local.merged(with:remote),remote.merged(with:local)] {
            XCTAssertTrue(merged.lessons.isEmpty)
            XCTAssertEqual(merged.deletedKeys?[key],Date(timeIntervalSince1970:20))
        }
    }

    func testTombstoneComparisonUsesUpdatedAtForStudies() {
        var record=StudyRecord(material:.init(title:"题",text:"问题"),initial:.init(role:.user,text:"上下文"),system:"教学",action:.explain)
        record.updatedAt=Date(timeIntervalSince1970:20)
        let key="study:"+record.id.uuidString
        var local=SyncPayload();local.studies=[record]
        var remote=SyncPayload();remote.deletedKeys=[key:Date(timeIntervalSince1970:10)]
        for merged in [local.merged(with:remote),remote.merged(with:local)] {
            XCTAssertEqual(merged.studies.first?.id,record.id)
            XCTAssertNil(merged.deletedKeys?[key])
        }
    }

    func testTombstoneComparisonUsesUpdatedAtForAnnotationsAndChapters() {
        let editDate=Date(timeIntervalSince1970:20),deleteDate=Date(timeIntervalSince1970:10)
        var annotation=CourseAnnotation(source:StudySource(courseID:"c",kind:"note",path:"a.md"),quote:"原文")
        annotation.updatedAt=editDate
        let annotationKey="annotation:"+annotation.id.uuidString
        var annotationLocal=SyncPayload();annotationLocal.annotations=[annotation]
        var annotationRemote=SyncPayload();annotationRemote.deletedKeys=[annotationKey:deleteDate]
        for merged in [annotationLocal.merged(with:annotationRemote),annotationRemote.merged(with:annotationLocal)] {
            XCTAssertEqual(merged.annotations.first?.id,annotation.id)
            XCTAssertNil(merged.deletedKeys?[annotationKey])
        }

        var chapter=ChapterReview(source:LearningLocation(courseKey:"c",courseID:"c",kind:"note",path:"a.md",title:"章节"),due:Date())
        chapter.updatedAt=editDate
        let chapterKey="chapter:"+chapter.id.uuidString
        var chapterLocal=SyncPayload();chapterLocal.journal.chapters=[chapter]
        var chapterRemote=SyncPayload();chapterRemote.deletedKeys=[chapterKey:deleteDate]
        for merged in [chapterLocal.merged(with:chapterRemote),chapterRemote.merged(with:chapterLocal)] {
            XCTAssertEqual(merged.journal.chapters.first?.id,chapter.id)
            XCTAssertNil(merged.deletedKeys?[chapterKey])
        }
    }
}
