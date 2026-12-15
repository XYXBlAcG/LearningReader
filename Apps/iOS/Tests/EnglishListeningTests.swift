import XCTest
import LearningCore
@testable import LearningReader

@MainActor
final class EnglishListeningTests: XCTestCase {
    func testLegacyPaperStillDecodesWithoutListeningFields() throws {
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: legacyPaper))
        XCTAssertEqual(paper.sections.count, 1)
        XCTAssertNil(paper.sections[0].kind)
        XCTAssertNil(paper.sections[0].audio)
        XCTAssertNil(paper.sections[0].playback)
        XCTAssertNil(paper.sections[0].transcript)
        XCTAssertNil(paper.exam)
    }

    func testListeningSectionKeepsClipsThroughReadAndRoundTrip() throws {
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: try listeningPaper()))
        let section = try XCTUnwrap(paper.sections.first)
        XCTAssertTrue(section.isListening)
        XCTAssertEqual(section.audioClips.map(\.id), ["a1"])
        XCTAssertEqual(paper.audioClips.map(\.clip.id), ["a1"])
        XCTAssertEqual(paper.audioClips(for: paper.documentParts[0]).count, 1)
        XCTAssertEqual(paper.exam?.band, .cet4)
        XCTAssertEqual(paper.documentParts[0].minutes, 25)

        let roundTrip = try XCTUnwrap(EnglishPaper.read(markdown: try EnglishPaperGeneration.document(paper)))
        XCTAssertEqual(roundTrip, paper)
    }

    func testDuplicateClipIDsAcrossSectionsAreRejected() throws {
        let first = listeningSection(id: "s1", clipID: "same")
        let second = listeningSection(id: "s2", clipID: "same")
        let markdown = try paperJSON(id: "duplicate", sections: [first, second])
        XCTAssertThrowsError(try EnglishPaper.read(markdown: markdown))
    }

    func testSearchAndPrintNeverLeakListeningTranscript() throws {
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: try listeningPaper(transcript: "SECRET_TRANSCRIPT_TEXT")))
        XCTAssertFalse(paper.searchMarkdown.contains("SECRET_TRANSCRIPT_TEXT"))
        XCTAssertFalse(EnglishPaperPrint.blocks(paper, answerSpace: false).contains {
            $0.markdown.contains("SECRET_TRANSCRIPT_TEXT")
        })
        XCTAssertFalse(EnglishPaperPrint.solutions(paper).contains {
            $0.markdown.contains("SECRET_TRANSCRIPT_TEXT")
        })
    }

    func testListeningPartCanBeSubmittedBlank() throws {
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: try listeningPaper()))
        var attempt = EnglishAttempt(courseKey: "english", paper: paper)
        XCTAssertEqual(attempt.unansweredQuestions.count, 1)
        try attempt.submit("listening")
        XCTAssertTrue(attempt.isComplete)
        XCTAssertNotNil(attempt.parts["listening"]?.submittedAt)
        XCTAssertTrue(attempt.unansweredQuestions.isEmpty)
        XCTAssertThrowsError(try attempt.startAudio("a1"))
        XCTAssertEqual(EnglishReport.skillTitle("listening"), "听力理解")
    }

    func testAudioStatePersistsAndMergesWithoutReplay() throws {
        let paper = try XCTUnwrap(EnglishPaper.read(markdown: try listeningPaper(clips: [("a1", "A"), ("a2", "B")])))
        var local = EnglishAttempt(courseKey: "english", paper: paper)
        try local.startAudio("a1")
        try local.updateAudio("a1", position: 12)
        XCTAssertTrue(local.hasPlayedAudio("a1"))
        XCTAssertEqual(local.audioPosition("a1"), 12)

        let encoded = try JSONDecoder().decode(EnglishAttempt.self, from: JSONEncoder().encode(local))
        XCTAssertEqual(encoded.audio, local.audio)

        var remote = local
        try remote.startAudio("a2")
        try remote.completeAudio("a2")
        let merged = try local.merging(remote)
        XCTAssertEqual(merged.audio?.started, ["a1", "a2"])
        XCTAssertEqual(merged.audio?.completed, ["a2"])
        XCTAssertEqual(merged.audio?.positions["a1"], 12)
    }

    func testTranscriptVisibilityFollowsPlaybackPolicy() throws {
        let always = try XCTUnwrap(EnglishPaper.read(markdown: try listeningPaper(policy: "always")))
        var alwaysAttempt = EnglishAttempt(courseKey: "english", paper: always)
        XCTAssertTrue(EnglishListeningPolicy.transcriptVisible(in: always.sections[0], attempt: alwaysAttempt, submitted: false))

        let never = try XCTUnwrap(EnglishPaper.read(markdown: try listeningPaper(policy: "never")))
        alwaysAttempt = EnglishAttempt(courseKey: "english", paper: never)
        XCTAssertFalse(EnglishListeningPolicy.transcriptVisible(in: never.sections[0], attempt: alwaysAttempt, submitted: true))

        let afterSubmit = try XCTUnwrap(EnglishPaper.read(markdown: try listeningPaper(policy: "afterSubmit")))
        var submitAttempt = EnglishAttempt(courseKey: "english", paper: afterSubmit)
        XCTAssertFalse(EnglishListeningPolicy.transcriptVisible(in: afterSubmit.sections[0], attempt: submitAttempt, submitted: false))
        XCTAssertTrue(EnglishListeningPolicy.transcriptVisible(in: afterSubmit.sections[0], attempt: submitAttempt, submitted: true))
        try submitAttempt.submit("listening")
        XCTAssertTrue(EnglishListeningPolicy.transcriptVisible(in: afterSubmit.sections[0], attempt: submitAttempt, submitted: false))

        let afterAudio = try XCTUnwrap(EnglishPaper.read(markdown: try listeningPaper(policy: "afterAudio")))
        var audioAttempt = EnglishAttempt(courseKey: "english", paper: afterAudio)
        XCTAssertFalse(EnglishListeningPolicy.transcriptVisible(in: afterAudio.sections[0], attempt: audioAttempt, submitted: true))
        try audioAttempt.completeAudio("a1")
        XCTAssertTrue(EnglishListeningPolicy.transcriptVisible(in: afterAudio.sections[0], attempt: audioAttempt, submitted: false))
    }

    func testImportRepairsMissingExplanationSkillsAndRubric() throws {
        let choices: [[String: Any]] = [
            ["id": "a", "label": "A", "text": "A"],
            ["id": "b", "label": "B", "text": "B"]
        ]
        let readingItem: [String: Any] = [
            "id": "q1", "kind": "singleChoice", "prompt": "Choose.", "points": 1,
            "choices": choices, "correctChoiceID": "a"
        ]
        let reading: [String: Any] = [
            "id": "reading", "title": "Reading", "items": [readingItem]
        ]
        let writingItem: [String: Any] = [
            "id": "q2", "kind": "writing", "prompt": "Write an essay.", "points": 15
        ]
        let writing: [String: Any] = [
            "id": "writing", "title": "Writing", "items": [writingItem]
        ]
        let markdown = try paperJSON(id: "repair", sections: [reading, writing])
        let paper = try XCTUnwrap(EnglishPaper.readForImport(markdown: markdown))
        let objective = try XCTUnwrap(paper.questions.first { $0.id == "q1" }?.item)
        XCTAssertEqual(objective.skills, ["reading.detail"])
        XCTAssertFalse(try XCTUnwrap(objective.explanation).isEmpty)
        let extended = try XCTUnwrap(paper.questions.first { $0.id == "q2" }?.item)
        XCTAssertEqual(extended.skills, ["writing.task"])
        XCTAssertEqual(extended.rubric?.reduce(0) { $0 + $1.points }, 15)
        XCTAssertGreaterThanOrEqual(extended.maxWords ?? 0, extended.minWords ?? 0)
    }

    func testCETTemplatesHaveTheRightListeningShape() throws {
        let cet4 = try XCTUnwrap(EnglishPaper.readForImport(markdown: try EnglishPaperCETTemplate.text(.cet4)))
        XCTAssertEqual(cet4.sections.map { $0.items.count }, [7, 8, 10])
        XCTAssertTrue(cet4.sections.allSatisfy(\.isListening))
        XCTAssertEqual(cet4.questions.count, 25)
        XCTAssertEqual(cet4.documentParts.first?.minutes, 25)
        XCTAssertEqual(cet4.exam?.band, .cet4)
        XCTAssertEqual(cet4.audioClips.count, 3)
        XCTAssertTrue(cet4.questions.allSatisfy { $0.item.skills == ["listening"] })

        let cet6 = try XCTUnwrap(EnglishPaper.readForImport(markdown: try EnglishPaperCETTemplate.text(.cet6)))
        XCTAssertEqual(cet6.sections.map { $0.items.count }, [8, 7, 10])
        XCTAssertEqual(cet6.documentParts.first?.minutes, 30)
        XCTAssertEqual(cet6.exam?.band, .cet6)

        let roundTrip = try XCTUnwrap(EnglishPaper.read(markdown: try EnglishPaperGeneration.document(cet4)))
        XCTAssertEqual(roundTrip, cet4)
    }

    func testAudioLibraryImportsResolvesCourseFilesAndCleansUp() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceFolder = root.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        let source = sourceFolder.appendingPathComponent("clip.mp3")
        try Data([0x49, 0x44, 0x33, 0x04]).write(to: source)

        let library = EnglishAudioLibrary(directory: root.appendingPathComponent("library", isDirectory: true))
        let asset = try library.importAudio(from: source, paperID: "paper-1", clipID: "clip-1")
        XCTAssertTrue(FileManager.default.fileExists(atPath: asset.url.path))
        XCTAssertEqual(asset.sha256.count, 64)
        XCTAssertEqual(library.localURL(paperID: "paper-1", clipID: "clip-1"), asset.url)
        XCTAssertEqual(library.resolve(EnglishPaper.AudioClip(id: "clip-1", title: "Clip"),
                                       paperID: "paper-1", courseRoot: nil), asset.url)
        XCTAssertGreaterThan(library.storageBytes(), 0)

        let shared = try library.shareAudio(from: asset.url, paperID: "paper-2", clipID: "clip-2")
        XCTAssertEqual(library.localURL(paperID: "paper-2", clipID: "clip-2"), shared.url)
        XCTAssertEqual(library.localAudioURL(paperID: "paper-2"), shared.url)
        XCTAssertEqual(shared.bytes, asset.bytes)
        let sourceID = try asset.url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier as? NSObject
        let sharedID = try shared.url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier as? NSObject
        XCTAssertNotNil(sourceID)
        XCTAssertEqual(sourceID, sharedID)

        let course = root.appendingPathComponent("course", isDirectory: true)
        try FileManager.default.createDirectory(at: course.appendingPathComponent("audio"), withIntermediateDirectories: true)
        let courseClipURL = course.appendingPathComponent("audio/lesson.mp3")
        try Data([0x49, 0x44, 0x33, 0x05]).write(to: courseClipURL)
        let courseClip = EnglishPaper.AudioClip(id: "course-clip", title: "Course", path: "audio/lesson.mp3")
        XCTAssertEqual(library.resolve(courseClip, paperID: "paper-1", courseRoot: course), courseClipURL)

        library.cleanup(validPaperIDs: ["paper-2"])
        XCTAssertNil(library.localURL(paperID: "paper-1", clipID: "clip-1"))
    }

    private var legacyPaper: String {
        """
        ```paper
        {
          "schemaVersion": 1, "id": "legacy", "revision": 1, "title": "Legacy", "mode": "exam",
          "sections": [{
            "id": "reading", "title": "Reading",
            "items": [{
              "id": "q1", "kind": "singleChoice", "prompt": "Choose.", "points": 1, "skills": ["reading"],
              "choices": [{"id": "a", "label": "A", "text": "A"}, {"id": "b", "label": "B", "text": "B"}],
              "correctChoiceID": "a", "explanation": "A is correct."
            }]
          }]
        }
        ```
        """
    }

    private func listeningSection(id: String = "listening", clipID: String = "a1",
                                  transcript: String? = "Transcript", policy: String = "afterSubmit") -> [String: Any] {
        let questionID = id + "-q1"
        let choices: [[String: Any]] = [
            ["id": "a", "label": "A", "text": "A"],
            ["id": "b", "label": "B", "text": "B"]
        ]
        let item: [String: Any] = [
            "id": questionID, "kind": "singleChoice", "prompt": "What did the speaker say?",
            "points": 1, "skills": ["listening"], "choices": choices,
            "correctChoiceID": "a", "explanation": "A matches the recording."
        ]
        let audio: [[String: Any]] = [["id": clipID, "title": "Audio", "questionIDs": [questionID]]]
        let playback: [String: Any] = ["limit": "once", "allowPause": true, "transcript": policy]
        var section: [String: Any] = [
            "id": id,
            "title": "Listening",
            "kind": "listening",
            "instructions": "Listen and choose.",
            "items": [item],
            "audio": audio,
            "playback": playback
        ]
        if let transcript { section["transcript"] = transcript }
        return section
    }

    private func listeningPaper(clips: [(String, String)] = [("a1", "Audio")],
                                transcript: String? = "Transcript",
                                policy: String = "afterSubmit") -> String {
        let choices: [[String: Any]] = [
            ["id": "a", "label": "A", "text": "A"],
            ["id": "b", "label": "B", "text": "B"]
        ]
        let items: [[String: Any]] = clips.enumerated().map { index, _ in
            [
                "id": "q\(index + 1)", "kind": "singleChoice", "prompt": "Question \(index + 1).",
                "points": 1, "skills": ["listening"], "choices": choices,
                "correctChoiceID": "a", "explanation": "Explanation."
            ]
        }
        let audio: [[String: Any]] = clips.map { clip in
            ["id": clip.0, "title": clip.1, "questionIDs": items.compactMap { $0["id"] as? String }]
        }
        let playback: [String: Any] = ["limit": "once", "allowPause": true, "transcript": policy]
        var section: [String: Any] = [
            "id": "listening", "title": "Listening", "kind": "listening",
            "instructions": "Listen and choose.", "items": items, "audio": audio,
            "playback": playback
        ]
        if let transcript { section["transcript"] = transcript }
        let parts: [[String: Any]] = [[
            "id": "listening", "title": "Listening", "sectionIDs": ["listening"], "minutes": 25
        ]]
        return paperJSON(id: "listening-paper", sections: [section], parts: parts,
                         exam: ["band": "cet4", "year": 2025, "month": 6, "set": "第一套"])
    }

    private func paperJSON(id: String, sections: [[String: Any]],
                           parts: [[String: Any]]? = nil, exam: [String: Any]? = nil) -> String {
        var object: [String: Any] = [
            "schemaVersion": 1, "id": id, "revision": 1, "title": id, "mode": "exam",
            "sections": sections
        ]
        if let parts { object["parts"] = parts }
        if let exam { object["exam"] = exam }
        let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return "```paper\n" + String(decoding: data, as: UTF8.self) + "\n```"
    }
}
