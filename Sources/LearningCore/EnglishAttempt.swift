import Foundation
import CryptoKit

public struct EnglishGrade: Codable, Equatable, Sendable {
    public struct Rating: Codable, Equatable, Sendable {
        public let id: String
        public let score: Int
        public let quote: String?
        public let feedback: String

        public init(id: String, score: Int, quote: String?, feedback: String) {
            self.id = id
            self.score = score
            self.quote = quote
            self.feedback = feedback
        }
    }

    public let dimensions: [Rating]
    public let nextStep: String
    public var points: Int { dimensions.reduce(0) { $0 + $1.score } }

    public init(dimensions: [Rating], nextStep: String) {
        self.dimensions = dimensions
        self.nextStep = nextStep
    }

    public enum ValidationIssue: LocalizedError, Equatable {
        case dimensions, score(String, maximum: Int), quote(String), feedback(String), nextStep

        public var errorDescription: String? {
            switch self {
            case .dimensions: "批改分项必须与量表一致，各出现一次。"
            case .score(let id, let maximum): "量表分项 \(id) 的分值必须为 0–\(maximum) 的整数。"
            case .quote(let id): "量表分项 \(id) 的引文必须来自原作答，找不到原句时可留空。"
            case .feedback(let id): "量表分项 \(id) 缺少点评。"
            case .nextStep: "批改缺少下一步练习建议。"
            }
        }
    }

    public func validated(item: EnglishPaper.Item, response: String) throws -> EnglishGrade {
        let rubric = item.rubric ?? []
        guard dimensions.map(\.id).sorted() == rubric.map(\.id).sorted() else { throw ValidationIssue.dimensions }
        guard !nextStep.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ValidationIssue.nextStep }
        let ratings = try rubric.map { dimension in
            guard let rating = dimensions.first(where: { $0.id == dimension.id }) else { throw ValidationIssue.dimensions }
            guard (0...dimension.points).contains(rating.score) else { throw ValidationIssue.score(rating.id, maximum: dimension.points) }
            guard !rating.feedback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ValidationIssue.feedback(rating.id) }
            let quote: String?
            if let proposed = rating.quote {
                let words = proposed.split(whereSeparator: \.isWhitespace)
                if words.isEmpty {
                    quote = nil
                } else {
                    let pattern = words.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "\\s+")
                    guard let range = response.range(of: pattern, options: .regularExpression) else {
                        throw ValidationIssue.quote(rating.id)
                    }
                    quote = String(response[range])
                }
            } else {
                quote = nil
            }
            return Rating(id: rating.id, score: rating.score, quote: quote, feedback: rating.feedback)
        }
        return EnglishGrade(dimensions: ratings, nextStep: nextStep)
    }
}

