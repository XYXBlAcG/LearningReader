import BackgroundTasks
import Combine
import Foundation
import LearningCore
import AICore
import PracticeCore

struct PersonalSyncTime: Codable, Equatable {
    let hour: Int
    let minute: Int
    var isValid: Bool { (0...23).contains(hour) && (0...59).contains(minute) }
}

struct PersonalSyncConfiguration: Codable, Equatable {
    let repository: Repository
    let branch: String
    let timeZoneID: String
    let automatic: Bool
    let assessments: Bool
    let englishRecords: Bool?
    let allowPublic: Bool?
    let earliestTime: PersonalSyncTime?

    init(repository: Repository, branch: String, timeZoneID: String, automatic: Bool, assessments: Bool,
         allowPublic: Bool = false, englishRecords: Bool = false, earliestTime: PersonalSyncTime? = nil) throws {
        let parts = branch.split(separator: "/", omittingEmptySubsequences: false)
        let forbidden = CharacterSet(charactersIn: "~^:?*[\\").union(.controlCharacters).union(.whitespacesAndNewlines)
        guard !branch.isEmpty, branch.count <= 160, branch != "@", !branch.contains(".."), !branch.contains("@{"),
              parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") && !$0.hasSuffix(".") && !$0.hasSuffix(".lock") }),
              branch.rangeOfCharacter(from: forbidden) == nil,
              TimeZone(identifier: timeZoneID) != nil, earliestTime?.isValid != false else { throw ReaderError.course("请输入有效的同步分支和时区。") }
        self.repository = repository
        self.branch = branch
        self.timeZoneID = timeZoneID
        self.automatic = automatic
        self.assessments = assessments
        self.englishRecords = englishRecords ? true : nil
        self.allowPublic = allowPublic ? true : nil
        self.earliestTime = earliestTime
    }

    var key: String { repository.fullName.lowercased() + ":" + branch }
}

enum PersonalSyncDay {
    static func calendar(_ identifier: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: identifier) ?? .gmt
        return calendar
    }

    static func key(_ date: Date, zone: String) -> String {
        let day = calendar(zone).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    static func earliest(_ now: Date, zone: String, time: PersonalSyncTime?, tomorrow: Bool) -> Date {
        let calendar = calendar(zone)
        let start = calendar.startOfDay(for: now)
        let day = tomorrow ? (calendar.date(byAdding: .day, value: 1, to: start) ?? start) : start
        guard let time, let date = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: day,
              matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward) else { return day }
        return date
    }

    static func permitsUpload(_ date: Date, zone: String, previousDay: String?, automatic: Bool) -> Bool {
        !automatic || previousDay.map { $0 < key(date, zone: zone) } ?? true
    }
}

enum PersonalSyncScope {
    case all, englishRecords, englishReport(EnglishReportUpload)

    var englishOnly: Bool {
        if case .all = self { return false }
        return true
    }

    var readsEnglishRecords: Bool {
        if case .englishReport = self { return false }
        return true
    }

    var report: EnglishReportUpload? {
        if case .englishReport(let report) = self { return report }
        return nil
    }
}

struct EnglishReportUpload {
    let attemptID: UUID?
    let markdown: String

    var path: String {
        ".zhixu/english/reports/" + (attemptID?.uuidString.lowercased() ?? "summary") + ".md"
    }
}

enum PersonalSyncTransport: String, Codable, Hashable {
    case github, iCloud
}

@MainActor
final class PersonalSyncCoordinator: ObservableObject {
    nonisolated static let refreshID = (Bundle.main.bundleIdentifier ?? "chatgpt.nice114514.MathLearning") + ".personal-sync"
    private static let manifestPath = ".zhixu/manifest.json"
    private static let dataPath = ".zhixu/data.json"
    private static let configPath = ".zhixu/config/ai.json"
    private static let englishPath = ".zhixu/english/attempts.json"
    private static let configKey = "personalSyncConfiguration"
    private static let iCloudConfigKey = "personalICloudSyncConfiguration"
    private static let transportKey = "personalSyncTransport"
    private static let receiptKey = "personalSyncReceipt"

    private struct Receipt: Codable {
        let target: String
        let date: Date
        let automaticDay: String?
        let zone: String
    }

