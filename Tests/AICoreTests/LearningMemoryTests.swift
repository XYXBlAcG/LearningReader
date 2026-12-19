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

    func testLearnerProfileBuildsInstructionAndLimits() throws {
        let empty = LearnerProfile()
        XCTAssertFalse(empty.hasContent)
        XCTAssertNil(empty.instruction)

        let profile = LearnerProfile(identity: .undergraduate, fieldOfStudy: " 计算机科学 ",
                                     purposes: [.depth, .exam], focus: " 概率论 ",
                                     detail: .balanced, note: " 希望多举反例 ")
        XCTAssertTrue(profile.hasContent)
        XCTAssertEqual(profile.fieldOfStudy, "计算机科学")
        XCTAssertEqual(profile.focus, "概率论")
        XCTAssertEqual(profile.purposes, [.exam, .depth])
        let instruction = try XCTUnwrap(profile.instruction)
        XCTAssertTrue(instruction.contains("学习身份：本科生；方向或专业：计算机科学"))
        XCTAssertTrue(instruction.contains("学习目的：备考练习、拓展理解"))
        XCTAssertTrue(instruction.contains("当前关注：概率论"))
        XCTAssertTrue(instruction.contains("讲解偏好：默认先讲清思路与关键步骤"))
        XCTAssertTrue(instruction.contains("补充说明：希望多举反例"))

        let long = LearnerProfile(fieldOfStudy: String(repeating: "甲", count: 120),
                                  focus: String(repeating: "乙", count: 220),
                                  note: String(repeating: "丙", count: 500))
        XCTAssertEqual(long.fieldOfStudy.count, LearnerProfile.fieldLimit)
        XCTAssertEqual(long.focus.count, LearnerProfile.focusLimit)
        XCTAssertEqual(long.note.count, LearnerProfile.noteLimit)
    }

    func testLearnerProfileIsInjectedBeforeContextAndRespectsToggle() throws {
        var memory = LearningMemory()
        memory.saveContext(context(courseID: "course-a", courseName: "数学分析", topic: "极限", goals: [.exam]))
        memory.instructions = "通用偏好：先问我思路"
        memory.profile = LearnerProfile(identity: .undergraduate, fieldOfStudy: "数学",
                                        purposes: [.followClass], detail: .thorough)
        XCTAssertTrue(memory.hasProfile)
        XCTAssertFalse(memory.isEmpty)
        XCTAssertTrue(memory.hasPreferences)

        let section = try XCTUnwrap(memory.learningSection(courseID: "course-a", courseName: "数学分析", topicText: "极限"))
        let profileRange = try XCTUnwrap(section.range(of: "学习者画像（由本人填写"))
        let contextRange = try XCTUnwrap(section.range(of: "适用场景"))
        let globalRange = try XCTUnwrap(section.range(of: "通用讲解偏好"))
        XCTAssertLessThan(profileRange.lowerBound, contextRange.lowerBound)
        XCTAssertLessThan(contextRange.lowerBound, globalRange.lowerBound)
        XCTAssertTrue(section.contains("学习身份：本科生；方向或专业：数学"))

        memory.useInExplanations = false
        XCTAssertNil(memory.learningSection(courseID: "course-a", courseName: "数学分析", topicText: "极限"))

        var emptyProfile = LearningMemory()
        emptyProfile.profile = LearnerProfile()
        XCTAssertFalse(emptyProfile.hasProfile)
        XCTAssertTrue(emptyProfile.isEmpty)
        XCTAssertNil(emptyProfile.learningSection(courseID: nil, courseName: nil, topicText: nil))
    }

    func testLearnerProfilePersistsAndClearsWithMemory() throws {
        var memory = LearningMemory()
        memory.profile = LearnerProfile(identity: .graduate, fieldOfStudy: "软件工程",
                                        purposes: [.depth], focus: "分布式系统", detail: .concise, note: "多举反例")
        let data = try JSONEncoder().encode(memory)
        let decoded = try JSONDecoder().decode(LearningMemory.self, from: data)
        XCTAssertEqual(decoded.profile?.identity, .graduate)
        XCTAssertEqual(decoded.profile?.fieldOfStudy, "软件工程")
        XCTAssertEqual(decoded.profile?.purposes, [.depth])
        XCTAssertEqual(decoded.profile?.detail, .concise)
        XCTAssertTrue(decoded.hasProfile)

        let legacy = #"{"notes":[],"contexts":[],"instructions":""}"#
        let migrated = try JSONDecoder().decode(LearningMemory.self, from: Data(legacy.utf8))
        XCTAssertNil(migrated.profile)
        XCTAssertTrue(migrated.isEmpty)

        memory.clear()
        XCTAssertNil(memory.profile)
        XCTAssertTrue(memory.isEmpty)
        XCTAssertFalse(memory.hasProfile)
    }
}
