import Foundation
import LearningCore
import AICore
import PDFKit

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
    func execute(tool:String,arguments a:[String:String],operationID:UUID?=nil) async->AgentToolResult? {
        guard AgentToolDefinition.all.first(where:{$0.name==tool})?.scope == .workspace else{return nil}
        do {
            guard let model,let ai,let classroom,let journal else{throw ReaderError.course("资料工作区尚未就绪")}
            let offset=max(0,Int(a["offset"] ?? "0") ?? 0),limit=min(50,max(1,Int(a["limit"] ?? "20") ?? 20))
            switch tool {
            case "publish_staged_exercise":
                guard let id=UUID(uuidString:a["artifactID"] ?? "") else{throw ReaderError.course("暂存产物 ID 无效")}
                return await publish(try staging.read(id),courseID:a["courseID"] ?? "",path:a["targetPath"] ?? "",model:model)
            case "create_course_exercise":
                let title=a["title"] ?? "",question=a["question"] ?? "",answer=a["answer"] ?? ""
                let output=try staging.stage(id:operationID ?? UUID(),title:title,body:AgentExerciseMarkdown.render(title:title,question:question,answer:answer))
                return await publish(output,courseID:a["courseID"] ?? "",path:a["targetPath"] ?? "",model:model)
            case "get_library_overview":return .ok(try json(["courses":model.library.sources.count,"annotations":ai.annotations.items.count,"studies":ai.study.records.count,"practice":ai.practice.items.count,"classroom":classroom.lessons.count,"journal":journal.archive.events.count,"exercises":try drafts().count,"stagedOutputs":try staging.list().count,"selectedCourseID":model.selected?.id ?? "","countsAreMetadataOnly":true]))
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
                let query=a["query"] ?? ""
                let items=snapshot.course.documents.filter{query.isEmpty || $0.path.localizedCaseInsensitiveContains(query) || $0.source.localizedCaseInsensitiveContains(query)}
                return .ok(try page(items.map{["path":$0.path,"kind":$0.kind.rawValue,"characters":$0.source.count]},offset:offset,limit:limit))
            case "list_user_data","read_user_data":
                let rows:[[String:Any]]
                switch a["type"] {
                case "staged_outputs":rows=try objects(staging.list())
                case "agent_notes":if let issue=AgentNoteStore.shared.issue{throw ReaderError.course(issue)};rows=try objects(AgentNoteStore.shared.notes)
                case "annotations":if let issue=ai.annotations.issue{throw ReaderError.course(issue)};rows=try objects(ai.annotations.items)
                case "studies":if let issue=ai.study.issue{throw ReaderError.course(issue)};rows=try objects(ai.study.allRecordsChecked())
                case "practice":if let issue=ai.practice.issue{throw ReaderError.course(issue)};rows=try objects(ai.practice.items)
                case "classroom":if let issue=classroom.issue{throw ReaderError.course(issue)};rows=try objects(classroom.lessons)
                case "journal":if let issue=journal.issue{throw ReaderError.course(issue)};rows=try objects(journal.archive.events)
                default:throw ReaderError.course("type 需为 staged_outputs/agent_notes/annotations/studies/practice/classroom/journal")
                }
                if tool=="read_user_data" {
                    guard let row=rows.first(where:{($0["id"] as? String)?.lowercased()==a["id"]?.lowercased()}) else{throw ReaderError.course("未找到记录")}
                    let content=try json(sanitized(row)),start=min(offset,content.count),size=min(12000,max(1,Int(a["limit"] ?? "8000") ?? 8000))
                    return .ok(try json(["content":String(content.dropFirst(start).prefix(size)),"offset":start,"totalCharacters":content.count,"nextOffset":start+size<content.count ? start+size:NSNull()]))
                }
                return .ok(try page(rows.map{["id":$0["id"] ?? "","title":String(String(describing:$0["title"] ?? $0["quote"] ?? $0["kind"] ?? "记录").prefix(160))]},offset:offset,limit:limit))
            case "list_exercises":return .ok(try page(try drafts().map{["id":$0.id.uuidString,"title":$0.title,"verification":$0.verification]},offset:offset,limit:limit))
            case "read_exercise":
                guard let item=try drafts().first(where:{$0.id.uuidString.lowercased()==a["id"]?.lowercased()}) else{throw ReaderError.course("未找到习题")}
                return .ok(try json(try objects([item])[0]))
            case "create_exercise","create_flashcard":
                guard let title=a["title"],let question=a["question"],let answer=a["answer"],!title.isEmpty,!question.isEmpty,!answer.isEmpty else{throw ReaderError.course("必须提供非空 title、question、answer")}
                var source:StudySource?
                if let path=a["sourcePath"],!path.isEmpty {
                    let snapshot=try await model.agentSnapshot(courseID:a["courseID"] ?? model.selected?.id ?? "")
                    guard let file=snapshot.course.documents.first(where:{$0.path==path}) else{
                        let output=try staging.stage(id:operationID ?? UUID(),title:title,body:AgentExerciseMarkdown.render(title:title,question:question,answer:answer))
                        return .error(try json(["message":"sourcePath 必须是已有来源；要新建课程文件，请用 publish_staged_exercise 并填写 targetPath","artifactID":output.id.uuidString,"id":output.id.uuidString]))
                    }
                    source=StudySource(courseID:a["courseID"] ?? model.selected?.id ?? "",kind:file.kind.rawValue,path:path,fingerprint:StudySource.hash(file.source))
                }
                let existing=try drafts()
                if let operationID,let old=existing.first(where:{$0.id==operationID}){return .ok(try json(["id":old.id.uuidString,"duplicate":true,"verification":old.verification]))}
                if let old=existing.first(where:{$0.question==question && $0.answer==answer && $0.source?.courseID==source?.courseID}){return .ok(try json(["id":old.id.uuidString,"duplicate":true,"verification":old.verification]))}
                let approved=await ApprovalCenter.shared.request(.init(kind:.create,title:"创建待核验习题",detail:title+"\n"+question+"\n答案："+answer,count:1))
                guard !Task.isCancelled else{return .error("任务已取消")}
                guard approved else{return .denied("用户拒绝创建习题")}
                var items=try drafts()
                if let old=items.first(where:{$0.question==question && $0.answer==answer && $0.source?.courseID==source?.courseID}){return .ok(try json(["id":old.id.uuidString,"duplicate":true,"verification":old.verification]))}
                let item=AgentExerciseDraft(id:operationID ?? UUID(),title:title,question:question,answer:answer,source:source,kind:tool=="create_flashcard" ? "knowledge":"question")
                items.append(item);try FileManager.default.createDirectory(at:draftsURL.deletingLastPathComponent(),withIntermediateDirectories:true);try JSONEncoder().encode(items).write(to:draftsURL,options:.atomic)
                return .ok(try json(["id":item.id.uuidString,"verification":"unverified","scheduled":false,"message":"已保存本地习题草稿；未写课程、未加入复习" ]))
            default:
                return .error("工具未实现："+tool)
            }
        }catch{return .error(error.localizedDescription)}
    }
    private func publish(_ output:AgentStagedOutput,courseID:String,path:String,model:ReaderModel)async->AgentToolResult {
        do{
            let target=try await model.agentCourseTarget(courseID:courseID,path:path)
            let approved=await ApprovalCenter.shared.request(.init(kind:.create,title:"创建课程习题",detail:target.description+"\n\n"+output.body,count:1))
            guard !Task.isCancelled else{return .error(try json(["message":"任务已取消，内容已暂存","artifactID":output.id.uuidString]))}
            guard approved else{return .denied(try json(["message":"用户拒绝本地保存，内容已暂存","artifactID":output.id.uuidString]))}
            let result=try await model.saveAgentCourseFile(target,markdown:output.body)
            return .ok(try json(["id":output.id.uuidString,"artifactID":output.id.uuidString,"title":output.title,"courseID":courseID,"targetPath":result.path,"published":false,"savedLocally":true,"uploadedToGitHub":false,"fingerprint":output.fingerprint,"duplicate":result.duplicate,"revision":result.revision ?? "","refreshIssue":result.refreshIssue ?? "","summary":result.refreshIssue==nil ? "已保存到本地课程："+result.path:"本地内容已保存；目录刷新未完成，请重新打开课程"]))
        }catch{
            do{return .error(try json(["message":error.localizedDescription,"artifactID":output.id.uuidString,"id":output.id.uuidString,"contentRetained":true,"retryTool":"publish_staged_exercise"]))}
            catch{return .error(error.localizedDescription)}
        }
    }
    func drafts()throws->[AgentExerciseDraft]{FileManager.default.fileExists(atPath:draftsURL.path) ? try JSONDecoder().decode([AgentExerciseDraft].self,from:Data(contentsOf:draftsURL)):[]}
    private func sanitized(_ value:Any)->Any {
        if let object=value as? [String:Any]{return object.filter{!["data","image","key","apiKey","accessToken"].contains($0.key)}.mapValues{sanitized($0)}}
        if let array=value as? [Any]{return array.map{sanitized($0)}}
        return value
    }
    private func objects<T:Encodable>(_ values:[T])throws->[[String:Any]]{try JSONSerialization.jsonObject(with:JSONEncoder().encode(values)) as! [[String:Any]]}
    private func json(_ object:Any)throws->String{String(decoding:try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys]),as:UTF8.self)}
    private func page(_ rows:[[String:Any]],offset:Int,limit:Int)throws->String{try json(["total":rows.count,"offset":offset,"items":Array(rows.dropFirst(offset).prefix(limit)),"nextOffset":offset+limit<rows.count ? offset+limit:NSNull()])}
}