    @Published private(set) var configuration: PersonalSyncConfiguration?
    @Published private(set) var iCloudConfiguration: ICloudSyncConfiguration?
    @Published private(set) var transport: PersonalSyncTransport = .github
    @Published private(set) var syncing = false
    @Published private(set) var nextScheduled: Date?
    @Published private(set) var status = ""
    @Published private(set) var issue: String?
    @Published private(set) var externalPath: String?
    @Published private(set) var lastConflictReport: SyncConflictReport?
    private let client: GitHubSyncClient
    private let github: GitHubClient
    private let defaults: UserDefaults
    private let baselines: SyncBaselineStore
    private var receipt: Receipt?
    private var nextAttempt: Date?
    private var requestedWake: Date?
    private var readable = true
    private var preparedCredential = false
    private var lastConflictSignature: String?

    init(client: GitHubSyncClient = GitHubSyncClient(), github: GitHubClient = GitHubClient(),
         defaults: UserDefaults = .standard, baselines: SyncBaselineStore = SyncBaselineStore()) {
        self.client = client
        self.github = github
        self.defaults = defaults
        self.baselines = baselines
        var githubConfiguration: PersonalSyncConfiguration?
        var cloudConfiguration: ICloudSyncConfiguration?
        do {
            if let data = defaults.data(forKey: Self.configKey) {
                let stored = try JSONDecoder().decode(PersonalSyncConfiguration.self, from: data)
                githubConfiguration = try PersonalSyncConfiguration(repository: stored.repository, branch: stored.branch,
                    timeZoneID: stored.timeZoneID, automatic: stored.automatic, assessments: stored.assessments,
                    allowPublic: stored.allowPublic == true, englishRecords: stored.englishRecords == true, earliestTime: stored.earliestTime)
            }
            if let data = defaults.data(forKey: Self.iCloudConfigKey) {
                cloudConfiguration = try JSONDecoder().decode(ICloudSyncConfiguration.self, from: data)
            }
            if let data = defaults.data(forKey: Self.receiptKey) { receipt = try JSONDecoder().decode(Receipt.self, from: data) }
        } catch {
            issue = "无法读取个人同步设置：" + error.localizedDescription
            readable = false
        }
        configuration = githubConfiguration
        iCloudConfiguration = cloudConfiguration
        let storedTransport = defaults.string(forKey: Self.transportKey).flatMap(PersonalSyncTransport.init(rawValue:))
        transport = storedTransport ?? (githubConfiguration == nil && cloudConfiguration != nil ? .iCloud : .github)
    }

    private var activeKey: String? {
        transport == .iCloud ? iCloudConfiguration?.identity : configuration?.key
    }
    var lastSuccess: Date? { receipt?.target == activeKey ? receipt?.date : nil }
    var effectiveTimeZoneID: String? {
        guard let configuration else { return nil }
        return (receipt?.target == configuration.key ? receipt?.zone : nil) ?? configuration.timeZoneID
    }

    func configure(_ configuration: PersonalSyncConfiguration) throws {
        guard !syncing else { return }
        defaults.set(try JSONEncoder().encode(configuration), forKey: Self.configKey)
        self.configuration = configuration
        transport = .github
        defaults.set(PersonalSyncTransport.github.rawValue, forKey: Self.transportKey)
        readable = true
        nextAttempt = nil
        requestedWake = nil
        issue = nil
        externalPath = nil
        status = ""
        lastConflictReport = nil
        lastConflictSignature = nil
        scheduleRefresh(now: .now)
    }

    func configureICloud(_ configuration: ICloudSyncConfiguration) throws {
        guard !syncing else { return }
        defaults.set(try JSONEncoder().encode(configuration), forKey: Self.iCloudConfigKey)
        iCloudConfiguration = configuration
        transport = .iCloud
        defaults.set(PersonalSyncTransport.iCloud.rawValue, forKey: Self.transportKey)
        readable = true
        nextAttempt = nil
        requestedWake = nil
        issue = nil
        externalPath = nil
        status = ""
        lastConflictReport = nil
        lastConflictSignature = nil
        scheduleRefresh(now: .now)
    }

    @discardableResult
    func selectTransport(_ value: PersonalSyncTransport) -> Bool {
        switch value {
        case .github: guard configuration != nil else { return false }
        case .iCloud: guard iCloudConfiguration != nil else { return false }
        }
        transport = value
        defaults.set(value.rawValue, forKey: Self.transportKey)
        issue = nil
        scheduleRefresh(now: .now)
        return true
    }

