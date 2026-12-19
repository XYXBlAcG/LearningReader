import XCTest
@testable import PracticeCore

final class StudyScheduleDifficultyTests: XCTestCase {
    func testMathDifficultyResolvesLegacyEnglishLabelsAndUnknownValues() {
        var schedule = StudySchedule(courseID: "math", kind: .mathPaper, timeZoneID: "UTC")
        // 共用的 difficulty 默认值保持不变，数学按自己的档位归一化。
        XCTAssertEqual(schedule.difficulty, "四级")
        XCTAssertEqual(schedule.mathDifficulty, .standard)
        XCTAssertEqual(schedule.normalizedMathDifficulty, "常规")

        let cases: [(String, StudySchedule.MathDifficulty, String)] = [
            ("基础", .basic, "基础"),
            ("四级", .standard, "常规"),
            ("适中", .standard, "常规"),
            ("常规", .standard, "常规"),
            ("六级", .comprehensive, "综合"),
            ("较难", .comprehensive, "综合"),
            ("综合", .comprehensive, "综合"),
            ("提高", .challenge, "挑战"),
            ("挑战", .challenge, "挑战"),
            (" 六级 ", .comprehensive, "综合"),
            ("未知档位", .standard, "常规"),
            ("", .standard, "常规")
        ]
        for (raw, level, normalized) in cases {
            schedule.difficulty = raw
            XCTAssertEqual(schedule.mathDifficulty, level, "raw=\(raw)")
            XCTAssertEqual(schedule.normalizedMathDifficulty, normalized, "raw=\(raw)")
        }
    }

    func testMathDifficultyConstraintsAndDetailsAreConcreteAndDistinct() {
        let levels = StudySchedule.MathDifficulty.allCases
        XCTAssertEqual(levels.map(\.title), ["基础", "常规", "综合", "挑战"])
        XCTAssertEqual(Set(levels.map(\.detail)).count, levels.count)
        XCTAssertEqual(Set(levels.map(\.promptConstraint)).count, levels.count)
        XCTAssertTrue(levels.allSatisfy { !$0.detail.isEmpty && $0.promptConstraint.contains($0.title) })

        XCTAssertTrue(StudySchedule.MathDifficulty.basic.promptConstraint.contains("1–2 步"))
        XCTAssertTrue(StudySchedule.MathDifficulty.standard.promptConstraint.contains("2–3 步"))
        XCTAssertTrue(StudySchedule.MathDifficulty.comprehensive.promptConstraint.contains("多步推导"))
        XCTAssertTrue(StudySchedule.MathDifficulty.challenge.promptConstraint.contains("跨知识点"))
        XCTAssertTrue(StudySchedule.MathDifficulty.challenge.promptConstraint.contains("反例"))
    }

    func testMathGenerationSystemPromptEmbedsResolvedDifficultyConstraint() {
        var schedule = StudySchedule(courseID: "math", kind: .mathPaper, timeZoneID: "UTC")
        let formulas = "FORMULA_RULES_SENTINEL"
        var prompts: [String] = []
        for raw in ["基础", "四级", "六级", "提高"] {
            schedule.difficulty = raw
            let prompt = StudySchedule.mathGenerationSystemPrompt(difficulty: schedule.mathDifficulty,
                                                                  formulaRules: formulas)
            XCTAssertTrue(prompt.contains(schedule.mathDifficulty.promptConstraint), "raw=\(raw)")
            XCTAssertTrue(prompt.contains("variants"), "raw=\(raw)")
            XCTAssertTrue(prompt.contains(formulas), "raw=\(raw)")
            prompts.append(prompt)
        }
        XCTAssertEqual(Set(prompts).count, 4)
        // 旧数学档位“六级”应推导为“综合”的约束，而不是把英语标签直接交给模型。
        XCTAssertTrue(prompts[2].contains("本轮的数学难度档位为「综合」"))
        XCTAssertFalse(prompts[2].contains("本轮的数学难度档位为「六级」"))
        XCTAssertTrue(prompts[0].contains("本轮的数学难度档位为「基础」"))
        XCTAssertTrue(prompts[3].contains("本轮的数学难度档位为「挑战」"))

        schedule.difficulty = "未知档位"
        let fallback = StudySchedule.mathGenerationSystemPrompt(difficulty: schedule.mathDifficulty,
                                                                formulaRules: formulas)
        XCTAssertTrue(fallback.contains(StudySchedule.MathDifficulty.standard.promptConstraint))
    }

    func testEnglishDifficultyNormalizationAndLegacyAliasesStayCompatible() {
        var schedule = StudySchedule(courseID: "english", kind: .englishPaper, timeZoneID: "UTC")
        for raw in ["基础", "四级", "六级", "提高"] {
            schedule.difficulty = raw
            XCTAssertEqual(schedule.normalizedEnglishDifficulty, raw)
        }
        schedule.difficulty = "适中"
        XCTAssertEqual(schedule.normalizedEnglishDifficulty, "四级")
        schedule.difficulty = "较难"
        XCTAssertEqual(schedule.normalizedEnglishDifficulty, "六级")
        schedule.difficulty = "未知档位"
        XCTAssertEqual(schedule.normalizedEnglishDifficulty, "未知档位")

        // 数学档位切换回英语任务时也能落到现有英语选项上。
        schedule.difficulty = "常规"
        XCTAssertEqual(schedule.normalizedEnglishDifficulty, "四级")
        schedule.difficulty = "综合"
        XCTAssertEqual(schedule.normalizedEnglishDifficulty, "六级")
        schedule.difficulty = "挑战"
        XCTAssertEqual(schedule.normalizedEnglishDifficulty, "提高")
    }

