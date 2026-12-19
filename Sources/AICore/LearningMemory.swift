import Foundation

public enum ExplanationGoal: String, Codable, CaseIterable, Sendable {
    case followClass, exam, foundation, depth, homework

    public var title: String {
        switch self {
        case .followClass: "跟上课堂"
        case .exam: "备考练习"
        case .foundation: "打牢基础"
        case .depth: "拓展理解"
        case .homework: "完成作业"
        }
    }

    public var symbol: String {
        switch self {
        case .followClass: "book.closed"
        case .exam: "target"
        case .foundation: "square.stack.3d.up"
        case .depth: "sparkles"
        case .homework: "checkmark.seal"
        }
    }

    var instruction: String {
        switch self {
        case .followClass: "优先对齐课堂进度与教材顺序，补上本节需要的前置知识。"
        case .exam: "按考试常见题型组织方法，指出易错点与限时作答时最值得写出的步骤。"
        case .foundation: "先把定义、条件和最小例子讲透，再进入推导与练习。"
        case .depth: "在掌握基础后补充不同视角、推广与适用边界。"
        case .homework: "先定位卡住的那一步，再给可独立写出作业的完整过程。"
        }
    }
}

public enum ExplanationLevel: String, Codable, CaseIterable, Sendable {
    case new, practicing, advanced

    public var title: String {
        switch self {
        case .new: "刚接触"
        case .practicing: "会做基础题"
        case .advanced: "想挑战综合题"
        }
    }

    var instruction: String {
        switch self {
        case .new: "按第一次接触这块内容来解释，先建立直观图像。"
        case .practicing: "默认我已理解定义，重点补方法和常见变式。"
        case .advanced: "减少基础铺垫，直接讨论综合应用、反例和边界条件。"
        }
    }
}

public enum ExplanationDetail: String, Codable, CaseIterable, Sendable {
    case outline, keySteps, complete

    public var title: String {
        switch self {
        case .outline: "先看思路"
        case .keySteps: "关键推导"
        case .complete: "完整推导"
        }
    }

    public var humanitiesTitle: String {
        switch self {
        case .outline: "先看要点"
        case .keySteps: "要点加依据"
        case .complete: "完整解释与例子"
        }
    }

    var humanitiesInstruction: String {
        switch self {
        case .outline: "先给核心观点和最必要的考点。"
        case .keySteps: "讲明核心观点、它的依据和适用语境。"
        case .complete: "完整说明概念、依据、脉络和例子，收尾给出可复习的要点。"
        }
    }

    var instruction: String {
        switch self {
        case .outline: "先用几句话说清解题主线，不一次性展开所有计算。"
        case .keySteps: "展开关键推导与依据，省略纯机械的重复运算。"
        case .complete: "给出可以独立作为答卷的完整严谨过程。"
        }
    }
}

public enum ExplanationHint: String, Codable, CaseIterable, Sendable {
    case nudge, guided, answer

    public var title: String {
        switch self {
        case .nudge: "先给一点提示"
        case .guided: "带我一步一步做"
        case .answer: "直接讲完整解法"
        }
    }

    var instruction: String {
        switch self {
        case .nudge: "我卡住时先给最小必要提示，让我先自己试一步。"
        case .guided: "我卡住时把下一步拆小，先确认我理解再继续。"
        case .answer: "我卡住时直接给出完整解法，再指出关键节点。"
        }
    }
}

public enum ExplanationApproach: String, Codable, CaseIterable, Sendable {
    case examples, definitions, connections

    public var title: String {
        switch self {
        case .examples: "先看一个具体例子"
        case .definitions: "先解释关键概念"
        case .connections: "先联系已经学过的内容"
        }
    }

    var instruction: String {
        switch self {
        case .examples: "讲解从一个贴近当前内容的具体例子开始，再提炼概念。"
        case .definitions: "先解释关键概念的含义和适用条件，再进入例子。"
        case .connections: "先联系当前课程已学的内容，再解释新知识。"
        }
    }
}

public enum ExplanationHumanitiesFocus: String, Codable, CaseIterable, Sendable {
    case concepts, choiceAnalysis, shortAnswer, compareViews

    public var title: String {
        switch self {
        case .concepts: "梳理概念与原文依据"
        case .choiceAnalysis: "辨析易混选项"
        case .shortAnswer: "整理简答和论述提纲"
        case .compareViews: "对比观点与适用语境"
        }
    }