    func sync(model: ReaderModel, ai: AIWorkspace, journal: LearningJournal, classroom: ClassroomWorkspace,
              automatic: Bool, forcePath: String? = nil, background: Bool = false, now: Date = .now,
              scope: PersonalSyncScope = .all) async {
        if background { requestedWake = nil }
        if transport == .iCloud {
            guard !scope.englishOnly else {
                issue = "iCloud 同步暂不支持单独同步英语成绩。"
                return
            }
            await syncICloud(model: model, ai: ai, journal: journal, classroom: classroom, automatic: automatic, now: now)
            return
        }
        guard readable, !syncing, let configuration, !automatic || configuration.automatic else { return }
        if scope.englishOnly, scope.readsEnglishRecords, configuration.englishRecords != true {
            issue = "请先在个人数据同步中开启英语作答与成绩。"
            return
        }
        if automatic {
            let zone = effectiveTimeZoneID ?? configuration.timeZoneID
            let today = PersonalSyncDay.key(now, zone: zone)
            if now < PersonalSyncDay.earliest(now, zone: zone, time: configuration.earliestTime, tomorrow: false) ||
                (receipt?.target == configuration.key && receipt?.automaticDay == today) ||
                nextAttempt.map({ $0 > now }) == true {
                scheduleRefresh(now: now)
                return
            }
        }

        syncing = true
        status = "正在读取并合并个人记录…"
        issue = nil
        if !automatic { externalPath = nil }
        defer {
            syncing = false
            scheduleRefresh(now: .now)
        }

        do {
            if !background, configuration.automatic, !preparedCredential {
                if let credential = try Credentials.read() { try Credentials.save(credential) }
                preparedCredential = true
            }
            let token = try await model.githubAccessToken()
            let repo = configuration.repository
            let metadata = try await github.metadata(repository: repo, token: token)
            guard metadata.private || configuration.allowPublic == true else {
                throw ReaderError.course("此仓库公开。请选择私有仓库，或在同步设置里明确允许公开个人数据。")
            }
            if (configuration.englishRecords == true || scope.englishOnly), !metadata.private {
                throw ReaderError.course("同步英语作答需要私有仓库。")
            }
            guard configuration.branch != metadata.default_branch else { throw ReaderError.course("请为个人数据选择独立分支，例如 zhixu。") }
            var head = try await client.branchHead(repository: repo, branch: configuration.branch, token: token)
            if head == nil {
                guard let base = try await client.branchHead(repository: repo, branch: metadata.default_branch, token: token) else {
                    throw ReaderError.course("请先初始化目标仓库，例如创建 README。")
                }
                try await client.createBranch(repository: repo, branch: configuration.branch, from: base, token: token)
                head = try await client.branchHead(repository: repo, branch: configuration.branch, token: token)
            }
            guard let head else { throw ReaderError.course("无法读取同步分支。") }

            let sources = model.library.sources
            let baselineKey = StudySource.hash(configuration.key)
            let batchID = UUID()
            var revision = head
            for attempt in 0...1 {
                try Task.checkCancellation()
                let captured = scope.englishOnly ? SyncPayload() : try capture(ai: ai, journal: journal, classroom: classroom)
                let settings = ai.settings
                let remote = try await readHead(configuration, revision: revision,
                                               sources: sources, ai: ai, token: token, forcePath: automatic ? nil : forcePath, scope: scope)
                let baseline = scope.englishOnly ? nil : try baselines.load(baselineKey) ?? remote.legacyKeys.lazy.compactMap {
                    try baselines.load(StudySource.hash(repo.fullName + ":" + $0))
                }.first
                let zone = remote.manifest.automaticTimeZoneID ?? configuration.timeZoneID
                guard TimeZone(identifier: zone) != nil else { throw CocoaError(.fileReadCorruptFile) }
                let day = PersonalSyncDay.key(now, zone: zone)
                let alreadyCommitted = remote.manifest.lastBatchID == batchID
                let eligibleTime = !automatic || now >= PersonalSyncDay.earliest(now, zone: zone, time: configuration.earliestTime, tomorrow: false)
                let uploading = eligibleTime && !alreadyCommitted && PersonalSyncDay.permitsUpload(now, zone: zone,
                    previousDay: remote.manifest.lastAutomaticDay, automatic: automatic)
                let localPayload = captured.recordingDeletions(since: baseline)
                var payload = localPayload.merged(with: remote.payload)
                payload.courseKey = ""
                var manifest = remote.manifest
                var additions: [String: Data] = [:]
                func include(_ path: String, _ data: Data) {
                    additions[path] = data
                    manifest.files[path] = SyncFileRecord(sha256: StudySource.hash(String(decoding: data, as: UTF8.self)))
                }
                if uploading, !scope.englishOnly, try payload.comparisonData() != remote.payload.comparisonData() {
                    include(Self.dataPath, try PersonalSyncEncoding.data(payload))
                }
                var remoteSettings = remote.settings
                if uploading, !scope.englishOnly, let localUpdated = settings.updatedAt,
                   localUpdated >= (remoteSettings?.updatedAt ?? .distantPast), settings != remoteSettings {
                    remoteSettings = settings
                    include(Self.configPath, try PersonalSyncEncoding.data(settings))
                }
                if uploading {
                    for entry in remote.assessments where entry.merged != entry.remote {
                        include(entry.path, try QuestionAssessmentSyncFile.encode(entry.merged, courseKey: entry.courseKey))
                    }
                    if let english = remote.english {
                        let local = try EnglishPaperWorkspace.shared.portableRecords()
                        var results = Dictionary(uniqueKeysWithValues: english.map { ($0.id, $0) })
                        for attempt in local {
                            results[attempt.id] = try attempt.merging(results[attempt.id] ?? attempt).syncCopy
                        }
                        let merged = results.values.sorted { $0.id.uuidString < $1.id.uuidString }
                        if merged != english { include(Self.englishPath, try PersonalSyncEncoding.data(merged)) }
                    }
                    if let report = scope.report {
                        let file = try await client.read(repository: repo, path: report.path, branch: revision, token: token)
                        try validateOwnership(report.path, file: file, manifest: remote.manifest, forcePath: nil)
                        let contents = Data(report.markdown.utf8)
                        if let file, let recorded = remote.manifest.files[report.path],
                           recorded.sha256 != StudySource.hash(String(decoding: file.data, as: UTF8.self)), file.data != contents {
                            throw SyncOwnershipError.external(report.path)
                        }
                        if file?.data != contents { include(report.path, contents) }
                    }
                }

                var commit: String?
                if !additions.isEmpty {
                    manifest.lastBatchID = batchID
                    if automatic {
                        manifest.automaticTimeZoneID = zone
                        manifest.lastAutomaticDay = day
                    }
                    additions[Self.manifestPath] = try PersonalSyncEncoding.data(manifest)
                    do {
                        try Task.checkCancellation()
                        commit = try await client.commitPersonalData(repository: repo, branch: configuration.branch, expectedHead: revision,
                            message: (scope.englishOnly ? "知序英语同步 · " : "知序同步 · ") + day, files: additions, token: token)
                    } catch {
                        try Task.checkCancellation()
                        if attempt == 0, let latest = try await client.branchHead(repository: repo, branch: configuration.branch, token: token),
                           latest != revision {
                            revision = latest
                            continue
                        }
                        throw error
                    }
                }

                if !scope.englishOnly {
                    let stillLocal = try capture(ai: ai, journal: journal, classroom: classroom)
                    let retained = stillLocal.recordingDeletions(since: captured).merged(with: payload)
                    recordConflicts(local: localPayload, remote: remote.payload, baseline: baseline,
                                    merged: retained, target: configuration.key)
                    try apply(retained, ai: ai, journal: journal, classroom: classroom)
                    if let remoteSettings, (remoteSettings.updatedAt ?? .distantPast) > (ai.settings.updatedAt ?? .distantPast) {
                        ai.update(remoteSettings)
                        if let issue = ai.issue { throw ReaderError.course(issue) }
                    }
                    if configuration.assessments {
                        let archive = QuestionAssessmentArchive(records: remote.assessments.flatMap { $0.remote.records },
                            deleted: remote.assessments.reduce(into: [:]) { result, entry in
                                result.merge(entry.remote.deleted) { $0.date >= $1.date ? $0 : $1 }
                            })
                        if !archive.records.isEmpty || !archive.deleted.isEmpty { try ai.assessments.merge(archive) }
                    }
                    try baselines.save(additions[Self.dataPath] == nil ? remote.payload : payload, key: baselineKey)
                }
                if let english = remote.english, !english.isEmpty {
                    try EnglishPaperWorkspace.shared.importRecords(english)
                }
                let completed = Receipt(target: configuration.key, date: .now,
                    automaticDay: automatic && eligibleTime ? day : (receipt?.target == configuration.key ? receipt?.automaticDay : nil), zone: zone)
                defaults.set(try JSONEncoder().encode(completed), forKey: Self.receiptKey)
                receipt = completed
                nextAttempt = nil
                status = (commit ?? (alreadyCommitted ? revision : nil)).map { "已同步 · " + String($0.prefix(8)) }
                    ?? (!eligibleTime ? "等待设定的同步时间" : uploading ? "已检查，暂无改动需要提交" : "已读取远端，今日的自动提交已完成")
                await ai.consolidateLearningMemory()
                return
            }
        } catch {
            if automatic { nextAttempt = Date().addingTimeInterval(20 * 60) }
            status = "同步未完成"
            if let ownership = error as? SyncOwnershipError, case .external(let path) = ownership {
                externalPath = path
            }
            issue = error is CancellationError ? "后台时间已用完，下次可继续同步。" : error.localizedDescription
        }
    }

