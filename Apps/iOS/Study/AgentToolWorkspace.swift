import Foundation
import LearningCore
import AICore
import PDFKit
import PracticeCore

struct AgentExerciseDraft:Codable,Identifiable {
    var id=UUID()
    let title:String
    let question:String
    let answer:String
    let source:StudySource?
    let kind:String
    var verification="unverified"
    var date=Date()
}
@MainActor final class AgentToolWorkspace {
    static let shared=AgentToolWorkspace()
    private weak var model:ReaderModel?
    private weak var ai:AIWorkspace?
    private weak var classroom:ClassroomWorkspace?
    private weak var journal:LearningJournal?
    private weak var pdfs:LocalPDFLibrary?
    let staging:AgentStagingStore
    private let draftsURL:URL
    init(draftsURL:URL?=nil) {
        self.draftsURL=draftsURL ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("LearningReader/AgentNotes/exercises.json")
        staging=AgentStagingStore(root:self.draftsURL.deletingLastPathComponent().appendingPathComponent("StagedOutputs"))
    }
    func connect(model:ReaderModel,ai:AIWorkspace,classroom:ClassroomWorkspace,journal:LearningJournal,pdfs:LocalPDFLibrary?=nil){self.model=model;self.ai=ai;self.classroom=classroom;self.journal=journal;self.pdfs=pdfs}
    func execute(tool name: String, arguments: [String: String], operationID: UUID? = nil,
                 notes: AgentNoteStore? = nil, state: AgentRunState? = nil) async -> AgentToolResult? {
        let call = AgentContentRequest.canonicalToolCall(.init(tool: name, arguments: arguments))
        let tool = call.tool, a = call.arguments
        guard AgentToolDefinition.all.first(where: { $0.name == tool })?.scope == .workspace else { return nil }
        do {
            if tool == AgentContentRequest.tool {
                let request = try AgentContentRequest(arguments: a)
                return try await create(request, operationID: operationID ?? UUID(), notes: notes ?? .shared, state: state)
            }
            guard let model,let ai,let classroom,let journal else{throw ReaderError.course("资料工作区尚未就绪")}
            let offset=max(0,Int(a["offset"] ?? "0") ?? 0),limit=min(50,max(1,Int(a["limit"] ?? "20") ?? 20))
            switch tool {
            case "get_library_overview":return .ok(try json(["courses":model.library.sources.count,"annotations":ai.annotations.items.count,"studies":ai.study.records.count,"practice":ai.practice.items.count,"classroom":classroom.lessons.count,"journal":journal.archive.events.count,"exercises":try drafts().count,"questionAssessments":ai.assessments.archive.records.count,"stagedOutputs":try staging.list().count,"selectedCourseID":model.selected?.id ?? "","countsAreMetadataOnly":true]))
            case "list_local_pdfs":
                guard let pdfs else{throw ReaderError.course("PDF 资料库尚未就绪")}
                return .ok(try page(pdfs.files.map{["id":$0.id.uuidString,"name":$0.name]},offset:offset,limit:limit))
            case "read_pdf":
                let url:URL
                if let lessonID=a["lessonID"],let lesson=classroom.lessons.first(where:{$0.id.uuidString.lowercased()==lessonID.lowercased()}),let item=lesson.attachments.first(where:{$0.id.uuidString.lowercased()==a["id"]?.lowercased() && $0.kind == .pdf}){url=try classroom.file(item)}
                else{guard let pdfs,let item=pdfs.files.first(where:{$0.id.uuidString.lowercased()==a["id"]?.lowercased()}) else{throw ReaderError.course("未找到已导入 PDF")};url=pdfs.fileURL(for:item)}
                guard let document=PDFDocument(url:url) else{throw ReaderError.course("PDF 无法解析")}
                let start=max(1,Int(a["page"] ?? "1") ?? 1),count=min(5,max(1,Int(a["pages"] ?? "1") ?? 1))
                guard start<=document.pageCount else{throw ReaderError.course("页码超过 PDF 总页数")}
                let end=min(document.pageCount,start+count-1)
                let pages=(start...end).map{number->[String:Any] in let text=document.page(at:number-1)?.string ?? "";return ["page":number,"text":String(text.prefix(12000)),"totalCharacters":text.count,"needsImageRecognition":text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty]}
                return .ok(try json(["totalPages":document.pageCount,"pages":pages,"nextPage":end<document.pageCount ? end+1:NSNull()]))
            case "list_courses":return .ok(try page(model.library.sources.map{["id":$0.id,"title":$0.title,"kind":$0.localPath==nil ? "github":"local"]},offset:offset,limit:limit))
            case "list_files","search_course","read_file":
                let snapshot=try await model.agentSnapshot(courseID:a["courseID"] ?? model.selected?.id ?? "")
                if tool=="read_file" {
                    guard let item=snapshot.course.documents.first(where:{$0.path==a["path"] && (a["kind"]==nil || $0.kind.rawValue==a["kind"])}) else{throw ReaderError.course("找不到该文件，请从 list_files 选择真实路径和 kind")}
                    let start=min(offset,item.source.count),size=min(12000,max(1,Int(a["limit"] ?? "8000") ?? 8000))
                    return .ok(try json(["path":item.path,"kind":item.kind.rawValue,"revision":snapshot.revision,"totalCharacters":item.source.count,"offset":start,"nextOffset":start+size<item.source.count ? start+size:NSNull(),"content":String(item.source.dropFirst(start).prefix(size))]))
                }
                if tool == "search_course", let query = a["query"] {
                    let hits = try await CatalogIndexCache.shared.results(for: snapshot, query: query, limit: snapshot.course.documents.count)
                    let rows: [[String: Any]] = hits.map {
                        ["path": $0.path, "kind": $0.kind.rawValue, "anchor": $0.anchor ?? "", "title": $0.title, "heading": $0.heading ?? "", "snippet": $0.snippet ?? ""]
                    }
                    return .ok(try page(rows, offset: offset, limit: limit))
                }
                let query=a["query"] ?? ""
                let items=snapshot.course.documents.filter{query.isEmpty || $0.path.localizedCaseInsensitiveContains(query) || $0.source.localizedCaseInsensitiveContains(query)}
                return .ok(try page(items.map{["path":$0.path,"kind":$0.kind.rawValue,"characters":$0.source.count]},offset:offset,limit:limit))
            case "list_user_data","read_user_data":
                let requestedType = a["type"]
                let types = try requestedType.map { value in
                    guard let type = PersonalDataKind(rawValue: value) else {
                        throw ReaderError.course("\(tool).type 无效，可选：\(PersonalDataKind.allCases.map(\.rawValue).joined(separator: "/"))")
                    }
                    return [type]
                } ?? PersonalDataKind.allCases
                if tool == "read_user_data", let type = types.first {
                    guard let id = UUID(uuidString: a["id"] ?? ""),
                          let row = try personalData(type, id: id, ai: ai, classroom: classroom, journal: journal).first else {
                        throw ReaderError.course("未找到记录，请使用资料索引中的 ID")
                    }
                    let content=try json(sanitized(row)),start=min(offset,content.count),size=min(12000,max(1,Int(a["limit"] ?? "8000") ?? 8000))
                    return .ok(try json(["content":String(content.dropFirst(start).prefix(size)),"offset":start,"totalCharacters":content.count,"nextOffset":start+size<content.count ? start+size:NSNull()]))
                }
                let query = a["query"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if requestedType == PersonalDataKind.assessments.rawValue {
                    let assessments = try ai.assessments.snapshot()
                    let key: String?
                    if let courseID = a["courseID"] {
                        guard let course = model.library.sources.first(where: { $0.id == courseID }) else {
                            throw ReaderError.course("课程不存在，请先使用 list_courses")
                        }
                        key = course.learningKey
                    } else { key = nil }
                    let dates = ISO8601DateFormatter()
                    func date(_ field: String) throws -> Date? {
                        guard let value = a[field] else { return nil }
                        guard let date = dates.date(from: value) else {
                            throw ReaderError.course(field + " 使用 ISO 8601 时间，例如 2026-11-22T00:00:00+08:00")
                        }
                        return date
                    }
                    let mastery = a["mastery"].flatMap(QuestionAssessment.Mastery.init(rawValue:))
                    guard a["mastery"] == nil || mastery != nil else { throw ReaderError.course("mastery 参数无效") }
                    let records = assessments.matching(courseKey: key, query: query, since: try date("since"), before: try date("before"), mastery: mastery)
                    let rows = records.map { item -> [String: Any] in
                        let source = item.reference.source
                        return ["id": item.id.uuidString, "title": item.reference.title, "type": PersonalDataKind.assessments.rawValue,
                                "path": source.path, "anchor": source.anchor, "kind": source.kind,
                                "courseID": model.library.sources.first(where: { $0.learningKey == item.reference.courseKey })?.id ?? source.courseID,
                                "date": dates.string(from: item.date), "mastery": item.mastery.rawValue,
                                "firstStep": item.firstStep?.rawValue as Any? ?? NSNull(),
                                "obstacle": item.obstacle?.rawValue as Any? ?? NSNull(),
                                "selfReportedReflectionPreview": item.reflection.map { String($0.prefix(180)) } as Any? ?? NSNull(),
                                "verification": item.verification.map { ["method": $0.method.rawValue, "verdict": $0.verdict.rawValue, "basis": $0.basis.rawValue] } as Any? ?? NSNull()]
                    }
                    return .ok(try page(rows, offset: offset, limit: limit))
                }
                var rows: [[String: Any]] = []
                var unavailable: [String] = []
                for type in types {
                    do {
                        let records = try personalData(type, ai: ai, classroom: classroom, journal: journal)
                        for record in records {
                            let title = record["title"] as? String ?? type.label
                            let fields = [title, type.label, record["search"] as? String ?? ""]
                            guard query.isEmpty || fields.contains(where: { $0.localizedCaseInsensitiveContains(query) }) else { continue }
                            rows.append(["id": record["id"] ?? "", "title": String(title.prefix(160)), "type": type.rawValue])
                        }
                    } catch {
                        if requestedType != nil { throw error }
                        unavailable.append(type.rawValue)
                    }
                }
                return .ok(try page(rows, offset: offset, limit: limit, unavailable: unavailable))
            case "list_exercises":return .ok(try page(try drafts().map{["id":$0.id.uuidString,"title":$0.title,"verification":$0.verification]},offset:offset,limit:limit))
            case "read_exercise":
                guard let item=try drafts().first(where:{$0.id.uuidString.lowercased()==a["id"]?.lowercased()}) else{throw ReaderError.course("未找到习题")}
                return .ok(try json(try objects([item])[0]))
            default:
                return .error("工具未实现："+tool)
            }
        }catch{return .error(error.localizedDescription)}
    }
    private func create(_ request: AgentContentRequest, operationID: UUID, notes: AgentNoteStore,
                        state: AgentRunState?) async throws -> AgentToolResult {
        let output: AgentStagedOutput
        switch request.payload {
        case .staged(let id):
            output = try staging.read(id)
        case .markdown(let title, let body):
            output = try staging.stage(id: operationID, title: title, body: body)
        case .exercise(let title, let parts):
            output = try staging.stage(id: operationID, title: title,
                                       body: AgentExerciseMarkdown.render(title: title, question: parts.question, answer: parts.answer),
                                       exercise: parts)
        }

        var metadata: [String: Any] = ["id": output.id.uuidString, "artifactID": output.id.uuidString,
            "title": output.title, "kind": request.kind.rawValue, "destination": request.destination.rawValue]
        do {
            if request.destination == .course {
                guard let model else { throw ReaderError.course("课程工作区尚未就绪。") }
                guard let id = request.courseID, model.library.sources.contains(where: { $0.id == id }) else {
                    throw PublicationFieldError(field: "courseID", message: "请从 list_courses 选择已添加的课程。")
                }
                guard let path = request.targetPath else {
                    throw PublicationFieldError(field: "targetPath", message: "请提供课程练习目录内的新 Markdown 路径。")
                }
                let target = try await model.agentCourseTarget(courseID: id, path: path)
                if request.kind == .paper {
                    let paper = try EnglishPaperGeneration.validated(output.body)
                    let snapshot = try await model.agentSnapshot(courseID: id)
                    let catalog = try await BackgroundWork.run { try EnglishPaper.catalog(in: snapshot.course) }
                    guard !catalog.contains(where: { $0.key != path && $0.value.id == paper.id }) else {
                        throw ReaderError.course("试卷 ID 已存在。请修改暂存的 paper.id 后重试。")
                    }
                }
                let approved = await ApprovalCenter.shared.request(.init(kind: .create,
                    title: request.kind == .paper ? "创建英语试卷" : "创建课程习题",
                    detail: target.description + "\n\n" + output.body, count: 1,
                    target: "\(target.source.title) · \(target.path)",
                    action: request.kind == .paper ? "新建 1 份英语试卷文件" : "新建 1 个课程习题文件",
                    impact: "仅在本地课程新增这个文件，不改动已有内容，也不上传 GitHub"))
                try Task.checkCancellation()
                guard approved else { throw PublicationDeclined() }
                let result = try await model.saveAgentCourseFile(target, markdown: output.body)
                metadata["targetPath"] = result.path
                metadata["courseID"] = id
                metadata["savedLocally"] = true
                metadata["uploadedToGitHub"] = false
                metadata["fingerprint"] = output.fingerprint
                metadata["duplicate"] = result.duplicate
                metadata["revision"] = result.revision
                metadata["refreshIssue"] = result.refreshIssue
                metadata["summary"] = result.refreshIssue == nil ? "已保存本地课程练习" : "已保存本地练习，目录待刷新"
            } else if request.kind == .note {
                if let old = notes.notes.first(where: { $0.id == output.id || ($0.title == output.title && $0.body == output.body) }) {
                    metadata["id"] = old.id.uuidString
                    metadata["duplicate"] = true
                } else {
                    if let state, state.created >= 5, !state.bulkApproved {
                        let approved = await ApprovalCenter.shared.request(.init(kind: .bulkCreate, title: "批量创建笔记",
                            detail: "当前已创建 \(state.created) 条笔记，是否继续？", count: state.created + 1,
                            target: "本地 AI 笔记库",
                            action: "继续创建第 \(state.created + 1) 条笔记",
                            impact: "仅继续保存本地 AI 笔记；本次任务内不再逐条询问，不改动课程文件"))
                        try Task.checkCancellation()
                        guard approved else { throw PublicationDeclined() }
                        state.bulkApproved = true
                    }
                    try Task.checkCancellation()
                    guard let note = notes.create(id: output.id, title: output.title, body: output.body) else {
                        throw ReaderError.course(notes.issue ?? "笔记保存失败。")
                    }
                    metadata["id"] = note.id.uuidString
                    state?.created += 1
                }
                metadata["summary"] = "已保存 AI 笔记"
            } else {
                guard let parts = output.exercise else {
                    throw ReaderError.course("此暂存只有 Markdown。保存到个人习题库时需要原来的题目和答案字段。")
                }
                var source: StudySource?
                if let path = request.sourcePath {
                    guard let model else { throw ReaderError.course("课程工作区尚未就绪。") }
                    let courseID = request.courseID ?? model.selected?.id ?? ""
                    let snapshot = try await model.agentSnapshot(courseID: courseID)
                    guard let file = snapshot.course.documents.first(where: { $0.path == path }) else {
                        throw PublicationFieldError(field: "sourcePath", message: "sourcePath 必须是已有来源；新课程文件使用 destination=course 与 targetPath。")
                    }
                    source = .init(courseID: courseID, kind: file.kind.rawValue, path: path, fingerprint: StudySource.hash(file.source))
                }
                let kind = request.kind == .flashcard ? "knowledge" : "question"
                if try drafts().contains(where: { $0.id == output.id && $0.kind != kind }) {
                    throw ReaderError.course("此暂存已保存为另一种个人复习草稿。")
                }
                let isDuplicate: (AgentExerciseDraft) -> Bool = {
                    $0.kind == kind && ($0.id == output.id || ($0.question == parts.question &&
                        $0.answer == parts.answer && $0.source?.courseID == source?.courseID))
                }
                if try !drafts().contains(where: isDuplicate) {
                    let draftName = kind == "knowledge" ? "闪卡" : "习题"
                    let approved = await ApprovalCenter.shared.request(.init(kind: .create, title: "创建待核验草稿",
                        detail: output.title + "\n" + parts.question + "\n答案：" + parts.answer, count: 1,
                        target: "个人\(draftName)草稿「\(output.title)」",
                        action: kind == "knowledge" ? "创建 1 张待核验闪卡" : "创建 1 道待核验练习",
                        impact: "仅保存为本地待核验草稿，不进入课程，也不上传 GitHub"))
                    try Task.checkCancellation()
                    guard approved else { throw PublicationDeclined() }
                }
                var drafts = try drafts()
                if let old = drafts.first(where: isDuplicate) {
                    metadata["id"] = old.id.uuidString
                    metadata["duplicate"] = true
                    metadata["verification"] = old.verification
                } else {
                    let item = AgentExerciseDraft(id: output.id, title: output.title, question: parts.question,
                                                  answer: parts.answer, source: source, kind: kind)
                    drafts.append(item)
                    try FileManager.default.createDirectory(at: draftsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try JSONEncoder().encode(drafts).write(to: draftsURL, options: .atomic)
                    metadata["verification"] = item.verification
                }
                metadata["scheduled"] = false
                metadata["summary"] = request.kind == .flashcard ? "已保存待核验闪卡" : "已保存待核验练习"
            }
            return .ok(try json(metadata))
        } catch {
            metadata["contentRetained"] = true
            metadata["retryTool"] = AgentContentRequest.tool
            if let field = error as? PublicationFieldError { metadata["field"] = field.field }
            if let courseID = request.courseID { metadata["courseID"] = courseID }
            if let targetPath = request.targetPath { metadata["targetPath"] = targetPath }
            if error is PublicationDeclined {
                metadata["message"] = "用户拒绝保存，内容已暂存。"
                return .denied(try json(metadata))
            }
            metadata["message"] = error is CancellationError ? "任务已取消，内容已暂存。" : error.localizedDescription
            return .error(try json(metadata))
        }
    }

    private struct PublicationDeclined: Error {}

    private struct PublicationFieldError: LocalizedError {
        let field: String
        let message: String
        var errorDescription: String? { message }
    }

    func drafts()throws->[AgentExerciseDraft]{FileManager.default.fileExists(atPath:draftsURL.path) ? try JSONDecoder().decode([AgentExerciseDraft].self,from:Data(contentsOf:draftsURL)):[]}
    private enum PersonalDataKind: String, CaseIterable {
        case staged = "staged_outputs", notes = "agent_notes", annotations, studies, practice, classroom, journal, assessments = "question_assessments"

        var label: String {
            switch self {
            case .staged: "暂存产物"
            case .notes: "笔记"
            case .annotations: "批注"
            case .studies: "讲解"
            case .practice: "练习与复习"
            case .classroom: "课堂记录"
            case .journal: "学习记录"
            case .assessments: "作答自评"
            }
        }
    }

    private func personalData(_ type: PersonalDataKind, id: UUID? = nil, ai: AIWorkspace, classroom: ClassroomWorkspace, journal: LearningJournal) throws -> [[String: Any]] {
        func project<T: Encodable & Identifiable>(_ values: [T], title: (T) -> String, search: (T) -> String = { _ in "" }) throws -> [[String: Any]] where T.ID == UUID {
            if let id { return try objects(values.first(where: { $0.id == id }).map { [$0] } ?? []) }
            return values.map { ["id": $0.id.uuidString, "title": title($0), "search": search($0)] }
        }
        switch type {
        case .staged:
            if let id { return try objects([staging.read(id)]) }
            return try project(staging.list(), title: \.title)
        case .notes:
            if let issue = AgentNoteStore.shared.issue { throw ReaderError.course(issue) }
            return try project(AgentNoteStore.shared.notes, title: \.title)
        case .annotations:
            if let issue = ai.annotations.issue { throw ReaderError.course(issue) }
            return try project(ai.annotations.items, title: \.quote) { $0.source.path }
        case .studies:
            if let issue = ai.study.issue { throw ReaderError.course(issue) }
            if let id { return try objects([ai.study.openRecord(id)]) }
            return ai.study.records.map { ["id": $0.id.uuidString, "title": $0.title, "search": $0.questionDigest + " " + ($0.source?.path ?? "")] }
        case .practice:
            if let issue = ai.practice.issue { throw ReaderError.course(issue) }
            return try project(ai.practice.items, title: \.title) { $0.question + " " + ($0.source?.path ?? "") }
        case .classroom:
            if let issue = classroom.issue { throw ReaderError.course(issue) }
            return try project(classroom.lessons, title: \.title, search: \.combinedKeywords)
        case .assessments:
            let records = try ai.assessments.snapshot().records
            return try project(records, title: { $0.reference.title }) { $0.reference.source.path + " " + ($0.reflection ?? "") }
        case .journal:
            if let issue = journal.issue { throw ReaderError.course(issue) }
            return try project(journal.archive.events, title: { $0.source.title }) { $0.source.path }
        }
    }

    private func sanitized(_ value:Any)->Any {
        if let object=value as? [String:Any]{return object.filter{!["data","image","key","apiKey","accessToken"].contains($0.key)}.mapValues{sanitized($0)}}
        if let array=value as? [Any]{return array.map{sanitized($0)}}
        return value
    }
    private func objects<T: Encodable>(_ values: [T]) throws -> [[String: Any]] {
        guard let rows = try JSONSerialization.jsonObject(with: JSONEncoder().encode(values)) as? [[String: Any]] else {
            throw ReaderError.course("无法读取资料索引")
        }
        return rows
    }
    private func json(_ object:Any)throws->String{String(decoding:try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys]),as:UTF8.self)}
    private func page(_ rows: [[String: Any]], offset: Int, limit: Int, unavailable: [String] = []) throws -> String {
        let start = min(offset, rows.count)
        let items = Array(rows.dropFirst(start).prefix(limit))
        let end = start + items.count
        var result: [String: Any] = ["total": rows.count, "offset": start, "items": items, "nextOffset": end < rows.count ? end : NSNull()]
        if !unavailable.isEmpty { result["unavailableTypes"] = unavailable }
        return try json(result)
    }
}