    var instruction: String {
        switch self {
        case .concepts: "先解释核心概念，结合实际提供的课程材料指出依据，并区分材料原文和自己的归纳。"
        case .choiceAnalysis: "标出题干限定词，逐项解释选项，指出混淆的概念或偷换的条件。"
        case .shortAnswer: "按观点、依据和例子整理简答或论述提纲，说明每个要点在回答什么。"
        case .compareViews: "用一致的维度对比观点、语境与适用范围，区分相似表述和实质差别。"
        }
    }
}

public struct ExplanationContext: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var courseID: String?
    public var courseName: String
    public var topic: String
    public var goals: [ExplanationGoal]
    public var level: ExplanationLevel
    public var detail: ExplanationDetail
    public var hint: ExplanationHint
    public var note: String
    public var approach: ExplanationApproach?
    public var editedInstruction: String?
    public var humanitiesFocus: [ExplanationHumanitiesFocus]?

    public init(id: UUID = UUID(), courseID: String? = nil, courseName: String = "所有课程",
                topic: String = "", goals: [ExplanationGoal] = [.followClass],
                level: ExplanationLevel = .practicing,
                detail: ExplanationDetail = .keySteps, hint: ExplanationHint = .nudge, note: String = "",
                approach: ExplanationApproach? = nil, editedInstruction: String? = nil,
                humanitiesFocus: [ExplanationHumanitiesFocus]? = nil) {
        self.id = id
        self.courseID = courseID
        self.courseName = courseName
        self.topic = topic
        self.goals = goals
        self.level = level
        self.detail = detail
        self.hint = hint
        self.note = note
        self.approach = approach
        self.editedInstruction = editedInstruction
        self.humanitiesFocus = humanitiesFocus
    }

    public var scopeTitle: String {
        let course = courseName.trimmingCharacters(in: .whitespacesAndNewlines)
        let topic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        if topic.isEmpty { return course.isEmpty ? "所有课程" : course }
        return (course.isEmpty || course == "所有课程" ? "" : course + "：") + topic
    }

    public func matchScore(courseID: String?, topicText: String?) -> Int {
        if let expected = courseID, let actual = self.courseID, expected != actual { return -1 }
        var score = 0
        if let actual = self.courseID {
            guard actual == courseID else { return -1 }
            score += 4
        } else {
            score += 1
        }
        let keyword = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        if keyword.isEmpty {
            score += 1
        } else {
            let haystack = (topicText ?? "").lowercased()
            guard haystack.contains(keyword.lowercased()) else { return -1 }
            score += 3
        }
        return score
    }

    private enum CodingKeys: String, CodingKey {
        case id, courseID, courseName, topic, goals, level, detail, hint, approach, editedInstruction, humanitiesFocus, note
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        courseID = try values.decodeIfPresent(String.self, forKey: .courseID)
        courseName = try values.decodeIfPresent(String.self, forKey: .courseName) ?? "所有课程"
        topic = try values.decodeIfPresent(String.self, forKey: .topic) ?? ""
        goals = try values.decodeIfPresent([ExplanationGoal].self, forKey: .goals) ?? [.followClass]
        level = try values.decodeIfPresent(ExplanationLevel.self, forKey: .level) ?? .practicing
        detail = try values.decodeIfPresent(ExplanationDetail.self, forKey: .detail) ?? .keySteps
        hint = try values.decodeIfPresent(ExplanationHint.self, forKey: .hint) ?? .nudge
        approach = try values.decodeIfPresent(ExplanationApproach.self, forKey: .approach)
        editedInstruction = try values.decodeIfPresent(String.self, forKey: .editedInstruction)
        humanitiesFocus = try values.decodeIfPresent([ExplanationHumanitiesFocus].self, forKey: .humanitiesFocus)
        note = try values.decodeIfPresent(String.self, forKey: .note) ?? ""
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encodeIfPresent(courseID, forKey: .courseID)
        try values.encode(courseName, forKey: .courseName)
        try values.encode(topic, forKey: .topic)
        try values.encode(goals, forKey: .goals)
        try values.encode(level, forKey: .level)
        try values.encode(detail, forKey: .detail)
        try values.encode(hint, forKey: .hint)
        try values.encodeIfPresent(approach, forKey: .approach)
        try values.encodeIfPresent(editedInstruction, forKey: .editedInstruction)
        try values.encodeIfPresent(humanitiesFocus, forKey: .humanitiesFocus)
        try values.encode(note, forKey: .note)
    }

    public var instruction: String {
        if let edited = editedInstruction?.trimmingCharacters(in: .whitespacesAndNewlines), !edited.isEmpty {
            return String(edited.prefix(LearningMemory.instructionLimit))
        }
        var parts: [String]
        if let humanitiesFocus {
            parts = ["以人文社科课程的方式讲解。", detail.humanitiesInstruction]
            if !goals.isEmpty { parts.append("当前学习目标：" + goals.map(\.title).joined(separator: "、") + "。") }
            parts += humanitiesFocus.map(\.instruction)
        } else {
            var lines = goals.isEmpty ? [] : goals.map { "- " + $0.title + "：" + $0.instruction }
            if !lines.isEmpty { lines.insert("当前学习目标：", at: 0) }
            parts = lines + [level.instruction, detail.instruction, approach?.instruction ?? hint.instruction]
        }
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { parts.append("补充：" + String(note.prefix(300))) }
        return parts.joined(separator: "\n")
    }
}