    /// Flushes local edits to the iCloud folder when the app leaves the foreground.
    func syncICloudOnLeave(model: ReaderModel, ai: AIWorkspace, journal: LearningJournal, classroom: ClassroomWorkspace) async {
        guard transport == .iCloud, iCloudConfiguration?.automatic == true else { return }
        await syncICloud(model: model, ai: ai, journal: journal, classroom: classroom, automatic: false, now: .now)
    }

    private func syncICloud(model: ReaderModel, ai: AIWorkspace, journal: LearningJournal, classroom: ClassroomWorkspace,
                            automatic: Bool, now: Date) async {
        guard readable, !syncing, let configuration = iCloudConfiguration,
              !automatic || configuration.automatic else { return }
        if automatic, receipt?.target == configuration.identity, let date = receipt?.date,
           now.timeIntervalSince(date) < 60 { return }

        syncing = true
        status = "正在读取 iCloud 记录…"
        issue = nil
        var scoped = false
        var root: URL?
        defer {
            if scoped, let root { root.stopAccessingSecurityScopedResource() }
            syncing = false
            scheduleRefresh(now: .now)
        }

        do {
            let resolved = try CourseBookmark.resolve(configuration.bookmark)
            root = resolved.url
            guard let root else { throw ReaderError.course("无法读取 iCloud 同步文件夹。") }
            scoped = root.startAccessingSecurityScopedResource()

            let captured = try capture(ai: ai, journal: journal, classroom: classroom)
            let baselineKey = StudySource.hash(configuration.identity)
            let baseline = try baselines.load(baselineKey)
            let remotePayloads = try ICloudSyncStore.readPayloads(in: root)
            var remote = SyncPayload()
            for payload in remotePayloads { remote = remote.merged(with: payload) }
            var local = captured.recordingDeletions(since: baseline)
            local.courseKey = ""
            let merged = local.merged(with: remote)
            recordConflicts(local: local, remote: remote, baseline: baseline, merged: merged, target: configuration.identity)
            try apply(merged, ai: ai, journal: journal, classroom: classroom)
            let stillLocal = try capture(ai: ai, journal: journal, classroom: classroom)
            let retained = stillLocal.recordingDeletions(since: captured).merged(with: merged)
            try ICloudSyncStore.write(retained, deviceID: ICloudSyncStore.deviceID(), in: root)
            try baselines.save(retained, key: baselineKey)

            var identity = configuration.identity
            if resolved.isStale, let bookmark = try? CourseBookmark.make(for: root) {
                var updated = configuration
                updated.bookmark = bookmark
                updated.identity = ICloudSyncConfiguration.identity(for: root)
                identity = updated.identity
                defaults.set(try JSONEncoder().encode(updated), forKey: Self.iCloudConfigKey)
                iCloudConfiguration = updated
            }

            let completed = Receipt(target: identity, date: .now, automaticDay: nil, zone: TimeZone.current.identifier)
            defaults.set(try JSONEncoder().encode(completed), forKey: Self.receiptKey)
            receipt = completed
            nextAttempt = nil
            status = "已同步 · \(configuration.folderName)"
            await ai.consolidateLearningMemory()
        } catch {
            status = "同步未完成"
            issue = error is CancellationError ? "后台时间已用完，下次可继续同步。" : error.localizedDescription
        }
    }

