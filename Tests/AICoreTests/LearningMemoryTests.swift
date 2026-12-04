import XCTest
@testable import AICore

final class LearningMemoryTests: XCTestCase {
    private func note(_ summary: String, kind: LearnerNoteKind = .conceptGap,
                      course: String? = nil, topic: String? = nil,
                      confidence: LearnerNote.Confidence = .provisional,
                      occurrences: Int = 1) -> LearnerNote {
        LearnerNote(kind: kind, summary: summary, courseName: course, topic: topic,
                    confidence: confidence, occurrences: occurrences)
    }

    private func context(courseID: String? = nil, courseName: String = "所有课程", topic: String = "",
                         goals: [ExplanationGoal] = [.followClass]) -> ExplanationContext {
        ExplanationContext(courseID: courseID, courseName: courseName, topic: topic, goals: goals)
    }

    func testMergingDedupesNormalizedSummaryAndRaisesConfidence() {
        var memory = LearningMemory()
        memory.add(note("换元前不先看区间端点", course: "数学分析"))
        let merged = memory.merging([
            .init(kind: .conceptGap, summary: "换元前不先看区间端点！", detail: "定积分换元时漏查定义域", confidence: .confirmed)
        ])
        XCTAssertEqual(merged.profile.activeNotes.count, 1)
        XCTAssertEqual(merged.changed, 1)
        let stored = merged.profile.activeNotes[0]
        XCTAssertEqual(stored.occurrences, 2)
        XCTAssertEqual(stored.confidence, .confirmed)
        XCTAssertEqual(stored.detail, "定积分换元时漏查定义域")
    }

    func testConsolidationRunsOncePerDayAndRespectsToggle() {
        var memory = LearningMemory()
        let now = Date()
        XCTAssertTrue(memory.shouldConsolidate(now: now))
        memory.consolidate([.init(kind: .strategy, summary: "先写目标再逆推")], now: now)
        XCTAssertFalse(memory.shouldConsolidate(now: now.addingTimeInterval(60)))
        XCTAssertEqual(memory.consolidationCount, 1)
        XCTAssertEqual(memory.activeNotes.count, 1)
        XCTAssertTrue(memory.shouldConsolidate(now: now.addingTimeInterval(2 * 86_400)))
        memory.autoConsolidate = false
        XCTAssertFalse(memory.shouldConsolidate(now: now.addingTimeInterval(3 * 86_400)))
    }

    func testContextMatchingPrefersCourseAndTopic() {
        var memory = LearningMemory()
        memory.saveContext(context(courseName: "所有课程", goals: [.foundation]))
        memory.saveContext(context(courseID: "course-a", courseName: "习概", goals: [.followClass]))
        memory.saveContext(context(courseID: "course-a", courseName: "习概", topic: "认识论", goals: [.exam]))
        let matched = memory.matchingContext(courseID: "course-a", topicText: "认识论 第二章")
        XCTAssertEqual(matched?.topic, "认识论")
        XCTAssertEqual(memory.matchingContext(courseID: "course-b", topicText: "认识论")?.courseID, nil)
        XCTAssertEqual(memory.contexts.count, 3)
    }

    func testLearningSectionCombinesPreferenceAndEvidence() {
        var memory = LearningMemory()
        memory.saveContext(context(courseID: "course-a", courseName: "习概", topic: "认识论", goals: [.exam]))
        memory.add(note("易混概念：实践与认识", kind: .conceptGap, course: "习概", topic: "认识论"))
        let section = memory.learningSection(courseID: "course-a", courseName: "习概", topicText: "认识论")
        XCTAssertNotNil(section)
        XCTAssertTrue(section?.contains("适用场景") == true)
        XCTAssertTrue(section?.contains("备考练习") == true)
        XCTAssertTrue(section?.contains("易混概念：实践与认识") == true)
        XCTAssertTrue(section?.contains("不要复述") == true)
        memory.useInExplanations = false
        XCTAssertNil(memory.learningSection(courseID: "course-a", courseName: "习概", topicText: "认识论"))
    }