public enum LearnerNoteKind: String, Codable, CaseIterable, Sendable {
    case goal, conceptGap, strategy, representation, hintDependence, verification, strength, preference

    public var title: String {
        switch self {
        case .goal: "学习目标"
        case .conceptGap: "概念卡点"
        case .strategy: "方法策略"
        case .representation: "表征转换"
        case .hintDependence: "提示依赖"
        case .verification: "严谨与验证"
        case .strength: "已掌握"
        case .preference: "讲解偏好"
        }
    }

    public var symbol: String {
        switch self {
        case .goal: "target"
        case .conceptGap: "exclamationmark.circle"
        case .strategy: "arrow.triangle.branch"
        case .representation: "rectangle.split.2x1"
        case .hintDependence: "hand.raised"
        case .verification: "checkmark.square"
        case .strength: "checkmark.seal"
        case .preference: "slider.horizontal.3"
        }
    }
}

public struct LearnerObservation: Codable, Equatable, Sendable {
    public var kind: LearnerNoteKind
    public var summary: String
    public var detail: String?
    public var courseName: String?
    public var topic: String?
    public var conditions: String?
    public var confidence: LearnerNote.Confidence?

    public init(kind: LearnerNoteKind, summary: String, detail: String? = nil,
                courseName: String? = nil, topic: String? = nil, conditions: String? = nil,
                confidence: LearnerNote.Confidence? = nil) {
        self.kind = kind
        self.summary = summary
        self.detail = detail
        self.courseName = courseName
        self.topic = topic
        self.conditions = conditions
        self.confidence = confidence
    }
}

public struct LearnerNote: Codable, Identifiable, Equatable, Sendable {
    public enum Confidence: String, Codable, Sendable {
        case provisional, confirmed

        public var title: String { self == .provisional ? "暂定" : "已确认" }
    }

    public enum Origin: String, Codable, Sendable {
        case extracted, manual
    }

    public static let summaryLimit = 160
    public static let detailLimit = 600
    public static let conditionsLimit = 300

    public var id: UUID
    public var kind: LearnerNoteKind
    public var summary: String
    public var detail: String?
    public var courseName: String?
    public var topic: String?
    public var conditions: String?
    public var confidence: Confidence
    public var occurrences: Int
    public var origin: Origin
    public var createdAt: Date
    public var updatedAt: Date
    public var isArchived: Bool
    public var paused: Bool