    private struct RemoteHead {
        let manifest: SyncManifest
        let payload: SyncPayload
        let settings: AISettings?
        let assessments: [AssessmentMerge]
        let english: [EnglishAttempt]?
        let legacyKeys: [String]
    }

    private struct AssessmentMerge {
        let path: String
        let courseKey: String
        let remote: QuestionAssessmentArchive
        let merged: QuestionAssessmentArchive
    }

    private func readHead(_ configuration: PersonalSyncConfiguration, revision: String,
                          sources: [CourseSource], ai: AIWorkspace, token: String, forcePath: String?, scope: PersonalSyncScope) async throws -> RemoteHead {
        let repo = configuration.repository
        async let manifestRead = client.read(repository: repo, path: Self.manifestPath, branch: revision, token: token)
        async let dataRead: GitHubFile? = scope.englishOnly ? nil : client.read(repository: repo, path: Self.dataPath, branch: revision, token: token)
        async let configRead: GitHubFile? = scope.englishOnly ? nil : client.read(repository: repo, path: Self.configPath, branch: revision, token: token)
        let (manifestFile, file, configFile) = try await (manifestRead, dataRead, configRead)
        let manifest = try SyncDecoding.manifest(manifestFile?.data)
        try validateOwnership(Self.dataPath, file: file, manifest: manifest, forcePath: forcePath)
        try validateOwnership(Self.configPath, file: configFile, manifest: manifest, forcePath: forcePath)
        let payload = try SyncDecoding.payload(file?.data)
        let legacyKeys = sources.filter { $0.repository?.fullName.lowercased() == repo.fullName.lowercased() }.map(\.learningKey)
        guard payload.courseKey.isEmpty || legacyKeys.contains(payload.courseKey) else {
            throw ReaderError.course("旧同步记录属于未匹配的课程。请先添加原课程，再从原同步目标读取。")
        }
        let settings = try configFile.map { try JSONDecoder().decode(AISettings.self, from: $0.data) }
        var assessments: [AssessmentMerge] = []
        if configuration.assessments, !scope.englishOnly {
            let local = try ai.assessments.snapshot()
            let keys = Set(local.records.map { $0.reference.courseKey } + local.deleted.values.map(\.courseKey))
            let known = Dictionary(uniqueKeysWithValues: keys.map { (QuestionAssessmentSyncFile.path(for: $0), $0) })
            let tracked = manifest.files.keys.filter { $0.hasPrefix(".zhixu/assessments/") && $0.hasSuffix(".json") }
            for path in Set(known.keys).union(tracked).sorted() {
                try Task.checkCancellation()
                let file = try await client.read(repository: repo, path: path, branch: revision, token: token)
                try validateOwnership(path, file: file, manifest: manifest, forcePath: forcePath)
                let decoded = try file.map { try QuestionAssessmentSyncFile.decode($0.data, path: path) }
                guard let courseKey = decoded?.0 ?? known[path] else { continue }
                let remote = decoded?.1 ?? .init()
                assessments.append(.init(path: path, courseKey: courseKey, remote: remote,
                                         merged: try local.forCourse(courseKey).merged(with: remote)))
            }
        }
        var english: [EnglishAttempt]?
        if configuration.englishRecords == true, scope.readsEnglishRecords {
            let file = try await client.read(repository: repo, path: Self.englishPath, branch: revision, token: token)
            try validateOwnership(Self.englishPath, file: file, manifest: manifest, forcePath: forcePath)
            let records = try await BackgroundWork.run {
                try file.map { try JSONDecoder().decode([EnglishAttempt].self, from: $0.data) } ?? []
            }
            guard Set(records.map(\.id)).count == records.count else { throw CocoaError(.fileReadCorruptFile) }
            english = records.map(\.syncCopy).sorted { $0.id.uuidString < $1.id.uuidString }
        }
        return RemoteHead(manifest: manifest, payload: payload, settings: settings, assessments: assessments, english: english,
                          legacyKeys: configuration.branch == "zhixu" && !payload.courseKey.isEmpty ? [payload.courseKey] : [])
    }

