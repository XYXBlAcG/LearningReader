import Foundation

public struct StudySchedule: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case englishPractice, englishPaper, mathPractice, mathPaper

        public var id: Self { self }
        public var title: String {
            switch self {
            case .englishPractice: "英语练习"
            case .englishPaper: "英语试卷"
            case .mathPractice: "数学练习"
            case .mathPaper: "数学试卷"
            }
        }
        public var mathCountRange: ClosedRange<Int> { self == .mathPractice ? 1...10 : 3...10 }
        public var isEnglish: Bool { self == .englishPractice || self == .englishPaper }
    }

    public struct Occurrence: Equatable, Sendable {
        public let key: String
        public let date: Date
    }

    public enum MathQuestionKind: String, Codable, CaseIterable, Identifiable, Sendable {
        case singleChoice, multipleChoice, fillIn, solution, proof

        public var id: Self { self }

        public var title: String {
            switch self {
            case .singleChoice: "单选"
            case .multipleChoice: "多选"
            case .fillIn: "填空"
            case .solution: "解答"
            case .proof: "证明"
            }
        }

        public var promptConstraint: String {
            switch self {
            case .singleChoice:
                """
                本轮指定的数学题型为「单选」：每个 variant 必须按单选题输出，不能只返回通用字段。
                必须额外输出 options 与 correct，结构为 {"slotID":"输入中的原ID","type":"singleChoice","skill":"能力点","change":"相比原题改变了什么","question":"题干（不含选项）","options":["选项内容","选项内容","选项内容","选项内容"],"correct":["A"],"answer":"正确选项与关键解析或推导步骤","check":"可独立复核的检验"}。
                options 必须恰好 4 个互不相同的非空选项，按 A、B、C、D 的顺序对应数组位置；每项只写选项内容，不要带 A. / B. / C. / D.、A、 等任何标签前缀。correct 必须恰好包含 1 个标签，如 ["A"]，标签只能是 A、B、C、D。
                question 写完整题干与作答要求，不含选项；answer 写正确选项和关键解析或推导步骤；check 写可独立复核的检验。options 内部文本也遵循下面的公式排版规则。
                """
            case .multipleChoice:
                """
                本轮指定的数学题型为「多选」：每个 variant 必须按多选题输出，不能只返回通用字段。
                必须额外输出 options 与 correct，结构为 {"slotID":"输入中的原ID","type":"multipleChoice","skill":"能力点","change":"相比原题改变了什么","question":"题干（不含选项）","options":["选项内容","选项内容","选项内容","选项内容"],"correct":["A","C"],"answer":"正确选项与逐项解析","check":"可独立复核的检验"}。
                options 必须恰好 4 个互不相同的非空选项，按 A、B、C、D 的顺序对应数组位置；每项只写选项内容，不要带 A. / B. / C. / D.、A、 等任何标签前缀。correct 必须包含至少 2 个且不超过 4 个互不相同的标签，如 ["A","C"]，标签只能是 A、B、C、D。
                question 写完整题干、作答要求并注明有多项符合题目要求，不含选项；answer 写正确选项和逐项解析；check 写可独立复核的检验。options 内部文本也遵循下面的公式排版规则。
                """
            case .fillIn:
                """
                本轮指定的数学题型为「填空」：每个 variant 按通用结构（slotID、type、skill、change、question、answer、check）输出，type 为 "fillIn"，不要输出 options 或 correct。
                question 必须用「______」清楚标出要填写的空位；answer 写最终答案，有常见等价形式可一并列出；check 写可独立复核的代入或检验步骤；change 说明变式改动。answer 与 check 保持简洁。
                """
            case .solution:
                """
                本轮指定的数学题型为「解答」：每个 variant 按通用结构（slotID、type、skill、change、question、answer、check）输出，type 为 "solution"，不要输出 options 或 correct。
                question 给出完整题干、已知条件与作答要求；answer 写关键推导步骤与最终结论；check 写独立于正文推导的一步检验；change 说明变式改动。
                """
            case .proof:
                """
                本轮指定的数学题型为「证明」：每个 variant 按通用结构（slotID、type、skill、change、question、answer、check）输出，type 为 "proof"，不要输出 options 或 correct。
                question 写清已知条件、证明目标与适用范围；answer 写完整证明步骤并逐步说明依据（定义、定理或条件），不能只写结论或思路提示；check 写可复核的关键步骤或边界条件核对；change 说明变式改动。
                """
            }
        }
    }

    public enum MathDifficulty: String, CaseIterable, Identifiable, Sendable {
        case basic = "基础"
        case standard = "常规"
        case comprehensive = "综合"
        case challenge = "挑战"

        public var id: Self { self }
        public var title: String { rawValue }

        public var detail: String {
            switch self {
            case .basic: "直接套用核心概念，步骤少"
            case .standard: "标准课内题，2–3 步推导或计算"
            case .comprehensive: "多步推导，综合运用同一知识点"
            case .challenge: "跨知识点，更强推理或构造"
            }
        }

        public var promptConstraint: String {
            switch self {
            case .basic:
                "本轮的数学难度档位为「基础」：直接套用 basis 中的核心概念、定义或公式，只保留 1–2 步推理与简单运算，不设置跨知识点延伸、逆向设问或额外陷阱，确保看完题就能对应到课堂上刚学的方法。"
            case .standard:
                "本轮的数学难度档位为「常规」：按标准课内例题或习题的深度命题，围绕单一知识点需要 2–3 步推导或计算，条件完整、设问直接，适合作为日常练习或单元测验。"
            case .comprehensive:
                "本轮的数学难度档位为「综合」：需要多步推导或综合运用同一知识点下的多个性质，至少包含一步需要说明依据、分类讨论或验证条件的推理；可以结合 related 中的关联概念，但仍以课程材料为限。"
            case .challenge:
                "本轮的数学难度档位为「挑战」：要求跨知识点综合、逆向思考、构造例子或反例，或给出更强的推理与论证，可设置容易忽略的边界条件或条件变式；仍须保证课程材料中的方法足以完整求解，答案与检验步骤能逐步复核。"
            }
        }

        /// 兼容旧存档：数学任务可能与英语共用 difficulty 字段，存着“四级/六级/提高”或未知值。
        public init(legacy value: String) {
            switch value.trimmingCharacters(in: .whitespacesAndNewlines) {
            case "基础": self = .basic
            case "常规", "四级", "适中", "标准", "普通": self = .standard
            case "综合", "六级", "较难": self = .comprehensive
            case "挑战", "提高", "困难", "进阶": self = .challenge
            default: self = .standard
            }
        }
    }

    public var id: UUID
    public var courseID: String
    public var kind: Kind
    public var timeZoneID: String
    public var weekdays: Set<Int> = Set(1...7)
    public var hour = 20
    public var minute = 30
    public var enabled = true
    public var reminder = false
    public var activationDay: String? = nil
    public var scope = ""
    public var randomEnglishTheme: Bool?
    public var difficulty = "四级"
    public var count = 5
    public var englishCounts: [String: Int] = ["singleChoice": 4]
    /// 数学任务的分题型数量；nil 或空表示沿用 count 的旧开放题模式。
    public var mathCounts: [String: Int]? = nil
    public var englishOrganization: EnglishPaperOrganization?
    public var englishPersonalized: Bool?

    public init(courseID: String, kind: Kind, timeZoneID: String, id: UUID = UUID()) {
        self.courseID = courseID
        self.kind = kind
        self.timeZoneID = timeZoneID
        self.id = id
    }

    public var normalizedEnglishDifficulty: String {
        switch difficulty {
        case "适中", "常规": "四级"
        case "较难", "综合": "六级"
        case "挑战": "提高"
        default: difficulty
        }
    }

    public var mathDifficulty: MathDifficulty {
        MathDifficulty(legacy: difficulty)
    }

    public var normalizedMathDifficulty: String {
        mathDifficulty.rawValue
    }

    /// 数学任务的实际题量：配置了分题型数量时取各题型之和，否则沿用 count。
    public var resolvedMathCount: Int {
        guard let mathCounts, !mathCounts.isEmpty else { return count }
        return mathCounts.values.reduce(0, +)
    }

    /// 只保留受支持的题型键与 1...12 的有效数量。
    public var normalizedMathCounts: [MathQuestionKind: Int] {
        guard let mathCounts else { return [:] }
        var result: [MathQuestionKind: Int] = [:]
        for kind in MathQuestionKind.allCases {
            if let value = mathCounts[kind.rawValue], (1...12).contains(value) {
                result[kind] = value
            }
        }
        return result
    }

    /// 按单选、多选、填空、解答、证明顺序展开的题型列表；mathCounts 为空时返回空数组，表示旧开放题模式。
    public var mathQuestionKinds: [MathQuestionKind] {
        let counts = normalizedMathCounts
        guard !counts.isEmpty else { return [] }
        return MathQuestionKind.allCases.flatMap { kind in
            Array(repeating: kind, count: counts[kind] ?? 0)
        }
    }

    public func mathQuestionCount(for kind: MathQuestionKind) -> Int {
        normalizedMathCounts[kind] ?? 0
    }

    /// 写入某一题型的数量并同步 count 为总题量；旧任务首次调整时把当前题量视作解答题数量。
    public mutating func updateMathQuestionCount(_ value: Int, for kind: MathQuestionKind) {
        var counts = mathCounts.flatMap { $0.isEmpty ? nil : $0 }
            ?? (count > 0 ? [MathQuestionKind.solution.rawValue: count] : [:])
        if value > 0 { counts[kind.rawValue] = value } else { counts.removeValue(forKey: kind.rawValue) }
        mathCounts = counts.isEmpty ? nil : counts
        count = counts.values.reduce(0, +)
    }

    public static func mathGenerationSystemPrompt(difficulty: MathDifficulty, formulaRules: String) -> String {
        mathGenerationSystemPrompt(difficulty: difficulty, formulaRules: formulaRules, mathKind: nil)
    }

    public static func mathGenerationSystemPrompt(difficulty: MathDifficulty, formulaRules: String,
                                                  mathKind: MathQuestionKind?) -> String {
        """
        你在为知序生成一道数学新题。本轮 targets 只有一题，逐字保留 slotID，只输出一个 variants 元素。
        \(difficulty.promptConstraint)
        以上难度档位必须落实在 change 与 question 的复杂度上，并相应调整 answer 与 check 的深度；难度只调节任务复杂度与推理跨度，不改变输出 JSON 结构，也不得超出输入课程材料范围。
        只使用输入中的课程题、解答、章节摘录与卡点作为命题依据；strengthen 用新的对象或问题结构检验同一方法，transfer 改变条件、表示或求解方向并说明原方法在哪些条件下仍适用，synthesis 结合 basis 与 related 的两个知识点，难度以课程为限。
        若 basis.target 给出学习者的具体卡点（obstacle、firstStep、hintLevel、error、reflection），要把 change 设计成直接针对这个卡点的台阶或变式：concept 先澄清条件或概念辨析，method 换一个能识别该方法的问题结构，reasoning 补一段关键推导，calculation 设计容易出错的运算，verification 要求独立检验或严谨表达。不要照抄 reflection 原文作为题面。
        禁止复用原题、只换常数、只换记号或与 alreadyAsked 重复；给齐已知条件和作答要求。
        answer 写关键步骤与结论，能核对即可，不写长篇讲解；check 只写一步可独立复核的检验。
        回复必须是一个 JSON 对象，不要代码围栏、不要任何解释性文字，整体结构为：
        {"variants":[{"slotID":"输入中的原ID","skill":"能力点","change":"相比原题改变了什么","question":"题目","answer":"参考答案","check":"检验步骤"}]}
        下面这些排版规则只约束 question、answer、check 三个字段内部的文本，不改变外层必须是 JSON 这一要求：
        """ + formulaRules + (mathKind.map(Self.kindRules) ?? "")
    }

    private static func kindRules(_ kind: MathQuestionKind) -> String {
        """

        \(kind.promptConstraint)
        本轮 targets 中每道题的 mathKind 字段指定该题题型（可用值：singleChoice、multipleChoice、fillIn、solution、proof）。若指定了题型，每个 variant 必须额外包含 type 字段，值必须等于该题 targets 中的 mathKind，且必须遵守对应题型约束；未指定 mathKind 的题目保持原有开放题结构。
        """
    }

    public var isValid: Bool {
        let supported = Set(["singleChoice", "bankChoice", "textEntry", "translation", "writing", "readingResponse"])
        guard !courseID.isEmpty, calendar != nil else { return false }
        if kind.isEnglish {
            return !englishCounts.isEmpty && englishCounts.allSatisfy { supported.contains($0.key) && (1...12).contains($0.value) }
                && englishCounts.values.reduce(0, +) <= 30
        }
        if let mathCounts, !mathCounts.isEmpty {
            let keys = Set(MathQuestionKind.allCases.map(\.rawValue))
            let validEntries = mathCounts.allSatisfy { keys.contains($0.key) && (1...12).contains($0.value) }
            let total = mathCounts.values.reduce(0, +)
            return validEntries && kind.mathCountRange.contains(total)
        }
        return kind.mathCountRange.contains(count)
    }

    public func dayKey(_ date: Date) -> String? {
        calendar.map { key(date, calendar: $0) }
    }

    public func occurrence(at now: Date) -> Occurrence? {
        guard enabled, let calendar else { return nil }
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: calendar.startOfDay(for: now)),
                  weekdays.contains(calendar.component(.weekday, from: day)),
                  let date = time(on: day, calendar: calendar), date <= now else { continue }
            let dayKey = key(day, calendar: calendar)
            if let activationDay, dayKey < activationDay { return nil }
            return .init(key: dayKey, date: date)
        }
        return nil
    }

    public func nextDate(after now: Date) -> Date? {
        guard enabled, let calendar else { return nil }
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)),
                  weekdays.contains(calendar.component(.weekday, from: day)),
                  let date = time(on: day, calendar: calendar), date > now else { continue }
            return date
        }
        return nil
    }

    init(legacy: LegacyWeeklyPracticeTask) {
        self.init(courseID: legacy.courseID, kind: .mathPaper, timeZoneID: legacy.timeZoneID, id: legacy.id)
        weekdays = [legacy.schedule?.weekday ?? 1]
        hour = legacy.schedule?.hour ?? 0
        minute = legacy.schedule?.minute ?? 0
        enabled = legacy.enabled
        reminder = legacy.reminder == true
        count = legacy.count
        activationDay = legacy.firstWeek.flatMap { legacyDay($0) }
    }

    func legacyDay(_ week: String) -> String? {
        guard let calendar, let weekday = weekdays.first else { return nil }
        let fields = week.split(separator: "-").compactMap { Int($0) }
        guard fields.count == 3,
              let start = calendar.date(from: .init(year: fields[0], month: fields[1], day: fields[2])),
              let day = calendar.date(byAdding: .day, value: weekday - 1, to: start) else { return nil }
        return key(day, calendar: calendar)
    }

    private var calendar: Calendar? {
        guard let zone = TimeZone(identifier: timeZoneID), !weekdays.isEmpty,
              weekdays.isSubset(of: Set(1...7)), (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        var result = Calendar(identifier: .gregorian)
        result.timeZone = zone
        return result
    }

    private func time(on day: Date, calendar: Calendar) -> Date? {
        guard let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day,
                                       matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward),
              calendar.isDate(date, inSameDayAs: day) else { return nil }
        return date
    }

    private func key(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
