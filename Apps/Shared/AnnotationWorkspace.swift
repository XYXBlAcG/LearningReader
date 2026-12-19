import SwiftUI
import PracticeCore
import AICore
import WebContent
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

@MainActor
final class AnnotationWorkspace:ObservableObject {
    @Published private(set) var items:[CourseAnnotation]=[]
    @Published var issue:String?
    @Published var unresolved=Set<String>()
    private var store:AnnotationStore?
    private var deleted:CourseAnnotation?
    init(){
        do {
            let root=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            store=try AnnotationStore(url:root.appendingPathComponent("LearningReader/Annotations/notes.json"));items=visible(store?.items ?? [])
        }catch{issue=error.localizedDescription}
    }
    private func visible(_ items:[CourseAnnotation])->[CourseAnnotation] {
        items.filter{AnnotationStore.supportedKinds.contains($0.source.kind)}
    }
    func save(_ item:CourseAnnotation)->Bool {
        do {guard let store else {throw CocoaError(.fileReadUnknown)};try store.save(item);items=visible(store.items);issue=nil;return true}
        catch{issue=error.localizedDescription;return false}
    }
    func delete(_ item:CourseAnnotation)->Bool {
        do {guard let store else {throw CocoaError(.fileReadUnknown)};try store.delete(item.id);deleted=item;items=visible(store.items);issue=nil;return true}
        catch{issue=error.localizedDescription;return false}
    }
    func merge(_ incoming:[CourseAnnotation]){
        for item in incoming where AnnotationStore.supportedKinds.contains(item.source.kind) {
            if let old=items.first(where:{$0.id==item.id}),old.updatedAt>item.updatedAt {continue}
            _=save(item)
        }
    }
    /// Applies deletions propagated from another device without replacing the
    /// local user's single-step undo record.
    func removeForSync(_ ids:Set<UUID>){
        guard let store else {return}
        do {
            for id in ids { try store.delete(id) }
            items=visible(store.items);issue=nil
        } catch {issue=error.localizedDescription}
    }
    func undo(){if let deleted,save(deleted){self.deleted=nil}}
    var canUndo:Bool {deleted != nil}
    func marks(courseID:String)->[[String:String]] {
        items.filter{$0.source.courseID==courseID && ($0.highlighted || !$0.note.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)}.map{["id":$0.id.uuidString,"path":$0.source.path,"kind":$0.source.kind,"quote":$0.quote,"color":$0.highlighted ? $0.color:"#C7CDD1","underline":$0.highlighted ? "false":"true","prefix":$0.prefix,"suffix":$0.suffix]}
    }
    func marks(kind:String)->[[String:String]] {
        items.filter{$0.source.kind==kind && ($0.highlighted || !$0.note.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)}.map { item in
            var record=["id":item.id.uuidString,"path":item.source.path,"kind":item.source.kind,"quote":item.quote,"color":item.highlighted ? item.color:"#C7CDD1","underline":item.highlighted ? "false":"true","prefix":item.prefix,"suffix":item.suffix]
            if kind=="html" {record["path"]=WebAnnotationPath.normalized(item.source.path)}
            return record
        }
    }
    func migrateLocalHTMLPaths() {
        for item in items where item.source.kind=="html" {
            let path=WebAnnotationPath.normalized(item.source.path)
            guard path != item.source.path else { continue }
            var updated=item
            updated.source.path=path
            _=save(updated)
        }
    }
}

struct AnnotationEditor:View {
    @EnvironmentObject private var annotations:AnnotationWorkspace
    @EnvironmentObject private var toast:ToastCenter
    @Environment(\.dismiss) private var dismiss
    @State private var item:CourseAnnotation
    @State private var color:Color
    @State private var confirmedDelete=false
    init(item:CourseAnnotation){
        _item=State(initialValue:item)
        let value=UInt32(item.color.dropFirst(),radix:16) ?? 0xFFD166
        _color=State(initialValue:Color(red:Double((value>>16)&255)/255,green:Double((value>>8)&255)/255,blue:Double(value&255)/255))
    }
    var body:some View {
        #if os(macOS)
        macBody
        #else
        phoneBody
        #endif
    }