    private func validateOwnership(_ path: String, file: GitHubFile?, manifest: SyncManifest, forcePath: String?) throws {
        if file != nil, manifest.files[path]?.createdBy != "zhixu", forcePath != path { throw SyncOwnershipError.external(path) }
    }

    private func capture(ai: AIWorkspace, journal: LearningJournal, classroom: ClassroomWorkspace) throws -> SyncPayload {
        ai.study.flush()
        if let issue = ai.annotations.issue ?? ai.study.issue ?? classroom.issue ?? journal.issue { throw ReaderError.course(issue) }
        var value = SyncPayload()
        value.annotations = ai.annotations.items
        value.studies = try ai.study.allRecordsChecked()
        value.lessons = classroom.lessons
        value.journal = journal.archive
        return value
    }

    private func recordConflicts(local: SyncPayload, remote: SyncPayload, baseline: SyncPayload?,
                                 merged: SyncPayload, target: String) {
        guard let baseline else { return }
        let conflicts = local.conflicts(against: remote, baseline: baseline, merged: merged)
        guard !conflicts.isEmpty else { return }
        let report = SyncConflictReport(target: target, detectedAt: .now, conflicts: conflicts, archivePath: nil)
        guard report.signature != lastConflictSignature else { return }
        var saved = report
        if let url = try? SyncConflictArchive.save(report) { saved.archivePath = url.path }
        lastConflictSignature = report.signature
        lastConflictReport = saved
    }