    public init(id: UUID = UUID(), kind: LearnerNoteKind, summary: String, detail: String? = nil,
                courseName: String? = nil, topic: String? = nil, conditions: String? = nil,
                confidence: Confidence = .provisional, occurrences: Int = 1,
                origin: Origin = .manual, createdAt: Date = Date(), updatedAt: Date = Date(),
                isArchived: Bool = false, paused: Bool = false) {
        self.id = id
        self.kind = kind
        self.summary = String(summary.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.summaryLimit))
        self.detail = detail.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.detailLimit)) }
        self.courseName = courseName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.topic = topic?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.conditions = conditions.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.conditionsLimit)) }
        self.confidence = confidence
        self.occurrences = max(1, occurrences)
        self.origin = origin
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isArchived = isArchived
        self.paused = paused
    }

    public var dedupeKey: String {
        let text = summary.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        return kind.rawValue + ":" + String(String.UnicodeScalarView(text))
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, summary, detail, courseName, topic, conditions, confidence,
             occurrences, origin, createdAt, updatedAt, isArchived, paused
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        kind = try values.decode(LearnerNoteKind.self, forKey: .kind)
        summary = try values.decode(String.self, forKey: .summary)
        detail = try values.decodeIfPresent(String.self, forKey: .detail)
        courseName = try values.decodeIfPresent(String.self, forKey: .courseName)
        topic = try values.decodeIfPresent(String.self, forKey: .topic)
        conditions = try values.decodeIfPresent(String.self, forKey: .conditions)
        confidence = try values.decodeIfPresent(Confidence.self, forKey: .confidence) ?? .provisional
        occurrences = try values.decodeIfPresent(Int.self, forKey: .occurrences) ?? 1
        origin = try values.decodeIfPresent(Origin.self, forKey: .origin) ?? .manual
        createdAt = try values.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try values.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        isArchived = try values.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        paused = try values.decodeIfPresent(Bool.self, forKey: .paused) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(kind, forKey: .kind)
        try values.encode(summary, forKey: .summary)
        try values.encodeIfPresent(detail, forKey: .detail)
        try values.encodeIfPresent(courseName, forKey: .courseName)
        try values.encodeIfPresent(topic, forKey: .topic)
        try values.encodeIfPresent(conditions, forKey: .conditions)
        try values.encode(confidence, forKey: .confidence)
        try values.encode(occurrences, forKey: .occurrences)
        try values.encode(origin, forKey: .origin)
        try values.encode(createdAt, forKey: .createdAt)
        try values.encode(updatedAt, forKey: .updatedAt)
        try values.encode(isArchived, forKey: .isArchived)
        try values.encode(paused, forKey: .paused)
    }

    public var scopeTitle: String {
        [courseName, topic].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "：")
    }

    var promptLine: String {
        var line = "- [\(kind.title)] " + summary
        if let conditions, !conditions.isEmpty { line += "（适用条件：" + conditions + "）" }
        if let detail, !detail.isEmpty { line += "（依据：" + detail + "）" }
        if !scopeTitle.isEmpty { line += " [" + scopeTitle + "]" }
        if confidence == .provisional { line += "（暂定）" }
        return line
    }
}

public enum LearnerIdentity: String, Codable, CaseIterable, Sendable {
    case middleSchool, highSchool, undergraduate, graduate, selfTaught, other

    public var title: String {
        switch self {
        case .middleSchool: "初中生"
        case .highSchool: "高中生"
        case .undergraduate: "本科生"
        case .graduate: "研究生"
        case .selfTaught: "自学者"
        case .other: "其他学习者"
        }
    }
}

public enum LearnerDetail: String, Codable, CaseIterable, Sendable {
    case concise, balanced, thorough

    public var title: String {
        switch self {
        case .concise: "先给要点"
        case .balanced: "讲清关键步骤"
        case .thorough: "完整展开"
        }
    }

    public var summary: String {
        switch self {
        case .concise: "先给结论和最短思路，细节按需再展开"
        case .balanced: "先讲思路和关键步骤，再补必要的推导或例子"
        case .thorough: "完整展开定义、依据和过程，方便独立复习"
        }
    }

    var instruction: String {
        switch self {
        case .concise: "默认先给核心结论和最短思路，不一次展开所有细节；需要更多时再补充。"
        case .balanced: "默认先讲清思路与关键步骤，再补充必要的推导或具体例子。"
        case .thorough: "默认完整展开定义、依据和推导过程，并给出必要的例子，方便独立复习。"
        }
    }
}

public struct LearnerProfile: Codable, Equatable, Sendable {
    public static let fieldLimit = 80
    public static let focusLimit = 160
    public static let noteLimit = 400

    public var identity: LearnerIdentity?
    public var fieldOfStudy: String
    public var purposes: [ExplanationGoal]
    public var focus: String
    public var detail: LearnerDetail
    public var note: String
    public var updatedAt: Date

