import SwiftUI
import LearningCore

struct NativeCourseSidebar:View {
    let snapshot:CourseSnapshot
    let courseID:String
    @ObservedObject var reader:ReaderController
    @ObservedObject var visibility:CatalogVisibilityStore
    let onCourses:()->Void
    var onStudies:(()->Void)?=nil
    let onOpen:(ReaderDocumentTarget)->Void
    @State private var index:CourseNavigationIndex?
    @State private var managing=false
    @State private var expansion=CourseTreeExpansion()
    @State private var query=""
    @State private var results:[ReaderSearchResult]=[]
    @State private var issue:String?
    private var currentTarget:ReaderDocumentTarget? {
        guard let state=reader.state,let raw=state.documentKind,let kind=DocumentKind(rawValue:raw) else {return nil}
        return ReaderDocumentTarget(kind:kind,path:state.path)
    }
    private var searchIdentity:String {query+":"+(reader.state?.searchStatus ?? "")}
    var body:some View {
        List {
            Button("课程仓库",systemImage:"books.vertical",action:onCourses)
            if let onStudies { Button("本地讲解",systemImage:"tray.full",action:onStudies) }
            if query.isEmpty {directoryContent} else {searchContent}
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .navigationTitle("课程目录")
        .searchable(text:$query,prompt:"搜索课程正文")
        .toolbar{ToolbarItem(placement:.primaryAction){Button("管理显示内容",systemImage:"line.3.horizontal.decrease.circle"){managing=true}}}
        .sheet(isPresented:$managing){CatalogVisibilityView(snapshot:snapshot,courseID:courseID,store:visibility)}
        .task(id:snapshot.id) {
            do {
                guard let data=snapshot.course.indices["index.json"] else {throw ReaderError.invalidIndex}
                index=try CourseNavigationIndex(data:data)
                revealCurrent()
            }catch {issue=error.localizedDescription}
        }
        .onChange(of:currentTarget) {_,_ in revealCurrent()}
        .task(id:searchIdentity) {
            guard !query.isEmpty,reader.state?.searchStatus == "ready" else {results=[];return}
            let requested=query
            do {
                let found=try await reader.searchNative(requested)
                if !Task.isCancelled && query==requested {results=found;issue=nil}
            }catch {if !Task.isCancelled {issue=error.localizedDescription}}
        }
    }
    @ViewBuilder private var directoryContent:some View {
        if let index {
            let hidden=visibility.visibility(for:courseID)
            let pinned=index.items.filter{(reader.state?.pinnedKeys ?? []).contains($0.id) && !hidden.hides(path:$0.target.path,kind:$0.target.kind.rawValue)}
            if !pinned.isEmpty {
                Section("置顶") {ForEach(pinned) {item in CourseDocumentRow(item:item,reader:reader,visibility:visibility,courseID:courseID,onOpen:onOpen)}}
            }
            ForEach(snapshot.course.manifest.sections.indices,id:\.self) {position in
                let section=snapshot.course.manifest.sections[position]
                if !hidden.hides(path:section.path,kind:section.kind.rawValue) {
                    let nodes=filtered(index.tree(kind:section.kind,sectionRoot:section.path),hidden:hidden,kind:section.kind.rawValue)
                    if !nodes.isEmpty {
                        Section(section.title) {
                            CourseDirectoryRows(nodes:nodes,expansion:$expansion,reader:reader,visibility:visibility,courseID:courseID,onOpen:onOpen)
                        }
                    }
                }
            }
        }else if let issue {Text(issue).foregroundStyle(.secondary)}
    }
    @ViewBuilder private var searchContent:some View {
        if let issue {Text(issue).foregroundStyle(.secondary)}
        else if reader.state?.searchStatus == "error" {Text("搜索索引加载失败，请刷新课程。").foregroundStyle(.secondary)}
        else if reader.state?.searchStatus != "ready" {ProgressView("加载搜索索引")}
        else if results.isEmpty {Text("没有匹配的内容").foregroundStyle(.secondary)}
        let hidden=visibility.visibility(for:courseID)
        ForEach(results.filter{!hidden.hides(path:$0.target.path,kind:$0.target.kind.rawValue)}) {result in
            Button {onOpen(result.target)} label: {
                VStack(alignment:.leading,spacing:4) {
                    Text(result.title).lineLimit(2)
                    if let snippet=result.snippet {Text(snippet).font(.caption).foregroundStyle(.secondary).lineLimit(3)}
                }
            }
        }
    }
    private func filtered(_ nodes:[CourseNavigationNode],hidden:CatalogVisibility,kind:String)->[CourseNavigationNode] {
        nodes.compactMap { node in
            if hidden.hides(path:node.path,kind:node.item?.target.kind.rawValue ?? kind) {return nil}
            if let children=node.children {
                let kept=filtered(children,hidden:hidden,kind:kind)
                if kept.isEmpty && node.item == nil {return nil}
                return CourseNavigationNode(id:node.id,label:node.label,path:node.path,item:node.item,children:kept)
            }
            return node
        }
    }
    private func revealCurrent() {
        guard let index,let target=currentTarget else {return}
        for section in snapshot.course.manifest.sections {
            expansion.reveal(target,in:index.tree(kind:section.kind,sectionRoot:section.path))
        }
    }
}

struct CourseDirectoryRows:View {
    let nodes:[CourseNavigationNode]
    @Binding var expansion:CourseTreeExpansion
    @ObservedObject var reader:ReaderController
    @ObservedObject var visibility:CatalogVisibilityStore
    let courseID:String
    let onOpen:(ReaderDocumentTarget)->Void
    var body:some View {
        ForEach(expansion.rows(nodes)) { row in
            CourseDirectoryEntry(node:row.node,expanded:expansion.expandedIDs.contains(row.id),reader:reader,visibility:visibility,courseID:courseID,onToggle:{expansion.toggle(row.id)},onOpen:onOpen)
                .padding(.leading,CGFloat(row.depth)*16)
        }
    }
}

struct CourseDirectoryEntry:View {
    let node:CourseNavigationNode
    let expanded:Bool
    @ObservedObject var reader:ReaderController
    @ObservedObject var visibility:CatalogVisibilityStore
    let courseID:String
    let onToggle:()->Void
    let onOpen:(ReaderDocumentTarget)->Void
    var body:some View {
        if let item=node.item {
            CourseDocumentRow(item:item,reader:reader,visibility:visibility,courseID:courseID,onOpen:onOpen)
        } else {
            Button(action:onToggle) {
                HStack(spacing:8) {
                    Image(systemName:expanded ? "chevron.down":"chevron.right").font(.caption).frame(width:14)
                    Label(node.label,systemImage:"folder").lineLimit(2)
                }.foregroundStyle(.primary)
            }
            .accessibilityValue(expanded ? "已展开":"已收起")
            .contextMenu {
                Button("不显示此文件夹",systemImage:"eye.slash") {
                    visibility.setPath(node.path,hidden:true,courseID:courseID)
                }
            }
        }
    }
}

struct CourseDocumentRow:View {
    let item:CourseNavigationItem
    @ObservedObject var reader:ReaderController
    @ObservedObject var visibility:CatalogVisibilityStore
    let courseID:String
    let onOpen:(ReaderDocumentTarget)->Void
    var body:some View {
        Button { onOpen(item.target) } label: {
            Label(item.label,systemImage:item.target.kind == .note ? "doc.text" : "pencil.and.list.clipboard")
                .lineLimit(2).foregroundStyle(selected ? AppTheme.accent : Color.primary)
        }
        .contextMenu {
            Button((reader.state?.pinnedKeys ?? []).contains(item.id) ? "取消置顶" : "置顶",systemImage:"pin") {
                reader.send("pinDocument",payload:["kind":item.target.kind.rawValue,"path":item.target.path])
            }
            Button("不显示此内容",systemImage:"eye.slash") {
                visibility.setDocument(kind:item.target.kind.rawValue,path:item.target.path,hidden:true,courseID:courseID)
            }
        }
    }
    private var selected:Bool { reader.state?.path == item.target.path && reader.state?.documentKind == item.target.kind.rawValue }
}
