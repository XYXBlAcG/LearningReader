import SwiftUI

struct AppSettingsView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var reader:ReaderController
    @ObservedObject var journal:LearningJournal
    @ObservedObject var classroom:ClassroomWorkspace
    @ObservedObject var homeLayout:HomeLayoutStore
    @ObservedObject var pdfLibrary:LocalPDFLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var github = false
    @State private var ai = false
    @State private var sync = false
    @State private var about = false
    @State private var pdfReader = false
    @AppStorage("agentApprovalMode") private var approvalMode = ApprovalMode.ask.rawValue
    var body: some View {
        NavigationStack {
            Form {
                Section("学习") {
                    NavigationLink("首页模块") { HomeLayoutSettingsView(layout:homeLayout) }
                    NavigationLink("复习与提醒") { PracticeSettingsView() }
                    Button("PDF 文件") { pdfReader = true }
                }
                Section("阅读") {
                    NavigationLink("阅读外观") { ReaderAppearanceSettingsView() }
                    Picker("术语自动标注",selection:Binding(get:{reader.state?.glossaryMode ?? "once"},set:{reader.send("glossaryMode",payload:["mode":$0])})) {
                        Text("每篇首次出现").tag("once")
                        Text("全部出现位置").tag("all")
                        Text("关闭自动标注").tag("off")
                    }.disabled(reader.state?.hasDocument != true)
                }
                Section("AI") {
                    Button("AI 服务与提示词") { ai = true }
                }
                Section("Agent 权限") {
                    Picker("操作批准方式", selection: $approvalMode) {
                        ForEach(ApprovalMode.allCases) { mode in
                            Text(mode.title).tag(mode.rawValue)
                        }
                    }
                    Text(ApprovalMode(rawValue: approvalMode)?.detail ?? "")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("同步") {
                    Button("GitHub 登录与设置") { github = true }
                    Button("同步笔记、讲解、课堂与学习记录") { sync = true }
                }
                Section("外观") {
                    AppearancePicker()
                }
                Section {
                    Button("关于") { about = true }
                }
            }
            .navigationTitle("设置")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .sheet(isPresented: $github) { ConnectionView(model: model) }
            .sheet(isPresented: $ai) { AISettingsView() }
            .sheet(isPresented: $sync) { SyncSettingsView(model: model, journal: journal, classroom: classroom) }
            .sheet(isPresented: $about) { AboutView() }
            .sheet(isPresented: $pdfReader) { PDFLibraryView(library: pdfLibrary) }
            .dismissKeyboardToolbar()
        }
    }
}