public struct EnglishAttempt: Codable, Equatable, Sendable, Identifiable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        case exam, practice, debug

        public var title: String {
            switch self {
            case .exam: "考试"
            case .practice: "练习"
            case .debug: "调试"
            }
        }

        public var detail: String {
            switch self {
            case .exam: "交卷后锁定，听力按原卷规则播放"
            case .practice: "可反复作答和播放，交卷不锁定"
            case .debug: "可反复作答，并显示听力与状态信息"
            }
        }
    }

    public struct PartState: Codable, Equatable, Sendable {
        public let startedAt: Date?
        public var submittedAt: Date?
        public var seconds: Int? {
            guard let startedAt, let submittedAt else { return nil }
            return Int(max(0, submittedAt.timeIntervalSince(startedAt)))
        }
    }

    public struct AudioState: Codable, Equatable, Sendable {
        public var started: Set<String>
        public var completed: Set<String>
        public var positions: [String: Double]
        public var updatedAt: Date

        public init(started: Set<String> = [], completed: Set<String> = [],
                    positions: [String: Double] = [:], updatedAt: Date = .distantPast) {
            self.started = started
            self.completed = completed
            self.positions = positions
            self.updatedAt = updatedAt
        }
    }

    public struct Result: Equatable, Sendable, Identifiable {
        public enum Status: String, Sendable {
            case draft, unanswered, correct, incorrect, pending, graded
        }
        public let questionID: String
        public let status: Status
        public let earned: Int?
        public let possible: Int
        public let guessed: Bool
        public var id: String { questionID }
    }

    public let id: UUID
    public private(set) var courseKey: String
    public let paper: EnglishPaper
    public let createdAt: Date
    public let onPaper: Bool
    public private(set) var mode: Mode?
    public private(set) var responses: [String: String] = [:]
    public private(set) var guesses: Set<String> = []
    public private(set) var parts: [String: PartState] = [:]
    public private(set) var audio: AudioState?
    public private(set) var grades: [String: [EnglishGrade]] = [:]
    public private(set) var pageIDs: [String: [UUID]] = [:]
    public private(set) var selectedQuestionID: String?
    private var responseDates: [String: Date]?
    public private(set) var updatedAt: Date

    public init(courseKey: String, paper: EnglishPaper, onPaper: Bool = false, now: Date = .now) {
        id = UUID()
        self.courseKey = courseKey
        self.paper = paper
        self.onPaper = onPaper
        createdAt = now
        updatedAt = now
    }

    public var isComplete: Bool { paper.submissionParts.allSatisfy { parts[$0.id]?.submittedAt != nil } }

    public var runMode: Mode { mode ?? .exam }

    public mutating func setMode(_ mode: Mode?) {
        guard self.mode != mode else { return }
        self.mode = mode
        updatedAt = .now
    }

    public var unansweredQuestions: [EnglishPaper.Question] {
        paper.questions.filter {
            editable($0) && (responses[$0.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    public func displayChoices(for question: EnglishPaper.Question) -> [EnglishPaper.Choice] {
        let original = question.choices
        guard original.count > 1 else { return original }
        let key = id.uuidString + ":" + question.section.id + ":" + question.id + ":"
        let keyed = original.map { choice in (choice, Array(SHA256.hash(data: Data((key + choice.id).utf8)))) }
        let shuffled = keyed.sorted { $0.1.lexicographicallyPrecedes($1.1) }.map(\.0)
        var ordered = shuffled
        if question.item.kind == .bankChoice {
            let answers = question.section.items.filter { $0.kind == .bankChoice }.compactMap(\.correctChoiceID)
            let positions = (0..<shuffled.count).map { Array(shuffled.dropFirst($0) + shuffled.prefix($0)) }
            ordered = positions.first {
                $0.map(\.id) != original.map(\.id) &&
                    (answers.count > $0.count || Array($0.prefix(answers.count)).map(\.id) != answers)
            } ?? positions.first { Array($0.prefix(answers.count)).map(\.id) != answers } ?? shuffled
        }
        if ordered.map(\.id) == original.map(\.id) {
            ordered = Array(ordered.dropFirst() + ordered.prefix(1))
        }
        return ordered.enumerated().map { index, choice in
            let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
            let title = index < letters.count ? String(letters[index]) : String(index + 1)
            return .init(id: choice.id, label: title, text: choice.text ?? choice.label)
        }
    }

    public func displayChoiceTitle(_ choiceID: String, for question: EnglishPaper.Question) -> String? {
        displayChoices(for: question).first { $0.id == choiceID }.map {
            [$0.label, $0.text].compactMap { $0 }.joined(separator: ". ")
        }
    }

    public var results: [Result] {
        paper.questions.map { question in
            let value = responses[question.id] ?? ""
            let item = question.item
            let submitted = paper.part(for: question).flatMap { parts[$0.id]?.submittedAt } != nil
            let status: Result.Status
            let earned: Int?
            if !submitted { status = .draft; earned = nil }
            else if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { status = .unanswered; earned = 0 }
            else if item.kind.extended {
                earned = grades[question.id]?.last?.points
                status = earned == nil ? .pending : .graded
            } else {
                let correct = item.correctChoiceID.map { $0 == value } ??
                    (item.accepted ?? []).contains(where: { item.normalize($0) == item.normalize(value) })
                status = correct ? .correct : .incorrect
                earned = correct ? item.points : 0
            }
            return Result(questionID: question.id, status: status, earned: earned, possible: item.points, guessed: guesses.contains(question.id))
        }
    }

    public func editable(_ question: EnglishPaper.Question) -> Bool {
        paper.part(for: question).flatMap { parts[$0.id]?.submittedAt } == nil
    }

    public mutating func start(_ partID: String, now: Date = .now) throws {
        guard paper.submissionParts.contains(where: { $0.id == partID }) else { throw ReaderError.invalidIndex }
        if paper.contentMode == .exam, parts[partID] == nil {
            parts[partID] = PartState(startedAt: now)
            updatedAt = now
        }
    }

    public mutating func visit(_ questionID: String, now: Date = .now) throws {
        guard let question = paper.questions.first(where: { $0.id == questionID }),
              let part = paper.part(for: question) else { throw ReaderError.invalidIndex }
        try start(part.id, now: now)
        if selectedQuestionID != questionID {
            selectedQuestionID = questionID
            updatedAt = now
        }
    }

    public mutating func answer(_ response: String, to questionID: String, now: Date = .now) throws {
        guard let question = paper.questions.first(where: { $0.id == questionID }),
              let part = paper.part(for: question), editable(question) else { throw ReaderError.course("这部分已经交卷。") }
        guard response.count <= 30_000 else { throw ReaderError.course("作答超过长度限制。") }
        if !response.isEmpty && !question.choices.isEmpty {
            guard question.choices.contains(where: { $0.id == response }) else { throw ReaderError.invalidIndex }
            if question.item.kind == .bankChoice, question.section.reuseChoices == false,
               question.section.items.contains(where: { $0.id != questionID && $0.kind == .bankChoice && responses[$0.id] == response }) {
                throw ReaderError.course("该选项已使用，请先清除原答案。")
            }
        }
        try start(part.id, now: now)
        responses[questionID] = response.isEmpty ? nil : response
        responseDates = (responseDates ?? [:]).merging([questionID: now]) { _, next in next }
        updatedAt = now
    }

    public mutating func markGuess(_ questionID: String, _ guessed: Bool) throws {
        guard let question = paper.questions.first(where: { $0.id == questionID }), editable(question) else {
            throw ReaderError.course("这部分已经交卷。")
        }
        if guessed { guesses.insert(questionID) } else { guesses.remove(questionID) }
        updatedAt = .now
        responseDates = (responseDates ?? [:]).merging([questionID: updatedAt]) { _, next in next }
    }

    public mutating func submit(_ partID: String, now: Date = .now) throws {
        if runMode == .exam, parts[partID]?.submittedAt != nil { return }
        guard paper.submissionParts.contains(where: { $0.id == partID }) else { throw ReaderError.invalidIndex }
        if let unfinished = paper.questions.first(where: {
            paper.part(for: $0)?.id == partID && !(pageIDs[$0.id] ?? []).isEmpty &&
            (responses[$0.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) {
            throw ReaderError.course("第 \(unfinished.number) 题已添加照片。请确认转写并填入作答后交卷。")
        }
        try start(partID, now: now)
        parts[partID] = PartState(startedAt: parts[partID]?.startedAt, submittedAt: now)
        updatedAt = now
    }

    @discardableResult
    public mutating func submitAll(now: Date = .now) throws -> [String] {
        let targets = paper.submissionParts.filter { parts[$0.id]?.submittedAt == nil }
        guard !targets.isEmpty else { return [] }
        if runMode == .exam, let first = unansweredQuestions.first {
            throw ReaderError.course("还有未作答的题目，请先完成第 \(first.number) 题。")
        }
        let newQuestions = paper.questions.filter {
            guard let part = paper.part(for: $0) else { return false }
            return targets.contains(where: { $0.id == part.id })
        }.map(\.id)
        var next = self
        for part in targets { try next.submit(part.id, now: now) }
        self = next
        return newQuestions
    }

    public mutating func setPages(_ ids: [UUID], for questionID: String) throws {
        guard let question = paper.questions.first(where: { $0.id == questionID }), question.item.kind.extended, editable(question),
              Set(ids).count == ids.count, ids.count <= 12 else { throw ReaderError.course("每题可附最多 12 页，交卷后保留当时的照片。") }
        pageIDs[questionID] = ids.isEmpty ? nil : ids
        updatedAt = .now
    }

    public func hasPlayedAudio(_ clipID: String) -> Bool {
        audio?.started.contains(clipID) == true || audio?.completed.contains(clipID) == true
    }

    public func audioPosition(_ clipID: String) -> Double? {
        audio?.positions[clipID]
    }

    public mutating func startAudio(_ clipID: String, now: Date = .now) throws {
        guard paper.audioClips.contains(where: { $0.clip.id == clipID }) else { throw ReaderError.invalidIndex }
        if runMode == .exam,
           let section = paper.sections.first(where: { $0.audioClips.contains(where: { $0.id == clipID }) }),
           let part = paper.part(containingSection: section.id),
           parts[part.id]?.submittedAt != nil {
            throw ReaderError.course("这部分已经交卷。")
        }
        if audio == nil { audio = AudioState() }
        audio?.started.insert(clipID)
        audio?.updatedAt = now
        updatedAt = now
    }

    public mutating func updateAudio(_ clipID: String, position: Double, now: Date = .now) throws {
        guard paper.audioClips.contains(where: { $0.clip.id == clipID }), position.isFinite else {
            throw ReaderError.invalidIndex
        }
        if audio == nil { audio = AudioState() }
        audio?.positions[clipID] = min(max(0, position), 86_400)
        audio?.updatedAt = now
        updatedAt = now
    }

    public mutating func completeAudio(_ clipID: String, now: Date = .now) throws {
        guard paper.audioClips.contains(where: { $0.clip.id == clipID }) else { throw ReaderError.invalidIndex }
        if audio == nil { audio = AudioState() }
        audio?.started.insert(clipID)
        audio?.completed.insert(clipID)
        audio?.updatedAt = now
        updatedAt = now
    }

    public mutating func reset(now: Date = .now) {
        responses = [:]
        guesses = []
        parts = [:]
        audio = nil
        grades = [:]
        pageIDs = [:]
        selectedQuestionID = paper.questions.first?.id
        responseDates = nil
        updatedAt = now
    }

    public mutating func reopen(_ partID: String, now: Date = .now) throws {
        guard runMode != .exam || paper.contentMode == .practice else {
            throw ReaderError.course("考试模式交卷后不能重新作答。")
        }
        guard let part = paper.submissionParts.first(where: { $0.id == partID }) else { throw ReaderError.invalidIndex }
        for question in paper.questions where paper.part(for: question)?.id == part.id {
            responses[question.id] = nil
            guesses.remove(question.id)
            grades[question.id] = nil
            pageIDs[question.id] = nil
        }
        parts[partID] = nil
        selectedQuestionID = paper.questions.first { paper.part(for: $0)?.id == part.id }?.id
        updatedAt = now
    }

    public mutating func record(_ grade: EnglishGrade, for questionID: String, now: Date = .now) throws {
        guard let question = paper.questions.first(where: { $0.id == questionID }), question.item.kind.extended, !editable(question),
              let response = responses[questionID], !response.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ReaderError.course("请确认文字并交卷后再批改。")
        }
        let grade = try grade.validated(item: question.item, response: response)
        if grades[questionID]?.last != grade { grades[questionID, default: []].append(grade) }
        updatedAt = now
    }

    public var syncCopy: Self {
        var copy = self
        copy.pageIDs = [:]
        return copy
    }

    public mutating func associateLegacySamples(courseKey: String, papers: [EnglishPaper]) -> Bool {
        guard self.courseKey == "english-practice-samples", !courseKey.isEmpty,
              papers.contains(paper) else { return false }
        self.courseKey = courseKey
        return true
    }

    public func merging(_ incoming: Self) throws -> Self {
        guard id == incoming.id, paper == incoming.paper, createdAt == incoming.createdAt else {
            throw ReaderError.course("发现同一作答 ID 的题目内容不一致。")
        }
        if courseKey != incoming.courseKey {
            guard courseKey == "english-practice-samples" || incoming.courseKey == "english-practice-samples" else {
                throw ReaderError.course("英语作答所属课程不一致。")
            }
        }
        var merged = self
        if courseKey == "english-practice-samples" { merged.courseKey = incoming.courseKey }
        if merged.mode == nil { merged.mode = incoming.mode }
        func stamp(_ attempt: Self, _ key: String) -> Date {
            attempt.responseDates?[key] ?? ((attempt.responses[key] != nil || attempt.guesses.contains(key)) ? attempt.updatedAt : .distantPast)
        }
        for part in paper.submissionParts {
            let local = parts[part.id], remote = incoming.parts[part.id]
            let localDone = local?.submittedAt, remoteDone = remote?.submittedAt
            let useRemote = remoteDone.map { $0 < (localDone ?? .distantFuture) } ?? false
            if local != nil || remote != nil {
                let first = [local?.startedAt, remote?.startedAt].compactMap { $0 }.min()
                merged.parts[part.id] = PartState(startedAt: first, submittedAt: useRemote ? remoteDone : localDone)
            }
            for question in paper.questions where paper.part(for: question)?.id == part.id {
                let key = question.id
                let ownDate = stamp(self, key), otherDate = stamp(incoming, key)
                let sameTimeDifferent = ownDate == otherDate && (incoming.responses[key] ?? "") > (responses[key] ?? "")
                if useRemote || (localDone == nil && remoteDone == nil && (otherDate > ownDate || sameTimeDifferent)) {
                    merged.responses[key] = incoming.responses[key]
                    if incoming.guesses.contains(key) { merged.guesses.insert(key) } else { merged.guesses.remove(key) }
                    if otherDate != .distantPast {
                        merged.responseDates = (merged.responseDates ?? [:]).merging([key: otherDate]) { _, next in next }
                    }
                }
                let before = merged.responses[key]
                let a = before == responses[key] ? grades[key] ?? [] : []
                let b = before == incoming.responses[key] ? incoming.grades[key] ?? [] : []
                let sequence = updatedAt > incoming.updatedAt ? b + a : a + b
                if !sequence.isEmpty {
                    merged.grades[key] = sequence.reduce(into: [EnglishGrade]()) { if !$0.contains($1) { $0.append($1) } }
                } else { merged.grades[key] = nil }
            }
        }
        for section in paper.sections where section.reuseChoices == false {
            let scoped = paper.questions.filter { $0.section.id == section.id && $0.item.kind == .bankChoice && merged.editable($0) }
            let answers = Dictionary(grouping: scoped.filter { merged.responses[$0.id] != nil }) { merged.responses[$0.id] ?? "" }
            for group in answers.values where group.count > 1 {
                let ordered = group.sorted {
                    let left = stamp(merged, $0.id), right = stamp(merged, $1.id)
                    return left != right ? left > right : $0.id < $1.id
                }
                let date = stamp(merged, ordered[0].id)
                for cleared in ordered.dropFirst() {
                    merged.responses[cleared.id] = nil
                    merged.guesses.remove(cleared.id)
                    merged.responseDates = (merged.responseDates ?? [:]).merging([cleared.id: date]) { _, next in next }
                }
            }
        }
        if incoming.updatedAt > updatedAt { merged.selectedQuestionID = incoming.selectedQuestionID }
        if let local = audio, let remote = incoming.audio {
            var positions = local.positions
            for (key, value) in remote.positions {
                positions[key] = min(86_400, max(positions[key] ?? 0, value))
            }
            merged.audio = AudioState(started: local.started.union(remote.started),
                                      completed: local.completed.union(remote.completed),
                                      positions: positions,
                                      updatedAt: max(local.updatedAt, remote.updatedAt))
        } else if let remote = incoming.audio {
            merged.audio = remote
        }
        merged.updatedAt = max(updatedAt, incoming.updatedAt)
        return merged
    }
}

public struct EnglishAttemptStore: Sendable {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    public func load(_ id: UUID) throws -> EnglishAttempt? {
        let url = directory.appendingPathComponent(id.uuidString + ".json")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(EnglishAttempt.self, from: Data(contentsOf: url))
    }

    public func attempts() throws -> [EnglishAttempt] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.map {
                try JSONDecoder().decode(EnglishAttempt.self, from: Data(contentsOf: $0))
            }.sorted { $0.createdAt > $1.createdAt }
    }

    public func save(_ attempt: EnglishAttempt) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(attempt).write(to: directory.appendingPathComponent(attempt.id.uuidString + ".json"), options: .atomic)
    }

    public func delete(_ id: UUID) throws {
        let manager = FileManager.default
        let url = directory.appendingPathComponent(id.uuidString + ".json")
        if manager.fileExists(atPath: url.path) { try manager.removeItem(at: url) }
        let pages = directory.appendingPathComponent(id.uuidString, isDirectory: true)
        if manager.fileExists(atPath: pages.path) { try manager.removeItem(at: pages) }
    }
}
