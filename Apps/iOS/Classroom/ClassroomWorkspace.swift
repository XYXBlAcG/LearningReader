import SwiftUI
import LearningCore
import PDFKit
import AICore

enum ClassroomDraftApplyMode { case replace, append }

@MainActor final class ClassroomWorkspace:ObservableObject {
    @Published private(set) var lessons:[ClassroomLesson]=[]
    @Published var issue:String?
    @Published private(set) var running:UUID?
    @Published private(set) var status=""
    @Published private(set) var deletedAttachment:ClassroomAttachment?
    private var deletedLessonID:UUID?
    private var draftTaskID: UUID?
    private var chats: [UUID: ClassroomChatSession] = [:]
    private var store:ClassroomStore?
    private var pendingInboxContext: ClassroomInbox.Context?
    private var draining = false
    private let inbox = ClassroomInbox(root: URL.documentsDirectory.appendingPathComponent(ClassroomInbox.folderName))

    init(root: URL = URL.applicationSupportDirectory.appendingPathComponent("LearningReader/Classroom")) {
        do {
            let loaded = try ClassroomStore(root: root)
            store = loaded
            lessons = loaded.lessons
        } catch { issue = error.localizedDescription }
    }

    func today(course: ClassroomInboxCourse?, source: LearningLocation?, at date: Date = .now,
               timeZoneID: String = TimeZone.current.identifier) throws -> ClassroomLesson {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZoneID) ?? .current
        if let current = lessons.filter({ lesson in
            let key = lesson.course?.key ?? lesson.source?.courseKey
            return key == course?.key && calendar.isDate(lesson.date, inSameDayAs: date)
        }).max(by: { $0.date < $1.date }) {
            return current
        }
        let title = course?.title ?? "未归档手记"
        var lesson = ClassroomLesson(title: title, source: source, date: date)
        lesson.course = course
        guard save(lesson) else { throw CocoaError(.fileWriteUnknown) }
        return lesson
    }

    func record(notes: String = "", files: [ClassroomCaptureFile] = [], lessonID: UUID) throws -> ClassroomLesson {
        guard let store, let current = lessons.first(where: { $0.id == lessonID }) else { throw CocoaError(.fileNoSuchFile) }
        let packet = try ClassroomInboxPacket(course: current.course, date: .now, notes: notes, files: files)
        let result = try store.receive(packet, files: files, in: current)
        lessons = store.lessons
        return result
    }

    func receive(_ packet: ClassroomInboxPacket, files: [ClassroomCaptureFile]) throws -> ClassroomLesson {
        guard let store else { throw CocoaError(.fileReadUnknown) }
        if let existing = lessons.first(where: { $0.receivedCaptures?.contains(packet.id) == true }) { return existing }
        let lesson = try today(course: packet.course, source: nil, at: packet.date, timeZoneID: packet.timeZoneID)
        let result = try store.receive(packet, files: files, in: lesson)
        lessons = store.lessons
        return result
    }

    func refreshInbox(courses: [ClassroomInboxCourse], selected: String?) async {
        pendingInboxContext = .init(courses: courses, selected: selected)
        guard !draining else { return }
        draining = true
        defer { draining = false }
        let inbox = inbox
        while let context = pendingInboxContext {
            pendingInboxContext = nil
            do {
                let pending = try await BackgroundWork.run {
                    try inbox.publish(context)
                    return try inbox.pending()
                }
                var failures = 0
                for item in pending {
                    do {
                        let packet = try item.packet.get()
                        _ = try receive(packet, files: inbox.contents(of: packet))
                        try FileManager.default.removeItem(at: item.folder)
                    } catch { failures += 1 }
                }
                if failures > 0 { issue = "有 \(failures) 批资料未能归档，原件仍在课堂收件箱。" }
            } catch { issue = "无法读取课堂收件箱：" + error.localizedDescription }
        }
    }
    @discardableResult func save(_ lesson:ClassroomLesson,updateTimestamp:Bool=true)->Bool {var lesson=lesson;if updateTimestamp{lesson.updatedAt=Date()};do{guard let store else{throw CocoaError(.fileReadUnknown)};try store.save(lesson);lessons=store.lessons;issue=nil;return true}catch{issue=error.localizedDescription;return false}}
    func delete(_ id:UUID){do{try store?.delete(id);lessons=store?.lessons ?? []}catch{issue=error.localizedDescription}}
    @discardableResult func saveNoteMarkdown(_ markdown:String,lessonID:UUID)->Bool {
        guard var lesson=lessons.first(where:{$0.id==lessonID}) else{return false}
        lesson.noteMarkdown=markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : markdown
        return save(lesson)
    }
    @discardableResult func applyDraft(_ draftID:UUID,lessonID:UUID,mode:ClassroomDraftApplyMode)->Bool {
        guard var lesson=lessons.first(where:{$0.id==lessonID}),let draft=lesson.drafts.first(where:{$0.id==draftID}) else{return false}
        let incoming=draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch mode {
        case .replace: lesson.noteMarkdown=incoming
        case .append:
            let current=lesson.resolvedNoteMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
            lesson.noteMarkdown=current.isEmpty ? incoming : current+"\n\n"+incoming
        }
        return save(lesson)
    }
    @discardableResult func deleteDraft(_ draftID:UUID,from lessonID:UUID)->Bool {
        guard var lesson=lessons.first(where:{$0.id==lessonID}),let draft=lesson.drafts.first(where:{$0.id==draftID}) else{return false}
        // 旧课堂的正式笔记可能正回退显示这份已确认草稿，先固化正文再删除。
        if lesson.noteMarkdown==nil,lesson.confirmedDraft?.id==draft.id {lesson.noteMarkdown=lesson.resolvedNoteMarkdown}
        lesson.drafts.removeAll{$0.id==draftID}
        return save(lesson)
    }
    @discardableResult func updateNote(_ noteID:UUID,text:String,in lessonID:UUID)->Bool {
        let trimmed=text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else{issue="随手记内容不能为空。";return false}
        guard var lesson=lessons.first(where:{$0.id==lessonID}),let index=lesson.notes?.firstIndex(where:{$0.id==noteID}),let note=lesson.notes?[index] else{return false}
        lesson.notes?[index]=ClassroomNote(id:note.id,date:note.date,text:trimmed)
        return save(lesson)
    }
    @discardableResult func deleteNote(_ noteID:UUID,from lessonID:UUID)->Bool {
        guard var lesson=lessons.first(where:{$0.id==lessonID}),lesson.notes?.contains(where:{$0.id==noteID})==true else{return false}
        lesson.notes?.removeAll{$0.id==noteID}
        return save(lesson)
    }
    func deleteAttachment(_ item:ClassroomAttachment,from lessonID:UUID){
        guard var lesson=lessons.first(where:{$0.id==lessonID}),lesson.attachments.contains(where:{$0.id==item.id}) else{return}
        lesson.attachments.removeAll{$0.id==item.id}
        do{try store?.trash(item)}catch{issue=error.localizedDescription;return}
        if save(lesson){deletedAttachment=item;deletedLessonID=lessonID}
    }
    func undoDeleteAttachment(){
        guard let item=deletedAttachment,let lessonID=deletedLessonID,var lesson=lessons.first(where:{$0.id==lessonID}) else{return}
        do{try store?.restore(item)}catch{issue=error.localizedDescription;return}
        if !lesson.attachments.contains(where:{$0.id==item.id}){lesson.attachments.append(item)}
        if save(lesson){deletedAttachment=nil;deletedLessonID=nil}
    }
    func merge(_ incoming:[ClassroomLesson]){
        for lesson in incoming {
            let merged=lessons.first(where:{$0.id==lesson.id}).map{lesson.merged(with:$0)} ?? lesson
            _=save(merged,updateTimestamp:false)
        }
    }
    func file(_ item: ClassroomAttachment) throws -> URL {
        guard let store else { throw CocoaError(.fileReadUnknown) }
        return try store.referencedFile(item)
    }
    func cancel() {
        guard let draftTaskID else { return }
        AssistantBackgroundTasks.shared.cancel(draftTaskID)
        status = "正在取消…"
    }
    func chat(id: UUID) -> ClassroomChatSession? { chats.values.first { $0.id == id } }
    func chat(lessonID: UUID) -> ClassroomChatSession? { chats[lessonID] }
    func keep(_ chat: ClassroomChatSession) { chats[chat.lesson.id] = chat }
    func contextMessages(_ lesson: ClassroomLesson, sources: [ClassroomAttachment], courseContext: String? = nil) async throws -> [AIMessage] {
        try await prepareContext(lesson, sources: sources, courseContext: courseContext).messages
    }

    private struct SourceContext {
        var messages: [AIMessage]
        var pages: [UUID: [Int]] = [:]
    }

    private func prepareContext(_ lesson: ClassroomLesson, sources: [ClassroomAttachment], courseContext: String? = nil) async throws -> SourceContext {
        let date = lesson.date.formatted(Date.ISO8601FormatStyle().year().month().day())
        let path = lesson.source?.path ?? ""
        let parts = path.split(separator: "/").map(String.init)
        let subject = parts.count > 1 && ["数学笔记", "数学练习"].contains(parts[0]) ? parts[1] : (parts.first ?? "")
        var result = SourceContext(messages: [.init(role: .user, text: "课堂：\(lesson.title)\n课程章节：\(lesson.source?.title ?? "未关联")\n学科：\(subject)\n课程文档：\(path)\n课堂日期：\(date)\n我的关键词：\n\(lesson.combinedKeywords)\n关键词只代表我的速记，用于判断重点。")])
        if let courseContext, !courseContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result.messages.append(.init(role: .user, text: "[课程原文] 仅用于术语和上下文。\n" + String(courseContext.prefix(50_000))))
        }
        for (index, item) in sources.enumerated() {
            try Task.checkCancellation()
            let label = "S\(index + 1)"
            let url = try file(item)
            switch item.kind {
            case .text:
                let text = try await BackgroundWork.run { try String(contentsOf: url, encoding: .utf8) }
                result.messages.append(.init(role: .user, text: "[\(label)] \(item.name)\n" + text))
            case .image:
                let image = try AIImageProcessor.prepare(data: Data(contentsOf: url))
                guard let data = image.jpegData(compressionQuality: 0.8) else { throw AIError.invalidStream }
                result.pages[item.id] = [1]
                result.messages.append(.init(role: .user, text: "[\(label) p1] \(item.name)", image: .init(data: data, mimeType: "image/jpeg")))
            case .pdf:
                guard let pdf = PDFDocument(url: url), pdf.pageCount > 0 else { throw AIError.generation("无法读取课件《\(item.name)》。") }
                let numbers = item.selectedPages ?? (pdf.pageCount <= 20 ? Array(1...pdf.pageCount) : [])
                guard !numbers.isEmpty, numbers.count <= 20 else { throw AIError.generation("请为《\(item.name)》选择最多 20 页。") }
                for number in numbers.sorted() {
                    try Task.checkCancellation()
                    guard number > 0, let page = pdf.page(at: number - 1) else { throw AIError.generation("课件页码无效") }
                    let image = page.thumbnail(of: CGSize(width: 1400, height: 1800), for: .mediaBox)
                    guard let data = image.jpegData(compressionQuality: 0.8) else { throw AIError.invalidStream }
                    result.messages.append(.init(role: .user, text: "[\(label) p\(number)] \(item.name)\n" + (page.string ?? ""), image: .init(data: data, mimeType: "image/jpeg")))
                    await Task.yield()
                }
                result.pages[item.id] = numbers
            case .presentation:
                guard item.supportsAnalysis else { throw AIError.generation("请将《\(item.name)》导出为 PDF 或 PPTX 后整理。") }
                let presentation = ClassroomPresentation(url: url)
                let selected = item.selectedPages?.sorted()
                let pages = try await BackgroundWork.run { try presentation.pages(selected) }
                let readable = pages.filter { !$0.text.isEmpty }
                guard !readable.isEmpty else { throw AIError.generation("《\(item.name)》选中页没有可提取的文字，可导出为 PDF 后再整理。") }
                result.pages[item.id] = readable.map(\.number)
                let text = readable.map { "[\(label) p\($0.number)]\n" + $0.text }.joined(separator: "\n\n")
                result.messages.append(.init(role: .user, text: "课件《\(item.name)》的幻灯片文字：\n" + text))
            }
        }
        try AIInputBudget.validate(result.messages)
        return result
    }
    @discardableResult
    func generate(_ lesson: ClassroomLesson, selected: Set<UUID>, ai: AIWorkspace, resuming id: UUID? = nil) -> Bool {
        guard running == nil else { return false }
        if id == nil {
            guard lessons.contains(where: { $0.id == lesson.id }) else { return false }
        }
        let id = id ?? UUID()
        var inputLesson = lesson
        inputLesson.drafts = []
        let started = AssistantBackgroundTasks.shared.start(.init(kind: .classroom, id: lesson.id, resultID: id),
            detail: lesson.title, input: .classroomDraft(inputLesson, selected: selected), onEnd: { error in
                self.running = nil
                self.draftTaskID = nil
                self.issue = error?.localizedDescription
                if let error {
                    self.status = AIConnectivity.permitsResume(error) ? "等待网络恢复" : "整理失败，原资料已保留"
                } else {
                    self.status = Task.isCancelled ? "整理已暂停，原资料已保留" : "整理已完成，草稿待确认"
                }
            }) {
            guard let existing = self.lessons.first(where: { $0.id == lesson.id }) else { throw CocoaError(.fileNoSuchFile) }
            if existing.drafts.contains(where: { $0.id == id }) { return }
            let draft: ClassroomDraft
            if let saved = try AssistantResumeStore.shared.response(ClassroomDraft.self, id: id) {
                draft = saved
            } else {
                let sources = lesson.attachments.filter { selected.contains($0.id) }
                let context = try await self.prepareContext(lesson, sources: sources)
                let messages = context.messages
                let images = messages.contains { $0.image != nil }
                guard let profile = ai.settings.profile(forImage: images) else { throw images ? AIError.imageUnsupported : AIError.configuration }
                let system = AIPrompts.classroomNote + "\n\n" + ai.settings.formulaRules
                let request = AIRequest(profile: profile, key: try ai.key(for: profile), system: system, messages: messages, sessionID: lesson.id.uuidString)
                self.status = "正在思考…"
                let buffer = AssistantTextBuffer()
                try await AIClient().generate(request, onThinking: { _ in }, onText: { await buffer.set($0) })
                draft = ClassroomDraft(id: id, text: AIOutputMarkdown.note(await buffer.text), sources: sources, keywords: lesson.combinedKeywords, model: profile.modelID, citedPages: context.pages)
                try Task.checkCancellation()
                try AssistantResumeStore.shared.saveResponse(draft, id: id)
            }
            try Task.checkCancellation()
            guard var current = self.lessons.first(where: { $0.id == lesson.id }) else { throw CocoaError(.fileNoSuchFile) }
            guard !current.drafts.contains(where: { $0.id == id }) else { return }
            current.drafts.append(draft)
            guard self.save(current) else { throw CocoaError(.fileWriteUnknown) }
        }
        if started {
            running = lesson.id
            draftTaskID = id
            status = "准备课堂资料…"
            issue = nil
        }
        return started
    }
}
