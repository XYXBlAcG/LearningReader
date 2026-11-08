import SwiftUI
import UniformTypeIdentifiers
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

    var body: some View {
        NavigationStack {
            Form {
                Section("范围") {
                    Picker("课程", selection: $courseID) {
                        Text("全部课程").tag("")
                        ForEach(courses) { course in Text(course.title).tag(course.id) }
                    }
                }
                Section("学习目标与当前需求") {
                    TextEditor(text: $options.goals).frame(minHeight: 120)
                    Text("这段文字会原样进入报告，方便外部 AI 理解你的需求。").font(.caption).foregroundStyle(.secondary)
                }
                Section("包含内容") {
                    Toggle("学习概览", isOn: $options.includeOverview)
                    Toggle("笔记与高亮", isOn: $options.includeNotes)
                    Toggle("AI 讲解摘要", isOn: $options.includeAISummary)
                    Toggle("AI 讲解全文", isOn: $options.includeAIFull)
                    Toggle("课堂整理稿", isOn: $options.includeClassroom)
                    Toggle("练习与复习", isOn: $options.includePractice)
                    Toggle("AI 用量", isOn: $options.includeUsage)
                    Toggle("课堂附件名称", isOn: $options.includeAttachments)
                }
                Section {
                    Button("导出 Markdown") { export(.markdown) }
                    Button("导出 JSON") { export(.json) }
                }
                Section {
                    Text("报告默认不含 API Key、GitHub Token；附件只导出名称，不包含文件内容。").font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("个人报告")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } } }
            .fileExporter(isPresented: $exporting, document: document, contentType: contentType, defaultFilename: filename) { result in
                if case .failure(let error) = result { ai.issue = error.localizedDescription }
            }
        }
    }

    private func export(_ format: PersonalReportFormat) {
        options.courseID = courseID.isEmpty ? nil : courseID
        let studies = study.allRecords()
        let noteItems = annotations.items
        let lessons = classroom.lessons
        let practiceItems = practice.items
        let usage = ai.usage
        switch format {
        case .markdown:
            let text = PersonalReportBuilder.markdown(courses: courses, studies: studies, annotations: noteItems, lessons: lessons, journal: journal.archive, practice: practiceItems, usage: usage, options: options)
            document = StudyDataDocument(data: Data(text.utf8))
            contentType = UTType(importedAs: "net.daringfireball.markdown")
            filename = "知序个人报告.md"
        case .json:
            document = StudyDataDocument(data: PersonalReportBuilder.json(courses: courses, studies: studies, annotations: noteItems, lessons: lessons, journal: journal.archive, practice: practiceItems, usage: usage, options: options))
            contentType = .json
            filename = "知序个人报告.json"
        }
        exporting = true
    }
}
