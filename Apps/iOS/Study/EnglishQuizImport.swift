import Foundation
import LearningCore
import UniformTypeIdentifiers

struct EnglishQuizIncoming: Sendable {
    let data: Data
    var sharedEntry: EnglishQuizShareInbox.Entry?
}

extension EnglishQuizShareInbox {
    static let appInbox = Self(root: URL.documentsDirectory.appendingPathComponent(ClassroomInbox.folderName))
}

struct EnglishQuizImport: Sendable, Identifiable {
    static let documentType = EnglishQuizShareInbox.markdownType
    let review: EnglishQuizReview
    let data: Data
    let path: String
    let previous: Data?
    var id: String { path }

    static func load(_ url: URL) throws -> Data {
        do { return try EnglishQuizShareInbox.readFile(url) }
        catch let error as CocoaError where error.code == .fileReadTooLarge {
            throw ReaderError.course("请选择不超过 2 MB 的 Markdown 复习包。")
        }
    }

    init(data: Data, course: IndexedCourse) throws {
        guard let markdown = String(data: data, encoding: .utf8),
              let review = try EnglishQuizReview.read(markdown: markdown) else {
            throw ReaderError.course("找不到 quiz-review 题块，请选择知序英语复习包。")
        }
        guard let section = course.manifest.sections.first(where: { $0.kind == .exercise }) else {
            throw ReaderError.course("所选课程没有练习目录。")
        }
        let reviews = try EnglishQuizReview.catalog(in: course)
        let existing = reviews.first { $0.value.id == review.id }
        let path = existing?.key ?? (section.path == "." ? "" : section.path + "/") + "quiz-review/" + review.id + ".md"
        if let old = existing?.value {
            for quiz in review.quizzes {
                guard let prior = old.quizzes.first(where: { $0.id == quiz.id }) else { continue }
                guard prior == quiz || quiz.paper.revision > prior.paper.revision else {
                    throw ReaderError.course("Quiz \(quiz.id) 内容有变动，请增加 paper.revision。")
                }
            }
        }
        try EnglishQuizReview.validateImport(review, replacing: path, in: course)
        self.review = review
        self.data = data
        self.path = path
        if existing != nil {
            previous = try Data(contentsOf: CoursePath.file(path, in: course.root))
        } else {
            guard !course.documents.contains(where: { $0.path.caseInsensitiveCompare(path) == .orderedSame }) else {
                throw ReaderError.course("已有文件占用此路径，请调整课文 ID。")
            }
            previous = nil
        }
    }
}

extension ReaderModel {
    func vocabularyImportCourse(preferred: String?) async throws -> CourseSource {
        await start()
        if let preferred, let existing = library.sources.first(where: { $0.id == preferred }) { return existing }
        return try await localVocabularyCourse()
    }

    private func localVocabularyCourse() async throws -> CourseSource {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        let root = support.appendingPathComponent("LearningReader/PersonalEnglish", isDirectory: true)
        if let existing = library.sources.first(where: { $0.localPath == root.path }) { return existing }
        guard !preparing, draft == nil else { throw ReaderError.course("请先完成当前课程导入。") }
        try await BackgroundWork.run {
            let lesson = root.appendingPathComponent("exercises", isDirectory: true)
            try FileManager.default.createDirectory(at: lesson, withIntermediateDirectories: true)
            let manifest = CourseManifest(schemaVersion: 1, title: "我的英语", entry: "exercises/README.md",
                                          sections: [.init(kind: .exercise, path: "exercises", title: "课文练习")], assets: [])
            try JSONEncoder().encode(manifest).write(to: root.appendingPathComponent("course.json"), options: .atomic)
            try Data("# 我的英语\n".utf8).write(to: lesson.appendingPathComponent("README.md"), options: .atomic)
        }
        await previewLocal(root, markdown: false, excluding: [])
        guard draft?.source.localPath == root.path, let course = await acceptDraft(selectAfterImport: false) else {
            throw ReaderError.course(issue ?? "无法创建本地英语课程。")
        }
        return course
    }

    func saveEnglishQuizReview(_ input: EnglishQuizImport, source: CourseSource) async throws {
        let target = try await agentCourseTarget(courseID: source.id, path: input.path)
        let snapshot = try await agentSnapshot(courseID: source.id)
        let checked = try await BackgroundWork.run { try EnglishQuizImport(data: input.data, course: snapshot.course) }
        guard checked.path == input.path, checked.previous == input.previous else {
            throw ReaderError.course("课程文件已变动，请重新预览。")
        }
        if input.previous == input.data { return }
        if let previous = input.previous {
            if source.localPath != nil {
                try await withLocalRepository(source) { root in
                    let course = source.configuration.root.isEmpty ? root : try CoursePath.file(source.configuration.root, in: root)
                    let file = try CoursePath.file(input.path, in: course)
                    try await BackgroundWork.run {
                        guard try Data(contentsOf: file) == previous else { throw ReaderError.course("课程文件已变动，请重新预览。") }
                        try input.data.write(to: file, options: .atomic)
                    }
                }
                if selected?.id == source.id { await refreshSelected() }
                return
            }
            let store = SnapshotStore(directory: sourceDirectory(source))
            let workspace = courseWorkspace(source)
            try await BackgroundWork.run {
                guard let base = try store.current() else { throw ReaderError.invalidSnapshot }
                try workspace.stageRevision(data: input.data, path: input.path, expected: previous, base: base)
            }
            try await reloadLocalCourse(source)
        } else {
            let result = try await saveAgentCourseFile(target, markdown: String(decoding: input.data, as: UTF8.self))
            if let issue = result.refreshIssue { throw ReaderError.course(issue) }
        }
    }
}
