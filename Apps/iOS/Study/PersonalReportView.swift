import SwiftUI
import UIKit
import UniformTypeIdentifiers
import AICore
import LearningCore

struct PersonalReportView: View {
    let courses: [CourseSource]
    @ObservedObject var journal: LearningJournal
    @ObservedObject var classroom: ClassroomWorkspace
    @EnvironmentObject private var study: StudyWorkspace
    @EnvironmentObject private var annotations: AnnotationWorkspace
    @EnvironmentObject private var practice: PracticeWorkspace
    @EnvironmentObject private var ai: AIWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var options = PersonalReportOptions()
    @State private var courseID = ""
    @State private var document: StudyDataDocument?
    @State private var exporting = false
    @State private var contentType: UTType = .plainText
    @State private var filename = "知序个人报告"
    @State private var shareText = ""
    @State private var sharing = false
    @ObservedObject private var tasks = AssistantBackgroundTasks.shared
    @State private var reportID: UUID?
    @State private var aiIssue: String?
    private var activity: AssistantBackgroundTasks.Activity? { tasks.activities.first { $0.id == reportID } }
    private var generating: Bool { activity?.state.isActive == true }

    var body: some View {
        NavigationStack {
            Form {
                Section("报告目的") {
                    Picker("目的", selection: $options.preset) {
                        ForEach(PersonalReportPreset.allCases) { preset in Text(preset.title).tag(preset) }
                    }
                    Toggle("详细长报告", isOn: $options.longReport)
                    TextEditor(text: $options.focus).frame(minHeight: 100)
                    Text("可以写：这次希望 AI 重点分析什么，例如“下周考试，优先补积分与证明题”。").font(.caption).foregroundStyle(.secondary)
                }
                Section("范围") {
                    Picker("课程", selection: $courseID) {
                        Text("全部课程").tag("")
                        ForEach(courses) { course in Text(course.title).tag(course.id) }
                    }
                }
                Section("包含证据") {
                    Toggle("练习与错误证据", isOn: $options.includePractice)
                    Toggle("课堂未解决点", isOn: $options.includeClassroom)
                    Toggle("笔记中的疑问", isOn: $options.includeNotes)
                    Toggle("AI 讲解全文", isOn: $options.includeAIFull)
                }
                Section {
                    Button("生成诊断包并分享") { generateLocal() }
                    Button("让知序 AI 生成报告") { generateAI() }.disabled(generating)
                    if generating { HStack { ProgressView().controlSize(.small); Text("正在生成报告…").font(.caption) } }
                    if let aiIssue = aiIssue ?? activity?.issue {
                        HStack(alignment:.top,spacing:10) {
                            Text(aiIssue)
                                .foregroundStyle(AppTheme.dangerText)
                                .frame(maxWidth:.infinity,alignment:.leading)
                            Button("重试"){generateAI()}
                                .disabled(generating)
                        }
                    }
                }
                Section("保存") {
                    Button("导出 Markdown") { export(.markdown) }
                    Button("导出 JSON") { export(.json) }
                    Text("报告默认不含 AI 用量、纯高亮和附件内容；分享窗口可直接发到 ChatGPT。").font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("个人报告")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } } }
            .fileExporter(isPresented: $exporting, document: document, contentType: contentType, defaultFilename: filename) { result in
                if case .failure(let error) = result { ai.issue = error.localizedDescription }
            }
            .sheet(isPresented: $sharing) { ActivityView(items: [shareText]) }
            .onChange(of: activity?.state) { _, state in
                if state == .complete, let reportID {
                    do {
                        shareText = try AssistantResultStore.shared.load(String.self, id: reportID)
                        sharing = true
                    } catch { aiIssue = error.localizedDescription }
                }
            }
        }
    }

    private func localReport() -> String {
        options.courseID = courseID.isEmpty ? nil : courseID
        return PersonalReportBuilder.markdown(courses: courses, studies: study.allRecords(), annotations: annotations.items, lessons: classroom.lessons, journal: journal.archive, practice: practice.items, options: options)
    }

    private func generateLocal() {
        shareText = localReport()
        sharing = true
    }

    private func generateAI() {
        guard let profile = ai.settings.profile(forImage: false) else { aiIssue = "请先在 AI 设置中配置文字服务。"; return }
        let id = UUID()
        let report = localReport()
        let system = "你是知序的学习诊断助手。请只根据提供的诊断包分析，区分事实、推断和未知；证据不足时先提问，不要从阅读时长推断掌握。\n" + ai.settings.teachingRules + "\n" + ai.settings.formulaRules
        let request: AIRequest
        do {
            request = .init(profile: profile, key: try ai.key(for: profile), system: system,
                            messages: [.init(role: .user, text: report)], sessionID: id.uuidString)
        } catch {
            aiIssue = error.localizedDescription
            return
        }
        reportID = id
        aiIssue = nil
        let input = AssistantModelInput(request)
        tasks.start(.init(kind: .report, id: id), detail: options.preset.title, input: .model(input, .report)) {
            try await AssistantModelJob.run(input, result: .report, id: id, ai: ai)
        }
    }

    private func export(_ format: PersonalReportFormat) {
        options.courseID = courseID.isEmpty ? nil : courseID
        let studies = study.allRecords()
        let noteItems = annotations.items
        let lessons = classroom.lessons
        let practiceItems = practice.items
        switch format {
        case .markdown:
            let text = PersonalReportBuilder.markdown(courses: courses, studies: studies, annotations: noteItems, lessons: lessons, journal: journal.archive, practice: practiceItems, options: options)
            document = StudyDataDocument(data: Data(text.utf8))
            contentType = UTType(importedAs: "net.daringfireball.markdown")
            filename = "知序个人报告.md"
        case .json:
            document = StudyDataDocument(data: PersonalReportBuilder.json(courses: courses, studies: studies, annotations: noteItems, lessons: lessons, journal: journal.archive, practice: practiceItems, options: options))
            contentType = .json
            filename = "知序个人报告.json"
        }
        exporting = true
    }
}

private struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.popoverPresentationController?.sourceView = controller.view
        controller.popoverPresentationController?.sourceRect = CGRect(x: controller.view.bounds.midX, y: controller.view.bounds.midY, width: 1, height: 1)
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