    private func apply(_ payload: SyncPayload, ai: AIWorkspace, journal: LearningJournal, classroom: ClassroomWorkspace) throws {
        let deleted = payload.deletedKeys ?? [:]
        for item in ai.annotations.items where deleted["annotation:" + item.id.uuidString] != nil {
            guard ai.annotations.delete(item) else { throw ReaderError.course(ai.annotations.issue ?? "无法应用批注删除记录。") }
        }
        let removedStudyIDs = Set(ai.study.records.filter { deleted["study:" + $0.id.uuidString] != nil }.map(\.id))
        if !removedStudyIDs.isEmpty {
            ai.study.delete(removedStudyIDs)
            if let issue = ai.study.issue { throw ReaderError.course(issue) }
        }
        for item in classroom.lessons where deleted["lesson:" + item.id.uuidString] != nil {
            classroom.delete(item.id)
            if let issue = classroom.issue { throw ReaderError.course(issue) }
        }
        let removedChapters = Set(journal.archive.chapters.filter { deleted["chapter:" + $0.id.uuidString] != nil }.map(\.id))
        if !removedChapters.isEmpty {
            journal.removeSyncedChapters(removedChapters)
            if let issue = journal.issue { throw ReaderError.course(issue) }
        }
        ai.annotations.merge(payload.annotations)
        if let issue = ai.annotations.issue { throw ReaderError.course(issue) }
        ai.study.merge(payload.studies)
        if let issue = ai.study.issue { throw ReaderError.course(issue) }
        classroom.merge(payload.lessons)
        if let issue = classroom.issue { throw ReaderError.course(issue) }
        journal.merge(payload.journal)
        if let issue = journal.issue { throw ReaderError.course(issue) }
    }

    private func scheduleRefresh(now: Date) {
        guard transport == .github, let configuration, configuration.automatic else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshID)
            requestedWake = nil
            nextScheduled = nil
            return
        }
        let zone = effectiveTimeZoneID ?? configuration.timeZoneID
        let doneToday = receipt?.target == configuration.key && receipt?.automaticDay == PersonalSyncDay.key(now, zone: zone)
        let earliest = PersonalSyncDay.earliest(now, zone: zone, time: configuration.earliestTime, tomorrow: doneToday)
        let scheduled = max(earliest, nextAttempt ?? .distantPast)
        let foreground = configuration.earliestTime == nil ? nil : scheduled
        if nextScheduled != foreground { nextScheduled = foreground }
        let wake = scheduled > now ? scheduled : now.addingTimeInterval(60)
        if let requestedWake, requestedWake == wake ||
            (configuration.earliestTime == nil && abs(requestedWake.timeIntervalSince(wake)) < 120) { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        request.earliestBeginDate = wake
        do {
            try BGTaskScheduler.shared.submit(request)
            requestedWake = wake
        } catch {
            requestedWake = nil
        }
    }
}