    #if os(macOS)
    private var macBody:some View {
        VStack(spacing:0) {
            HStack {
                Text("笔记与高亮").font(.headline)
                Spacer()
            }
            .padding(.horizontal,16)
            .padding(.top,14)
            .padding(.bottom,2)
            Form {
                Section("关联选文") {
                    editor($item.quote,height:72,label:"关联的原文文字")
                        .onChange(of:item.quote){ item.prefix="";item.suffix=""}
                    if annotations.unresolved.contains(item.id.uuidString) {
                        Text("原文位置尚未匹配。可将当前原文的准确文字粘贴到上方重新关联；原笔记仍保留。")
                            .font(.caption)
                            .foregroundStyle(StudyAppearance.warningText)
                    }
                }
                Section("笔记") {
                    editor($item.note,height:132,label:"笔记正文")
                }
                Section("高亮") {
                    Toggle("显示颜色高亮",isOn:$item.highlighted)
                    ColorPicker("高亮颜色",selection:$color,supportsOpacity:false)
                        .disabled(!item.highlighted)
                    if item.highlighted {
                        Button(role:.destructive){removeHighlight()}label:{
                            Label("取消高亮",systemImage:"highlighter")
                        }
                        .foregroundStyle(StudyAppearance.dangerText)
                    }
                }
                if let issue=annotations.issue {
                    Text(issue).foregroundStyle(StudyAppearance.dangerText)
                }
                if annotations.items.contains(where:{$0.id==item.id}) {
                    Section {
                        Button(role:.destructive){confirmedDelete=true}label:{
                            Label("删除笔记与标记",systemImage:"trash")
                        }
                        .foregroundStyle(StudyAppearance.dangerText)
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("取消"){dismiss()}
                    .keyboardShortcut(.cancelAction)
                Button("保存"){save()}
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(CompactPrimaryButtonStyle())
            }
            .padding(.horizontal,16)
            .padding(.vertical,12)
        }
        .frame(minWidth:460,minHeight:500)
        .confirmationDialog("删除这条笔记及其高亮？",isPresented:$confirmedDelete,titleVisibility:.visible){
            Button("删除",role:.destructive){if annotations.delete(item){toast.show("已删除笔记与标记",icon:"trash");dismiss()}}
        }
    }

    private func editor(_ text:Binding<String>,height:CGFloat,label:String)->some View {
        TextEditor(text:text)
            .font(.callout)
            .scrollContentBackground(.hidden)
            .padding(6)
            .frame(height:height)
            .macInputSurface()
            .accessibilityLabel(label)
    }
    #endif

    private var phoneBody:some View {
        NavigationStack {
            Form {
                Section("关联选文") {
                    TextEditor(text:$item.quote).frame(minHeight:80).accessibilityLabel("关联的原文文字")
                        .onChange(of:item.quote){ item.prefix="";item.suffix=""}
                    if annotations.unresolved.contains(item.id.uuidString){Text("原文位置尚未匹配。可将当前原文的准确文字粘贴到上方重新关联；原笔记仍保留。").font(.caption).foregroundStyle(StudyAppearance.warningText)}
                }
                Section("笔记"){TextEditor(text:$item.note).frame(minHeight:180).accessibilityLabel("笔记正文")}
                Section("高亮") {
                    Toggle("显示颜色高亮",isOn:$item.highlighted)
                    ColorPicker("高亮颜色",selection:$color,supportsOpacity:false)
                    if item.highlighted {
                        Button("取消高亮",role:.destructive){removeHighlight()}
                    }
                }
                if let issue=annotations.issue {Text(issue).foregroundStyle(StudyAppearance.dangerText)}
                if annotations.items.contains(where:{$0.id==item.id}) {Button("删除笔记与标记",role:.destructive){confirmedDelete=true}}
            }.navigationTitle("笔记与高亮")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}
                ToolbarItem(placement:.confirmationAction){Button("保存"){save()}}
            }
            .confirmationDialog("删除这条笔记及其高亮？",isPresented:$confirmedDelete,titleVisibility:.visible){Button("删除",role:.destructive){if annotations.delete(item){toast.show("已删除笔记与标记",icon:"trash");dismiss()}}}
        }
    }