    func testInstructionsAreScopedAndLimited() {
        var memory = LearningMemory()
        XCTAssertNil(memory.validatedInstructions)
        memory.instructions = "  先让我自己写一步  "
        XCTAssertEqual(memory.validatedInstructions, "先让我自己写一步")
        memory.instructions = String(repeating: "长", count: LearningMemory.instructionLimit + 50)
        XCTAssertEqual(memory.validatedInstructions?.count, LearningMemory.instructionLimit)
        XCTAssertNotNil(memory.learningSection(courseID: nil, courseName: nil, topicText: nil))
    }

    func testConditionsSurviveMergeAndPausedNotesStayOutOfPrompt() {
        var memory = LearningMemory()
        let merged = memory.merging([
            .init(kind: .strength, summary: "作者目的题较稳", conditions: "中等难度阅读", confidence: .confirmed),
            .init(kind: .conceptGap, summary: "词汇搭配薄弱", conditions: "词汇未复习完之前暂缓")
        ])
        memory = merged.profile
        XCTAssertEqual(memory.activeNotes.count, 2)
        let strength = memory.activeNotes.first { $0.summary == "作者目的题较稳" }
        XCTAssertEqual(strength?.conditions, "中等难度阅读")
        let section = memory.learningSection(courseID: nil, courseName: nil, topicText: nil)
        XCTAssertTrue(section?.contains("适用条件：中等难度阅读") == true)
        var paused = memory
        paused.notes[1].paused = true
        XCTAssertFalse(paused.learningSection(courseID: nil, courseName: nil, topicText: nil)?.contains("词汇搭配薄弱") == true)
    }

    func testCollectionSettingsPersistAndGateCourses() throws {
        var memory = LearningMemory()
        memory.collectEnglish = false
        memory.excludedCourseIDs = ["course-a"]
        XCTAssertTrue(memory.collects(courseID: "course-b"))
        XCTAssertFalse(memory.collects(courseID: "course-a"))
        let data = try JSONEncoder().encode(memory)
        let decoded = try JSONDecoder().decode(LearningMemory.self, from: data)
        XCTAssertFalse(decoded.collectEnglish)
        XCTAssertEqual(decoded.excludedCourseIDs, ["course-a"])
    }

    func testTextImportPromptRequiresConditions() {
        XCTAssertTrue(AIPrompts.learningFromText.contains("conditions"))
        XCTAssertTrue(AIPrompts.learningFromText.contains("适用条件") || AIPrompts.learningFromText.contains("成立的条件"))
        XCTAssertTrue(AIPrompts.learningFromText.contains("不要"))
    }

    func testStoreRoundTripsAndMigratesLegacyProfileKeys() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("memory.json")
        let store = LearningMemoryStore(url: url)
        var memory = LearningMemory()
        memory.add(note("第一条观察", kind: .strategy))
        memory.saveContext(context(courseID: "a", courseName: "甲"))
        memory.autoConsolidate = false
        memory.consolidationCount = 3
        try store.save(memory)
        let loaded = try store.load()
        XCTAssertEqual(loaded.activeNotes.first?.summary, "第一条观察")
        XCTAssertEqual(loaded.contexts.first?.courseName, "甲")
        XCTAssertFalse(loaded.autoConsolidate)
        XCTAssertEqual(loaded.consolidationCount, 3)

        let legacy = #"{"notes":[],"autoExtract":false,"lastExtractedAt":null,"extractionCount":5}"#
        let migrated = try JSONDecoder().decode(LearningMemory.self, from: Data(legacy.utf8))
        XCTAssertFalse(migrated.autoConsolidate)
        XCTAssertEqual(migrated.consolidationCount, 5)
    }

    func testConsolidationPromptConstrainsObservations() {
        XCTAssertTrue(AIPrompts.learningConsolidation.contains("每天一次"))
        XCTAssertTrue(AIPrompts.learningConsolidation.contains("最多输出 8 条"))
        XCTAssertTrue(AIPrompts.learningConsolidation.contains("不要记录寒暄"))
    }

    func testMemoryIsInjectedIntoSystemPrompt() {
        let prompt = AIPrompts.system(settings: AISettings(), image: false, learningMemory: "学习者档案：先给提示")
        XCTAssertTrue(prompt.contains("先给提示"))
        XCTAssertTrue(prompt.contains("只调整讲解方式"))
        XCTAssertFalse(AIPrompts.system(settings: AISettings(), image: false).contains("先给提示"))
    }
}
