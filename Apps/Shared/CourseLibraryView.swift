import SwiftUI
import UniformTypeIdentifiers
import LearningCore

struct CourseLibraryView: View {
    @ObservedObject var model: ReaderModel
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @State private var openAfterAdd: CourseSource?
    var onOpenCourse: ((CourseSource) -> Void)? = nil
    @State private var removingSource: CourseSource?
    #if os(iOS)
    @State private var localFilesSource:CourseSource?
    var onUpdate: (() -> Void)?
    #endif
    var body: some View {
        Group {
            #if os(macOS)
            VStack(spacing: 0) {
                HStack {
                    Text("课程仓库")
                        .font(.headline)
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .help("关闭")
                    .accessibilityLabel("关闭")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                Divider()
                libraryList
            }
            #else
            NavigationStack {
                libraryList
                    .navigationTitle("课程仓库")
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            }
            #endif
        }
        .sheet(isPresented: $adding, onDismiss: {
            guard let source = openAfterAdd else { return }
            openAfterAdd = nil
            onOpenCourse?(source)
            if onOpenCourse != nil { dismiss() }
        }) {
            AddCourseView(model: model, onAccepted: { openAfterAdd = $0 })
        }
        .alert("课程仓库", isPresented: Binding(get: { model.issue != nil }, set: { if !$0 { model.issue = nil } })) { Button("知道了") { model.issue = nil } } message: { Text(model.issue ?? "") }
        #if os(iOS)
        .sheet(item:$localFilesSource){source in CourseLocalFilesView(model:model,source:source)}
        #endif
        .confirmationDialog(removeTitle,isPresented:Binding(get:{removingSource != nil},set:{if !$0{removingSource=nil}}),titleVisibility:.visible){
            Button("移除",role:.destructive){if let source=removingSource{Task{await model.remove(source)}};removingSource=nil}
        }message:{Text(removeMessage) }
        .frame(minWidth: 320, minHeight: 420)
    }

    private var libraryList: some View {
        List {
            ForEach(model.library.sources) { source in
                HStack {
                    Button {
                        Task { await model.select(source); dismiss() }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(source.title)
                            Text(source.repository?.fullName ?? source.localPath ?? "本地课程").font(.caption).foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain)
                    Spacer()
                    if model.library.selectedID == source.id { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    Menu {
                        #if os(iOS)
                        Button("本地文件与提交",systemImage:"folder.badge.gearshape"){localFilesSource=source}
                        Button("移除课程及本机文件",role:.destructive){removingSource=source}.disabled(model.syncing)
                        #else
                        Button("移除课程及离线副本",role:.destructive){removingSource=source}.disabled(model.syncing)
                        #endif
                    } label: { Image(systemName: "ellipsis") }
                }.padding(.vertical, 4)
            }
            Button("添加课程", systemImage: "plus") { adding = true }
            #if os(iOS)
            if let onUpdate, let source = model.selected {
                Button(source.repository == nil ? "刷新当前课程" : "更新当前课程", systemImage: "arrow.clockwise") {
                    onUpdate()
                    dismiss()
                }
                .disabled(model.syncing)
            }
            #endif
        }
    }

    private var removeTitle: String {
        #if os(iOS)
        "移除课程及本机文件？"
        #else
        "移除课程及离线副本？"
        #endif
    }

    private var removeMessage: String {
        #if os(iOS)
        "该课程尚未提交的本地文件也会删除。请先保存需要保留的内容。GitHub 原文和导入的原始文件夹不受影响。"
        #else
        "会删除本机的离线课程副本，GitHub 原文和导入的原始文件夹不受影响；已保存的笔记与学习记录保留。"
        #endif
    }
}

struct AddCourseView: View {
    @ObservedObject var model: ReaderModel
    var suggestedRepository = ""
    var onAccepted: ((CourseSource) -> Void)?
    var onImport: ((CourseSource) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var repository = ""
    @State private var branch = ""
    @State private var root = ""
    @State private var markdown = false
    @State private var exclusions = ""
    @State private var chooseLocal = false
    @State private var previewTask: Task<Void, Never>?
    private var excludedPaths: [String] { exclusions.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

    var body: some View {
        NavigationStack {
            Form {
                if let draft = model.draft {
                    Section("课程预览") {
                        Text(draft.snapshot.course.manifest.title).font(.headline)
                        LabeledContent("文章", value: String(draft.snapshot.course.documents.count))
                        LabeledContent("来源", value: draft.source.repository?.fullName ?? "本地文件夹")
                        if draft.source.localPath == nil { LabeledContent("分支", value: draft.source.branch) }
                        Text(draft.snapshot.course.manifest.entry).font(.caption).foregroundStyle(.secondary)
                    }
                    Section("文件") {
                        ForEach(Array(draft.snapshot.course.documents.prefix(40).enumerated()), id: \.offset) { _, document in Text(document.path).font(.caption) }
                        if draft.snapshot.course.documents.count > 40 { Text("其余文章将在课程目录显示").foregroundStyle(.secondary) }
                    }
                    if !draft.snapshot.course.unresolved.isEmpty {
                        Section("待检查的知识链接") {
                            ForEach(Array(draft.snapshot.course.unresolved.prefix(10).enumerated()), id: \.offset) { _, issue in Text(issue).font(.caption) }
                        }
                    }
                    Button(onImport == nil ? "加入课程并阅读" : "导入到试卷库") {
                        Task {
                            guard let source = await model.acceptDraft(selectAfterImport: onImport == nil), model.issue == nil else { return }
                            onImport?(source)
                            onAccepted?(source)
                            dismiss()
                        }
                    }.buttonStyle(CompactPrimaryButtonStyle())
                    Button("返回修改") { model.discardDraft() }
                } else {
                    Section("GitHub 仓库") {
                        TextField("GitHub 地址或 owner/repository", text: $repository)
                        TextField("分支（留空使用默认分支）", text: $branch)
                        TextField("课程子目录（可留空）", text: $root)
                    }
                    Section {
                        Toggle("按 Markdown 导入（无 course.json）", isOn: $markdown)
                        if markdown { Text("从文件树阅读现有仓库；不修改上游内容。").font(.caption).foregroundStyle(.secondary) }
                        TextField("排除路径，每行一项", text: $exclusions, axis: .vertical).lineLimit(2...5)
                    }
                    Section {
                        Button("预览课程") {
                            previewTask = Task { await model.preview(repository: repository, branch: branch, root: root, markdown: markdown, excluding: excludedPaths) }
                        }.disabled(repository.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.preparing)
                        if model.preparing { HStack { ProgressView().controlSize(.small); Text("正在检查课程…") } }
                    }
                    Section {
                        Text("公共课程可直接读取。私有课程请先在 GitHub 设置中登录，并给 GitHub App 授权目标仓库。").font(.caption).foregroundStyle(.secondary)
                    }
                    Section("本地仓库") {
                        Button("选择本地或 iCloud Drive 文件夹", systemImage: "folder") { chooseLocal = true }.disabled(model.preparing)
                        Text("直接读取文件夹，不复制课程文件。选择 iCloud Drive 文件夹即可跨设备同步。").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("添加课程")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { previewTask?.cancel(); model.discardDraft(); dismiss() } } }
            .fileImporter(isPresented: $chooseLocal, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let url): previewTask = Task { await model.previewLocal(url, markdown: markdown, excluding: excludedPaths) }
                case .failure(let error): model.issue = error.localizedDescription
                }
            }
            .alert("添加课程", isPresented: Binding(get: { model.issue != nil }, set: { if !$0 { model.issue = nil } })) { Button("知道了") { model.issue = nil } } message: { Text(model.issue ?? "") }
        }
        .frame(minWidth: 320, minHeight: 460)
        .onAppear { if repository.isEmpty { repository = suggestedRepository } }
        .onDisappear { previewTask?.cancel(); model.discardDraft() }
    }
}