    func testOldWeeklyJSONWithSharedDifficultyStillDecodesAndNormalizes() throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("weekly.json")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let json = """
        {"schedules":[{"id":"11111111-1111-1111-1111-111111111111","courseID":"math","kind":"mathPaper",
        "timeZoneID":"Asia/Shanghai","weekdays":[1,2,3,4,5,6,7],"hour":20,"minute":30,"enabled":true,
        "reminder":false,"scope":"","difficulty":"六级","count":5,"englishCounts":{"singleChoice":4}}],"runs":[]}
        """
        try XCTUnwrap(json.data(using: .utf8)).write(to: url)

        let store = try WeeklyPracticeStore(url: url)
        let legacy = try XCTUnwrap(store.schedules.first)
        XCTAssertEqual(legacy.difficulty, "六级")
        XCTAssertEqual(legacy.mathDifficulty, .comprehensive)
        XCTAssertEqual(legacy.normalizedMathDifficulty, "综合")
        XCTAssertTrue(legacy.isValid)

        let roundTrip = try JSONDecoder().decode(StudySchedule.self, from: JSONEncoder().encode(legacy))
        XCTAssertEqual(roundTrip, legacy)
        XCTAssertEqual(roundTrip.normalizedMathDifficulty, "综合")
    }

    func testOldMathRunSnapshotDifficultyFallsBackSafely() throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("weekly.json")
        let store = try WeeklyPracticeStore(url: url)
        var schedule = StudySchedule(courseID: "math", kind: .mathPaper, timeZoneID: "UTC")
        schedule.difficulty = "六级"
        try store.configure(schedule)
        let run = try XCTUnwrap(store.begin(schedule: schedule, day: "2026-11-22", automatic: false))
        let snapshot = try XCTUnwrap(run.schedule)
        XCTAssertEqual(snapshot.normalizedMathDifficulty, "综合")

        schedule.difficulty = "未知档位"
        try store.configure(schedule)
        let updated = try XCTUnwrap(store.schedules.first)
        XCTAssertEqual(updated.difficulty, "未知档位")
        XCTAssertEqual(updated.normalizedMathDifficulty, "常规")
        XCTAssertTrue(updated.isValid)
    }

    func testMathQuestionKindMetadataAndMathCountHelpers() {
        let kinds = StudySchedule.MathQuestionKind.allCases
        XCTAssertEqual(kinds.map(\.rawValue), ["singleChoice", "multipleChoice", "fillIn", "solution", "proof"])
        XCTAssertEqual(kinds.map(\.title), ["单选", "多选", "填空", "解答", "证明"])

        var schedule = StudySchedule(courseID: "math", kind: .mathPaper, timeZoneID: "UTC")
        XCTAssertNil(schedule.mathCounts)
        XCTAssertEqual(schedule.resolvedMathCount, 5)
        XCTAssertTrue(schedule.mathQuestionKinds.isEmpty)
        XCTAssertTrue(schedule.normalizedMathCounts.isEmpty)
        XCTAssertTrue(schedule.isValid)

        schedule.mathCounts = ["proof": 1, "singleChoice": 2, "multipleChoice": 1, "fillIn": 1, "solution": 1]
        XCTAssertEqual(schedule.resolvedMathCount, 6)
        XCTAssertEqual(schedule.mathQuestionKinds, [.singleChoice, .singleChoice, .multipleChoice, .fillIn, .solution, .proof])
        XCTAssertEqual(schedule.mathQuestionCount(for: .singleChoice), 2)
        XCTAssertEqual(schedule.normalizedMathCounts[.proof], 1)
        XCTAssertTrue(schedule.isValid)

        schedule.mathCounts = nil
        schedule.count = 2
        XCTAssertFalse(schedule.isValid)
        schedule.kind = .mathPractice
        XCTAssertTrue(schedule.isValid)
        schedule.count = 11
        XCTAssertFalse(schedule.isValid)
    }

    func testMathCountsValidationRejectsInvalidKeysValuesAndTotals() {
        var schedule = StudySchedule(courseID: "math", kind: .mathPaper, timeZoneID: "UTC")
        XCTAssertTrue(schedule.isValid)
        schedule.mathCounts = [:]
        XCTAssertTrue(schedule.isValid)

        let invalidCases: [[String: Int]] = [
            ["unknown": 3],
            ["singleChoice": 0],
            ["singleChoice": 13],
            ["singleChoice": 1, "proof": 1],
            ["singleChoice": 6, "proof": 5],
            ["singleChoice": 2, "unknown": 1]
        ]
        for counts in invalidCases {
            schedule.mathCounts = counts
            XCTAssertFalse(schedule.isValid, "counts=\(counts)")
        }
        schedule.mathCounts = ["singleChoice": 5, "proof": 5]
        XCTAssertTrue(schedule.isValid)
        schedule.kind = .mathPractice
        schedule.mathCounts = ["fillIn": 1]
        XCTAssertTrue(schedule.isValid)
        schedule.mathCounts = ["fillIn": 11]
        XCTAssertFalse(schedule.isValid)
    }

    func testUpdateMathQuestionCountSyncsTotalAndKeepsLegacyFallback() {
        var legacy = StudySchedule(courseID: "math", kind: .mathPaper, timeZoneID: "UTC")
        legacy.count = 4
        legacy.updateMathQuestionCount(1, for: .singleChoice)
        XCTAssertEqual(legacy.mathCounts, ["solution": 4, "singleChoice": 1] as [String: Int])
        XCTAssertEqual(legacy.count, 5)
        XCTAssertEqual(legacy.resolvedMathCount, 5)
        XCTAssertTrue(legacy.isValid)

        legacy.updateMathQuestionCount(0, for: .solution)
        XCTAssertEqual(legacy.mathCounts, ["singleChoice": 1] as [String: Int])
        XCTAssertEqual(legacy.count, 1)
        XCTAssertFalse(legacy.isValid)

        legacy.updateMathQuestionCount(0, for: .singleChoice)
        XCTAssertNil(legacy.mathCounts)
        XCTAssertEqual(legacy.count, 0)
        XCTAssertFalse(legacy.isValid)
    }

    func testMathCountsCodableRoundTripAndLegacyScheduleDefaultsNil() throws {
        var schedule = StudySchedule(courseID: "math", kind: .mathPaper, timeZoneID: "UTC")
        schedule.mathCounts = ["singleChoice": 2, "multipleChoice": 1, "proof": 1]
        schedule.count = schedule.resolvedMathCount
        let decoded = try JSONDecoder().decode(StudySchedule.self, from: JSONEncoder().encode(schedule))
        XCTAssertEqual(decoded, schedule)
        XCTAssertEqual(decoded.mathCounts, ["singleChoice": 2, "multipleChoice": 1, "proof": 1] as [String: Int])
        XCTAssertEqual(decoded.resolvedMathCount, 4)
        XCTAssertEqual(decoded.mathQuestionKinds, [.singleChoice, .singleChoice, .multipleChoice, .proof])

        let legacy = """
        {"id":"11111111-1111-1111-1111-111111111111","courseID":"math","kind":"mathPaper",
        "timeZoneID":"UTC","weekdays":[1,2,3,4,5,6,7],"hour":20,"minute":30,"enabled":true,
        "reminder":false,"scope":"","difficulty":"常规","count":5,"englishCounts":{"singleChoice":4}}
        """
        let old = try JSONDecoder().decode(StudySchedule.self, from: Data(legacy.utf8))
        XCTAssertNil(old.mathCounts)
        XCTAssertEqual(old.resolvedMathCount, 5)
        XCTAssertTrue(old.mathQuestionKinds.isEmpty)
        XCTAssertTrue(old.isValid)
    }

    func testMathGenerationSystemPromptAddsKindConstraintsAndKeepsLegacySignature() {
        let formulas = "FORMULA_RULES_SENTINEL"
        let legacy = StudySchedule.mathGenerationSystemPrompt(difficulty: .standard, formulaRules: formulas)
        XCTAssertFalse(legacy.contains("本轮指定的数学题型"))
        XCTAssertTrue(legacy.contains(formulas))

        for kind in StudySchedule.MathQuestionKind.allCases {
            let prompt = StudySchedule.mathGenerationSystemPrompt(difficulty: .standard, formulaRules: formulas,
                                                                  mathKind: kind)
            XCTAssertTrue(prompt.contains("本轮指定的数学题型为「\(kind.title)」"), "kind=\(kind.rawValue)")
            XCTAssertTrue(prompt.contains(kind.rawValue), "kind=\(kind.rawValue)")
            XCTAssertTrue(prompt.contains(formulas))
            XCTAssertTrue(prompt.contains("type"))
        }
        let single = StudySchedule.mathGenerationSystemPrompt(difficulty: .standard, formulaRules: formulas,
                                                              mathKind: .singleChoice)
        XCTAssertTrue(single.contains("options"))
        XCTAssertTrue(single.contains("correct"))
        XCTAssertTrue(single.contains("恰好 4 个"))
        let multiple = StudySchedule.mathGenerationSystemPrompt(difficulty: .standard, formulaRules: formulas,
                                                                mathKind: .multipleChoice)
        XCTAssertTrue(multiple.contains("至少 2 个"))
        let proof = StudySchedule.mathGenerationSystemPrompt(difficulty: .standard, formulaRules: formulas,
                                                             mathKind: .proof)
        XCTAssertTrue(proof.contains("完整证明步骤"))
        XCTAssertTrue(proof.contains("依据"))
    }
}