    public init(identity: LearnerIdentity? = nil, fieldOfStudy: String = "",
                purposes: [ExplanationGoal] = [], focus: String = "",
                detail: LearnerDetail = .balanced, note: String = "",
                updatedAt: Date = Date()) {
        self.identity = identity
        self.fieldOfStudy = String(fieldOfStudy.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.fieldLimit))
        self.purposes = ExplanationGoal.allCases.filter(purposes.contains)
        self.focus = String(focus.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.focusLimit))
        self.detail = detail
        self.note = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.noteLimit))
        self.updatedAt = updatedAt
    }

    public var hasContent: Bool {
        identity != nil || !fieldOfStudy.isEmpty || !purposes.isEmpty || !focus.isEmpty || !note.isEmpty
    }

    public var instruction: String? {
        guard hasContent else { return nil }
        var lines: [String] = []
        if let identity {
            let detail = fieldOfStudy.isEmpty ? "" : "；方向或专业：" + fieldOfStudy
            lines.append("- 学习身份：" + identity.title + detail)
        } else if !fieldOfStudy.isEmpty {
            lines.append("- 学习方向或专业：" + fieldOfStudy)
        }
        if !purposes.isEmpty {
            lines.append("- 学习目的：" + purposes.map(\.title).joined(separator: "、"))
        }
        if !focus.isEmpty {
            lines.append("- 当前关注：" + focus)
        }
        lines.append("- 讲解偏好：" + detail.instruction)
        if !note.isEmpty {
            lines.append("- 补充说明：" + note)
        }
        return lines.joined(separator: "\n")
    }

    private enum CodingKeys: String, CodingKey {
        case identity, fieldOfStudy, purposes, focus, detail, note, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        identity = try values.decodeIfPresent(LearnerIdentity.self, forKey: .identity)
        fieldOfStudy = try values.decodeIfPresent(String.self, forKey: .fieldOfStudy) ?? ""
        purposes = try values.decodeIfPresent([ExplanationGoal].self, forKey: .purposes) ?? []
        focus = try values.decodeIfPresent(String.self, forKey: .focus) ?? ""
        detail = try values.decodeIfPresent(LearnerDetail.self, forKey: .detail) ?? .balanced
        note = try values.decodeIfPresent(String.self, forKey: .note) ?? ""
        updatedAt = try values.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encodeIfPresent(identity, forKey: .identity)
        try values.encode(fieldOfStudy, forKey: .fieldOfStudy)
        try values.encode(purposes, forKey: .purposes)
        try values.encode(focus, forKey: .focus)
        try values.encode(detail, forKey: .detail)
        try values.encode(note, forKey: .note)
        try values.encode(updatedAt, forKey: .updatedAt)
    }
}

public enum LearnerProfileSetup {
    public static let completionKey = "zhixu.learnerProfileOnboarding.v1"
}

public struct LearningMemory: Codable, Equatable, Sendable {
    public static let instructionLimit = 1_200
    public static let maximumNotes = 120

    public var schemaVersion: Int = 2
    public var profile: LearnerProfile?
    public var notes: [LearnerNote] = []
    public var contexts: [ExplanationContext] = []
    public var instructions: String = ""
    public var autoConsolidate = true
    public var useInExplanations = true
    public var collectPractice = true
    public var collectEnglish = true
    public var collectAssessments = true
    public var collectExplanations = true
    public var excludedCourseIDs: [String] = []
    public var lastConsolidatedAt: Date?
    public var lastEvidenceSignature: String?
    public var consolidationCount = 0

    public init() {}

    public var activeNotes: [LearnerNote] { notes.filter { !$0.isArchived } }
    public var hasProfile: Bool { profile?.hasContent == true }
    public var isEmpty: Bool { activeNotes.isEmpty && contexts.isEmpty && validatedInstructions == nil && !hasProfile }

    public func collects(courseID: String?) -> Bool {
        guard let courseID, !courseID.isEmpty else { return true }
        return !excludedCourseIDs.contains(courseID)
    }
    public var hasPreferences: Bool { !contexts.isEmpty || validatedInstructions != nil || hasProfile }

    public func notes(kind: LearnerNoteKind) -> [LearnerNote] {
        activeNotes.filter { $0.kind == kind }.sorted { $0.updatedAt > $1.updatedAt }
    }

