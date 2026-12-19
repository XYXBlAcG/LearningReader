import SwiftUI
import LearningCore
import AICore

struct CourseLocalFilesView:View {
    @ObservedObject var model:ReaderModel
    let source:CourseSource
    @Environment(\.dismiss) private var dismiss
    @State private var files:[CourseLocalFile]=[]
    @State private var outputs:[AgentStagedOutput]=[]
    @State private var moving:CourseLocalFile?
    @State private var deleting:CourseLocalFile?
    @State private var importing:AgentStagedOutput?
    @State private var loading=true
    @State private var issue:String?
    var body:some View {
        NavigationStack {
            List {
                Section {
                    ForEach(files){file in
                        NavigationLink {
                            CourseLocalFilePreview(model:model,source:source,file:file,onSubmitted:{await load()})
                        } label:{
                            VStack(alignment:.leading,spacing:4){
                                Text(URL(fileURLWithPath:file.path).deletingPathExtension().lastPathComponent)
                                Text(file.path).font(.caption).foregroundStyle(.secondary)
                                if source.repository != nil {Label(file.submitted ? "已提交 GitHub":"仅保存在本机",systemImage:file.submitted ? "checkmark.icloud":"internaldrive").font(.caption).foregroundStyle(file.submitted ? AppTheme.accentText : .secondary)}
                            }
                        }
                        .contextMenu {
                            Button("移动或重命名",systemImage:"folder"){moving=file}
                            Button("删除本地文件",systemImage:"trash",role:.destructive){deleting=file}
                        }
                        .swipeActions {
                            Button("删除",role:.destructive){deleting=file}
                            Button("移动"){moving=file}.tint(AppTheme.accentText)
                        }
                    }
                    if files.isEmpty && !loading {ContentUnavailableView("暂无本地文件",systemImage:"doc",description:Text("Agent 创建的课程习题会保存在这里。"))}
                } header:{Text("本地课程文件")} footer:{Text("移动和删除只作用于本地文件；已提交的 GitHub 文件不受影响。")}
                if !outputs.isEmpty {
                    Section("Agent 暂存内容") {
                        ForEach(outputs){output in
                            Button {importing=output} label:{Label(output.title,systemImage:"tray.and.arrow.down")}
                        }
                    }
                }
            }
            .overlay {if loading{ProgressView("正在读取本地文件…")}}
            .navigationTitle("本地文件与提交")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
            .task{await load()}
            .sheet(item:$moving){file in
                CourseFilePathEditor(title:"移动或重命名",initialPath:file.path){path in
                    try await model.moveLocalCourseFile(file,source:source,to:path)
                    await load()
                }
            }
            .sheet(item:$importing){output in
                CourseFilePathEditor(title:"保存到本地课程",initialPath:""){path in
                    let target=try await model.agentCourseTarget(courseID:source.id,path:path)
                    let result=try await model.saveAgentCourseFile(target,markdown:output.body)
                    if let warning=result.refreshIssue{issue=warning}
                    await load()
                }
            }
            .alert("删除本地文件？",isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}})){
                Button("取消",role:.cancel){deleting=nil}
                Button("删除",role:.destructive){
                    guard let file=deleting else{return};deleting=nil
                    Task{do{try await model.deleteLocalCourseFile(file,source:source);await load()}catch{issue=error.localizedDescription}}
                }
            } message:{Text(deleting?.path ?? "")}
            .alert("本地课程文件",isPresented:Binding(get:{issue != nil},set:{if !$0{issue=nil}})){Button("知道了"){issue=nil}}message:{Text(issue ?? "")}
        }
    }
    private func load()async {
        loading=true;defer{loading=false}
        do {
            files=try await model.localCourseFiles(source)
            outputs=try AgentToolWorkspace.shared.staging.list()
        }catch{issue=error.localizedDescription}
    }
}

private struct CourseFilePathEditor:View {
    let title:String
    let save:(String)async throws->Void
    @State private var path:String
    @State private var busy=false
    @State private var issue:String?
    @Environment(\.dismiss) private var dismiss
    init(title:String,initialPath:String,save:@escaping(String)async throws->Void){self.title=title;self.save=save;_path=State(initialValue:initialPath)}
    var body:some View {
        NavigationStack {
            Form {
                Section("相对课程根目录的完整路径") {
                    TextEditor(text:$path).font(.body.monospaced()).frame(minHeight:120)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    Text("例如：数学练习/微积分/一致连续.md").font(.caption).foregroundStyle(.secondary)
                }
                if let issue{Section{Text(issue).foregroundStyle(AppTheme.dangerText)}}
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}.disabled(busy)}
                ToolbarItem(placement:.confirmationAction){
                    Button("保存"){
                        busy=true
                        Task{do{try await save(path.trimmingCharacters(in:.whitespacesAndNewlines));dismiss()}catch{issue=error.localizedDescription};busy=false}
                    }.disabled(busy || path.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }
            .interactiveDismissDisabled(busy)
            .overlay{if busy{ProgressView()}}
        }
    }
}

private struct CourseLocalFilePreview:View {
    @ObservedObject var model:ReaderModel
    let source:CourseSource
    let file:CourseLocalFile
    let onSubmitted:()async->Void
    @State private var busy=false
    @State private var submitted=false
    @State private var issue:String?
    var body:some View {
        VStack(spacing:0) {
            if let repository=source.repository {
                VStack(alignment:.leading,spacing:6){
                    Text(repository.fullName).font(.headline)
                    Text("分支："+source.branch).font(.caption).foregroundStyle(.secondary)
                    Text(AgentCourseTarget(source:source,path:file.path).repositoryPath).font(.caption).textSelection(.enabled)
                    Button {
                        busy=true
                        Task {
                            do{try await model.submitLocalCourseFile(file,source:source);submitted=true;await onSubmitted()}catch{issue=error.localizedDescription}
                            busy=false
                        }
                    } label:{
                        if busy{ProgressView()}else{Label(submitted ? "已提交 GitHub":"提交此文件到 GitHub",systemImage:submitted ? "checkmark.icloud":"icloud.and.arrow.up")}
                    }.buttonStyle(CompactPrimaryButtonStyle()).disabled(busy || submitted)
                }.padding().frame(maxWidth:.infinity,alignment:.leading)
            }
            MarkdownContentView(markdown:String(decoding:file.data,as:UTF8.self))
        }
        .navigationTitle("文件预览").navigationBarTitleDisplayMode(.inline)
        .onAppear{submitted=file.submitted}
        .alert("提交未完成，本地内容已保留",isPresented:Binding(get:{issue != nil},set:{if !$0{issue=nil}})){Button("知道了"){issue=nil}}message:{Text(issue ?? "")}
    }
}