    private func removeHighlight(){
        item.highlighted=false
        item.updatedAt=Date()
        if item.note.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            if annotations.delete(item){toast.show("已取消高亮",icon:"highlighter");dismiss()}
        } else if annotations.save(item) {
            toast.show("已取消高亮，笔记保留",icon:"note.text");dismiss()
        }
    }

    private func save(){
        var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
        #if os(iOS)
        guard UIColor(color).getRed(&r,green:&g,blue:&b,alpha:&a) else {annotations.issue="无法读取所选颜色";return}
        #else
        guard let ns=NSColor(color).usingColorSpace(.sRGB) else {annotations.issue="无法读取所选颜色";return}
        r=ns.redComponent;g=ns.greenComponent;b=ns.blueComponent;a=ns.alphaComponent
        #endif
        item.color=String(format:"#%02X%02X%02X",Int(min(1,max(0,r))*255),Int(min(1,max(0,g))*255),Int(min(1,max(0,b))*255));item.updatedAt=Date()
        if annotations.save(item){toast.show("笔记与高亮已保存");dismiss()}
    }
}

struct AnnotationLibraryView:View {
    var kind:String?=nil
    var path:String?=nil
    @EnvironmentObject private var annotations:AnnotationWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var selected:CourseAnnotation?
    @State private var pendingDelete:CourseAnnotation?
    private var visible:[CourseAnnotation] {
        annotations.items.filter { item in
            (kind == nil || item.source.kind == kind) && (path == nil || item.source.path == path)
        }.sorted { $0.updatedAt > $1.updatedAt }
    }
    var body:some View {
        NavigationStack {
            List {
                if annotations.canUndo {
                    Button("撤销删除",systemImage:"arrow.uturn.backward"){annotations.undo()}
                }
                ForEach(visible){item in
                    Button{selected=item}label:{
                        VStack(alignment:.leading,spacing:6){
                            Text(item.quote).lineLimit(2).foregroundStyle(.primary)
                            Text(item.note.isEmpty ? "高亮":item.note).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            Text(item.source.path).font(.caption2).foregroundStyle(.secondary)
                            if annotations.unresolved.contains(item.id.uuidString){
                                Label("需要重新关联",systemImage:"exclamationmark.circle").font(.caption).foregroundStyle(StudyAppearance.warningText)
                            }
                        }
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge:.trailing,allowsFullSwipe:false){
                        Button(role:.destructive){pendingDelete=item}label:{Label("删除",systemImage:"trash")}
                    }
                    .contextMenu{
                        Button("编辑…"){selected=item}
                        Divider()
                        Button("删除",role:.destructive){pendingDelete=item}
                    }
                }
            }
            .navigationTitle("笔记与高亮")
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
            .sheet(item:$selected){AnnotationEditor(item:$0)}
            .confirmationDialog("删除这条笔记与标记？",isPresented:Binding(
                get:{pendingDelete != nil},
                set:{if !$0 {pendingDelete=nil}}
            ),titleVisibility:.visible,presenting:pendingDelete){item in
                Button("删除",role:.destructive){
                    _ = annotations.delete(item)
                    pendingDelete=nil
                }
                Button("取消",role:.cancel){pendingDelete=nil}
            } message:{_ in
                Text("删除后可在列表顶部点「撤销删除」恢复。")
            }
        }
    }
}