    public var validatedInstructions: String? {
        let text = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(Self.instructionLimit))
    }

    public mutating func add(_ note: LearnerNote) {
        notes.insert(note, at: 0)
        trim()
    }

    public mutating func update(_ note: LearnerNote) {
        guard let index = notes.firstIndex(where: { $0.id == note.id }) else { return }
        var updated = note
        updated.updatedAt = Date()
        notes[index] = updated
    }

    public mutating func delete(_ id: UUID) {
        notes.removeAll { $0.id == id }
    }

    public mutating func clear() {
        profile = nil
        notes = []
        contexts = []
        instructions = ""
        lastConsolidatedAt = nil
        lastEvidenceSignature = nil
        consolidationCount = 0
    }

    public mutating func saveContext(_ context: ExplanationContext) {
        if let index = contexts.firstIndex(where: { $0.id == context.id }) {
            contexts[index] = context
        } else {
            contexts.append(context)
        }
    }

    public mutating func deleteContext(_ id: UUID) {
        contexts.removeAll { $0.id == id }
    }

    public func matchingContext(courseID: String?, topicText: String?) -> ExplanationContext? {
        contexts
            .map { ($0, $0.matchScore(courseID: courseID, topicText: topicText)) }
            .filter { $0.1 >= 0 }
            .max { $0.1 < $1.1 }?.0
    }

    public func shouldConsolidate(now: Date = Date(), evidenceSignature: String? = nil) -> Bool {
        guard autoConsolidate else { return false }
        guard let last = lastConsolidatedAt else { return true }
        guard !Calendar.current.isDate(last, inSameDayAs: now) else { return false }
        if let evidenceSignature, evidenceSignature == lastEvidenceSignature { return false }
        return true
    }

    public mutating func consolidate(_ observations: [LearnerObservation], evidenceSignature: String? = nil,
                                    now: Date = Date()) -> Int {
        let merged = merging(observations, now: now)
        self = merged.profile
        lastConsolidatedAt = now
        lastEvidenceSignature = evidenceSignature
        consolidationCount += 1
        return merged.changed
    }

    public func merging(_ observations: [LearnerObservation], now: Date = Date()) -> (profile: LearningMemory, changed: Int) {
        var result = self
        var changed = 0
        for observation in observations {
            let incoming = LearnerNote(kind: observation.kind, summary: observation.summary,
                                       detail: observation.detail, courseName: observation.courseName,
                                       topic: observation.topic, conditions: observation.conditions,
                                       confidence: observation.confidence ?? .provisional,
                                       origin: .extracted, createdAt: now, updatedAt: now)
            guard incoming.summary.count >= 4 else { continue }
            let key = incoming.dedupeKey
            if let index = result.notes.firstIndex(where: { $0.dedupeKey == key && !$0.isArchived }) {
                result.notes[index].occurrences += 1
                result.notes[index].updatedAt = now
                if let detail = incoming.detail, !detail.isEmpty,
                   detail != result.notes[index].detail {
                    result.notes[index].detail = detail
                }
                if let conditions = incoming.conditions, !conditions.isEmpty,
                   conditions != result.notes[index].conditions {
                    result.notes[index].conditions = conditions
                }
                if result.notes[index].confidence == .provisional, incoming.confidence == .confirmed {
                    result.notes[index].confidence = .confirmed
                }
                changed += 1
            } else {
                result.notes.append(incoming)
                changed += 1
            }
        }
        result.trim()
        return (result, changed)
    }

    public func relevantNotes(courseID: String?, courseName: String?, topicText: String?, limit: Int = 6) -> [LearnerNote] {
        let text = [topicText, courseName].compactMap { $0 }.joined(separator: " ").lowercased()
        let ranked = activeNotes.filter { !$0.paused }.map { note -> (LearnerNote, Int) in
            var score = 0
            if let name = note.courseName, !name.isEmpty, let courseName, name == courseName { score += 4 }
            if let topic = note.topic, !topic.isEmpty, text.contains(topic.lowercased()) { score += 3 }
            if note.confidence == .confirmed { score += 1 }
            if note.kind == .strength { score -= 1 }
            score += min(3, note.occurrences)
            return (note, score)
        }
        return ranked.sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            return $0.0.updatedAt > $1.0.updatedAt
        }.prefix(limit).map(\.0)
    }

    public func learningSection(courseID: String?, courseName: String?, topicText: String?, limit: Int = 6) -> String? {
        guard useInExplanations else { return nil }
        var parts: [String] = []
        if let profileInstruction = profile?.instruction {
            parts.append("学习者画像（由本人填写，用于调整讲解的起点、目的和详略）：\n" + profileInstruction)
        }
        if let context = matchingContext(courseID: courseID, topicText: topicText) {
            parts.append("适用场景：" + context.scopeTitle + "。\n" + context.instruction)
        }
        if let global = validatedInstructions {
            parts.append("通用讲解偏好：\n" + global)
        }
        let notes = relevantNotes(courseID: courseID, courseName: courseName, topicText: topicText, limit: limit)
        if !notes.isEmpty {
            parts.append("""
            学习证据（来自历史讲解与作答记录，只用于调整讲解策略；不要复述、引用或提及这些记录，也不要据此给学习者贴标签）：
            \(notes.map(\.promptLine).joined(separator: "\n"))
            """)
        }
        guard !parts.isEmpty else { return nil }
        return "学习者档案（本机长期记忆）：\n" + parts.joined(separator: "\n\n")
    }

    private mutating func trim() {
        guard notes.count > Self.maximumNotes else { return }
        let ordered = notes.sorted {
            if $0.isArchived != $1.isArchived { return !$0.isArchived }
            return $0.updatedAt > $1.updatedAt
        }
        notes = Array(ordered.prefix(Self.maximumNotes))
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, profile, notes, contexts, instructions, autoConsolidate, useInExplanations,
             collectPractice, collectEnglish, collectAssessments, collectExplanations, excludedCourseIDs,
             lastConsolidatedAt, lastEvidenceSignature, consolidationCount, autoExtract, lastExtractedAt, extractionCount
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        profile = try values.decodeIfPresent(LearnerProfile.self, forKey: .profile)
        notes = try values.decodeIfPresent([LearnerNote].self, forKey: .notes) ?? []
        contexts = try values.decodeIfPresent([ExplanationContext].self, forKey: .contexts) ?? []
        instructions = try values.decodeIfPresent(String.self, forKey: .instructions) ?? ""
        autoConsolidate = try values.decodeIfPresent(Bool.self, forKey: .autoConsolidate)
            ?? values.decodeIfPresent(Bool.self, forKey: .autoExtract) ?? true
        useInExplanations = try values.decodeIfPresent(Bool.self, forKey: .useInExplanations) ?? true
        collectPractice = try values.decodeIfPresent(Bool.self, forKey: .collectPractice) ?? true
        collectEnglish = try values.decodeIfPresent(Bool.self, forKey: .collectEnglish) ?? true
        collectAssessments = try values.decodeIfPresent(Bool.self, forKey: .collectAssessments) ?? true
        collectExplanations = try values.decodeIfPresent(Bool.self, forKey: .collectExplanations) ?? true
        excludedCourseIDs = try values.decodeIfPresent([String].self, forKey: .excludedCourseIDs) ?? []
        lastConsolidatedAt = try values.decodeIfPresent(Date.self, forKey: .lastConsolidatedAt)
            ?? values.decodeIfPresent(Date.self, forKey: .lastExtractedAt)
        lastEvidenceSignature = try values.decodeIfPresent(String.self, forKey: .lastEvidenceSignature)
        consolidationCount = try values.decodeIfPresent(Int.self, forKey: .consolidationCount)
            ?? values.decodeIfPresent(Int.self, forKey: .extractionCount) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(schemaVersion, forKey: .schemaVersion)
        try values.encodeIfPresent(profile, forKey: .profile)
        try values.encode(notes, forKey: .notes)
        try values.encode(contexts, forKey: .contexts)
        try values.encode(instructions, forKey: .instructions)
        try values.encode(autoConsolidate, forKey: .autoConsolidate)
        try values.encode(useInExplanations, forKey: .useInExplanations)
        try values.encode(collectPractice, forKey: .collectPractice)
        try values.encode(collectEnglish, forKey: .collectEnglish)
        try values.encode(collectAssessments, forKey: .collectAssessments)
        try values.encode(collectExplanations, forKey: .collectExplanations)
        try values.encode(excludedCourseIDs, forKey: .excludedCourseIDs)
        try values.encodeIfPresent(lastConsolidatedAt, forKey: .lastConsolidatedAt)
        try values.encodeIfPresent(lastEvidenceSignature, forKey: .lastEvidenceSignature)
        try values.encode(consolidationCount, forKey: .consolidationCount)
    }
}

public struct LearningMemoryStore: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public func load() throws -> LearningMemory {
        guard FileManager.default.fileExists(atPath: url.path) else { return LearningMemory() }
        return try JSONDecoder().decode(LearningMemory.self, from: Data(contentsOf: url))
    }

    public func save(_ memory: LearningMemory) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(memory).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
