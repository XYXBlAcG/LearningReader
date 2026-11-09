import SwiftUI
import UniformTypeIdentifiers
import QuickLook
import PDFKit
import AICore

struct ClassroomLibraryView:View {
    @ObservedObject var workspace:ClassroomWorkspace
    @ObservedObject var model:ReaderModel
    let source:LearningLocation?
    @Environment(\.dismiss) private var dismiss
    @State private var selection:ClassroomLesson?
    var body:some View {
        NavigationStack{List{
            if let issue=workspace.issue {Text(issue).foregroundStyle(.red)}
            ForEach(workspace.lessons.sorted{$0.date>$1.date}){lesson in Button{selection=lesson}label:{VStack(alignment:.leading){Text(lesson.title);Text(lesson.date.formatted()+" · \(lesson.attachments.count) 份资料").font(.caption).foregroundStyle(.secondary);if !lesson.drafts.isEmpty {Text(lesson.drafts.last?.confirmed==true ? "笔记已确认":"草稿待确认").font(.caption).foregroundStyle(.secondary)}}}.swipeActions{Button("删除",role:.destructive){workspace.delete(lesson.id)}}}
        }.navigationTitle("课堂记录").toolbar{ToolbarItem(placement:.cancellationAction){Button("完成"){dismiss()}};ToolbarItem(placement:.primaryAction){Button("新课堂",systemImage:"plus"){let lesson=ClassroomLesson(title:"课堂 "+Date().formatted(date:.abbreviated,time:.omitted),source:source);if workspace.save(lesson){selection=lesson}}}}
        .sheet(item:$selection){ClassroomEditor(initial:$0,workspace:workspace,model:model)}}
    }
}
struct ClassroomEditor:View {
    @ObservedObject var workspace:ClassroomWorkspace
    @ObservedObject var model:ReaderModel
    @EnvironmentObject private var ai:AIWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var lesson:ClassroomLesson
    @State private var selected=Set<UUID>()
    @State private var importFiles=false
    @State private var imageSource:AIImageSource?
    @State private var preview:URL?
    @State private var draft:ClassroomDraft?
    @State private var chat:ClassroomChatSession?
    @State private var chapterPicker=false
    @State private var pagePicker:ClassroomAttachment?
    @State private var notesEditor=false
    @State private var notesText=""
    init(initial:ClassroomLesson,workspace:ClassroomWorkspace,model:ReaderModel){self.workspace=workspace;self.model=model;_lesson=State(initialValue:initial);_selected=State(initialValue:Set(initial.attachments.filter{$0.kind != .presentation}.map(\.id)))}
    var body:some View {
        editorScreen
        .onChange(of:lesson.keywords){_,_ in persist()}.onChange(of:lesson.title){_,_ in persist()}.onChange(of:lesson.date){_,_ in persist()}.onChange(of:lesson.source){_,_ in persist()}
        .sheet(item:$imageSource){value in AIPhotoFlow(source:value){image in addPhoto(image)}}
        .fileImporter(isPresented:$importFiles,allowedContentTypes:[.pdf,.image,.plainText,.presentation],allowsMultipleSelection:true){result in handleImport(result)}
        .sheet(isPresented:Binding(get:{preview != nil},set:{if !$0 {preview=nil}})){if let preview {ClassroomPreviewSheet(url:preview)}}
        .sheet(item:$draft){ClassroomDraftEditor(lessonID:lesson.id,initial:$0,workspace:workspace)}
        .sheet(item:$chat){ClassroomChatView(session:$0)}
        .sheet(item:$pagePicker){item in PDFPagePickerView(attachment:item,lessonID:lesson.id,workspace:workspace)}
        .sheet(isPresented:$notesEditor){ClassroomNotesEditor(text:$notesText,onDone:{lesson.keywords=notesText;persist()})}
        .onChange(of:pagePicker){value in if value == nil,let saved=workspace.lessons.first(where:{$0.id==lesson.id}){lesson.attachments=saved.attachments}}
        .dismissKeyboardToolbar()
    }
    private var editorScreen:some View {
        NavigationStack{editorForm.navigationTitle("课堂记录").toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){persist();if workspace.issue==nil {dismiss()}}}}}
    }
    private var editorForm:some View {
Form{
            Section("课堂"){
                TextField("标题",text:$lesson.title)
                DatePicker("时间",selection:$lesson.date)
                Text(lesson.source?.title ?? "尚未关联章节").foregroundStyle(.secondary)
                if let course=model.selected,let snapshot=model.snapshot {
                    Button {
                        chapterPicker=true
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(lesson.source?.title ?? "选择章节")
                                if let path=lesson.source?.path { Text(path).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)
                    .sheet(isPresented:$chapterPicker) {
                        ChapterPickerView(documents:snapshot.course.documents,selected:lesson.source?.path) { document in
                            lesson.source=LearningLocation(course:course,kind:document.kind.rawValue,path:document.path,title:URL(fileURLWithPath:document.path).deletingPathExtension().lastPathComponent)
                            persist()
                        }
                    }
                }
            }
            Section("关键词／课堂速记") {
                if lesson.keywords.isEmpty { Text("尚未记录").foregroundStyle(.secondary) }
                else { Text(lesson.keywords).lineLimit(6) }
                Button("编辑速记",systemImage:"square.and.pencil"){notesText=lesson.keywords;notesEditor=true}
                Text("关键词与标题自动保存").font(.caption).foregroundStyle(.secondary)
            }
            Section("资料 · 勾选后发送给 AI") {
                ForEach(lesson.attachments){item in
                    HStack {
                        Toggle("",isOn:Binding(get:{selected.contains(item.id)},set:{if $0 {selected.insert(item.id)}else{selected.remove(item.id)}})).labelsHidden()
                        Button(item.name){openPreview(item)}.buttonStyle(.plain)
                        Spacer()
                        if item.kind == .pdf { Button("选择页"){pagePicker=item} }
                    }
                    .swipeActions(edge:.trailing,allowsFullSwipe:true){Button("删除",role:.destructive){delete(item)}}
                    .contextMenu{Button("删除资料",systemImage:"trash",role:.destructive){delete(item)}}
                    if item.kind == .pdf {
                        Text(pdfPageSummary(item)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Button("拍照收集",systemImage:"camera"){imageSource = .camera}
                Button("从照片选择",systemImage:"photo"){imageSource = .library}
                Button("导入课件／文件",systemImage:"doc.badge.plus"){importFiles=true}
                Text("支持照片、PDF、UTF-8 文本。PPT 可收集查看，整理前需转成 PDF。单文件最多 50 MB。").font(.caption).foregroundStyle(.secondary)
            }
            Section("AI 整理") {
                Text("每个 PDF 单独选择页面；选中的页面会转成图片发送，每份最多 20 页。").font(.caption).foregroundStyle(.secondary)
                if workspace.running==lesson.id {ProgressView(workspace.status);Button("取消整理",role:.cancel){workspace.cancel()}}
                else {
                    Button("生成整理草稿"){workspace.generate(lesson,selected:selected,ai:ai)}.disabled(workspace.running != nil || (lesson.keywords.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && selected.isEmpty))
                    Button("问 AI"){openChat()}.disabled(workspace.running != nil || (selected.isEmpty && courseContext == nil))
                }
                if !workspace.status.isEmpty {Text(workspace.status).font(.caption)}
                Text("问 AI 会使用选中的资料和关联章节原文；可继续追问。").font(.caption).foregroundStyle(.secondary)
            }
            Section("整理草稿与个人笔记") {
                ForEach((workspace.lessons.first{$0.id==lesson.id} ?? lesson).drafts.reversed()){item in Button{draft=item}label:{VStack(alignment:.leading){Text(item.confirmed ? "已确认笔记":"待确认草稿");Text(item.date.formatted()).font(.caption).foregroundStyle(.secondary)}}}
            }
            if workspace.deletedAttachment != nil {
                Section { Button("撤销删除资料",systemImage:"arrow.uturn.backward"){workspace.undoDeleteAttachment();if let saved=workspace.lessons.first(where:{$0.id==lesson.id}){lesson.attachments=saved.attachments}} }
            }
            if let issue=workspace.issue {Text(issue).foregroundStyle(.red)}
        }
    }
    private func openPreview(_ item:ClassroomAttachment){
        do{preview=try workspace.file(item)}catch{workspace.issue=error.localizedDescription}
    }
    private func delete(_ item:ClassroomAttachment){
        selected.remove(item.id)
        workspace.deleteAttachment(item,from:lesson.id)
        if let saved=workspace.lessons.first(where:{$0.id==lesson.id}){lesson.attachments=saved.attachments}
    }
    private func pdfPageSummary(_ item:ClassroomAttachment)->String {
        guard let document=try? PDFDocument(url:workspace.file(item)) else{return "PDF"}
        let count=document.pageCount,selectedCount=item.selectedPages?.count ?? (count<=20 ? count:0)
        return "共 \(count) 页 · 已选 \(selectedCount) 页"
    }
    private var courseContext:String? {
        guard let source=lesson.source,let snapshot=model.snapshot,let document=snapshot.course.documents.first(where:{$0.kind.rawValue==source.kind && $0.path==source.path}) else{return nil}
        return document.source
    }
    private func openChat(){
        let sources=lesson.attachments.filter{selected.contains($0.id)},context=courseContext
        Task{@MainActor in
            do{
                let messages=try await workspace.contextMessages(lesson,sources:sources,courseContext:context)
                let images=messages.contains{$0.image != nil}
                guard let profile=ai.settings.profile(forImage:images) else{throw images ? AIError.imageUnsupported:AIError.configuration}
                let system=AIPrompts.system(settings:ai.settings,image:images)+"\n"+AIPrompts.classroom
                chat=ClassroomChatSession(lesson:lesson,context:messages,profile:profile,key:try ai.key(for:profile),system:system)
            }catch{workspace.issue=error.localizedDescription}
        }
    }
    private func addPhoto(_ image:AIImage){
        do{try workspace.add(image.data,name:"课堂照片.jpg",kind:.image,to:&lesson);selected=Set(lesson.attachments.filter{$0.kind != .presentation}.map(\.id));imageSource=nil}
        catch{workspace.issue=error.localizedDescription}
    }
    private func handleImport(_ result:Result<[URL],Error>){
        do{
            for url in try result.get(){
                let access=url.startAccessingSecurityScopedResource()
                defer{if access{url.stopAccessingSecurityScopedResource()}}
                let values=try url.resourceValues(forKeys:[.contentTypeKey,.fileSizeKey])
                guard (values.fileSize ?? 0)<=50*1024*1024 else{throw CocoaError(.fileReadTooLarge)}
                let type=values.contentType
                let kind:ClassroomAttachment.Kind=type?.conforms(to:.pdf)==true ? .pdf:type?.conforms(to:.image)==true ? .image:type?.conforms(to:.presentation)==true ? .presentation:.text
                try workspace.add(Data(contentsOf:url),name:url.lastPathComponent,kind:kind,to:&lesson)
            }
            selected=Set(lesson.attachments.filter{$0.kind != .presentation}.map(\.id))
        }catch{workspace.issue=error.localizedDescription}
    }
    private func persist(){if let saved=workspace.lessons.first(where:{$0.id==lesson.id}){lesson.drafts=saved.drafts};workspace.save(lesson)}
}
struct ClassroomDraftEditor:View {
    let lessonID:UUID
    @ObservedObject var workspace:ClassroomWorkspace
    @State private var draft:ClassroomDraft
    @State private var editing=false
    @State private var preview:URL?
    @State private var exporting=false
    @State private var document:StudyDataDocument?
    @Environment(\.dismiss) private var dismiss
    init(lessonID:UUID,initial:ClassroomDraft,workspace:ClassroomWorkspace){self.lessonID=lessonID;self.workspace=workspace;_draft=State(initialValue:initial)}
    var body:some View {
        NavigationStack{VStack{
            Picker("内容模式",selection:$editing){Text("阅读").tag(false);Text("编辑").tag(true)}.pickerStyle(.segmented).padding(.horizontal)
            if editing {LongTextEditor(text:$draft.text).frame(maxWidth:.infinity,maxHeight:.infinity)}else{MarkdownContentView(markdown:draft.text)}
            DisclosureGroup("本次使用的来源（与 [S序号 p页码] 对照）") {Text("关键词快照："+draft.keywords).font(.caption);Text("模型："+draft.model).font(.caption);ForEach(Array(draft.sources.enumerated()),id:\.element.id){index,item in Button("S\(index+1) · "+item.name){do{preview=try workspace.file(item)}catch{workspace.issue=error.localizedDescription}}}}.padding()
            if let issue=workspace.issue {Text(issue).foregroundStyle(.red)}
        }.navigationTitle(draft.confirmed ? "个人笔记":"整理草稿").toolbar{
            ToolbarItem(placement:.cancellationAction){Button("保存"){save();if workspace.issue==nil {dismiss()}}}
            ToolbarItemGroup(placement:.confirmationAction){
                Menu { Button("导出课堂压缩包",systemImage:"square.and.arrow.up"){exportArchive()} } label:{Image(systemName:"ellipsis.circle")}
                Button("确认笔记"){draft.confirmed=true;save();if workspace.issue==nil {dismiss()}}
            }
        }.sheet(isPresented:Binding(get:{preview != nil},set:{if !$0 {preview=nil}})){if let preview{ClassroomPreviewSheet(url:preview)}}
        .fileExporter(isPresented:$exporting,document:document,contentType:.zip,defaultFilename:"知序课堂"){result in if case .failure(let error)=result {workspace.issue=error.localizedDescription}}
        .dismissKeyboardToolbar()
        .interactiveDismissDisabled()}
    }
    private func save(){guard var lesson=workspace.lessons.first(where:{$0.id==lessonID}),let index=lesson.drafts.firstIndex(where:{$0.id==draft.id}) else{return};lesson.drafts[index]=draft;workspace.save(lesson)}
    private func exportArchive(){
        guard let lesson=workspace.lessons.first(where:{$0.id==lessonID}) else{return}
        do{document=StudyDataDocument(data:try ClassroomArchive.package(lesson:lesson,draft:draft,file:{try workspace.file($0)}));exporting=true}
        catch{workspace.issue=error.localizedDescription}
    }
}
struct ClassroomPreviewSheet:View {
    let url:URL
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        NavigationStack {
            ClassroomPreview(url:url)
                .toolbar { ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}} }
        }
    }
}
struct ClassroomPreview:UIViewControllerRepresentable {
    let url:URL
    func makeCoordinator()->Coordinator{Coordinator(url)}
    func makeUIViewController(context:Context)->QLPreviewController{let controller=QLPreviewController();controller.dataSource=context.coordinator;return controller}
    func updateUIViewController(_ controller:QLPreviewController,context:Context){}
    final class Coordinator:NSObject,QLPreviewControllerDataSource {
        let url:URL
        init(_ url:URL){self.url=url}
        func numberOfPreviewItems(in controller:QLPreviewController)->Int{1}
        func previewController(_ controller:QLPreviewController,previewItemAt index:Int)->QLPreviewItem{url as NSURL}
    }
}
