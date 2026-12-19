import SwiftUI
import LearningCore

struct EnglishPaperReportView: View {
    @ObservedObject var workspace: EnglishPaperWorkspace
    let attemptID: UUID?
    @EnvironmentObject private var sync: PersonalSyncCoordinator
    @EnvironmentObject private var model: ReaderModel
    @EnvironmentObject private var ai: AIWorkspace
    @EnvironmentObject private var journal: LearningJournal
    @EnvironmentObject private var classroom: ClassroomWorkspace
    @EnvironmentObject private var toast: ToastCenter
    @State private var syncSettings = false
    @State private var uploadPreview = false
    @State private var includeWritingDetails = false
    @State private var syncOperation = false
    @State private var renderer = ExercisePDFRenderer()
    @State private var pdf: ExportedExercise?
    @State private var markdown: ExportedExercise?
    @State private var issue: String?
    @State private var exporting = false

    var body: some View {
        let report = EnglishReport(attempts: workspace.attempts.filter { attemptID == nil || $0.id == attemptID })
        List {
            if syncOperation {
                ProgressView(sync.status.isEmpty ? "正在同步" : sync.status)
            }
            if report.attempts.isEmpty {
                ContentUnavailableView("还没有交卷记录", systemImage: "chart.bar.xaxis")
            }
            ForEach(report.attempts) { attempt in attemptSection(attempt) }
            ForEach(report.skills.prefix(12)) { skill in
                Section(EnglishReport.skillTitle(skill.id)) {
                    LabeledContent("已作答", value: "\(skill.evidence.count) 题")
                    LabeledContent(skill.papersWithErrors > 1 ? "多份试卷出现错误" : "客观题错误", value: "\(skill.incorrect) 题")
                    ForEach(Array(skill.evidence.filter { $0.status == .incorrect }.prefix(3))) { item in
                        NavigationLink(value: EnglishPaperRoute.attempt(item.attemptID, questionID: item.questionID)) {
                            Text("\(item.paperTitle)：第 \(item.number) 题")
                        }
                    }
                }
            }
            let priorities = report.skills.filter { $0.incorrect > 0 }.prefix(3)
            if !priorities.isEmpty {
                Section("下一步") {
                    ForEach(Array(priorities)) { skill in
                        if let first = skill.evidence.first(where: { $0.status == .incorrect }) {
                            NavigationLink(value: EnglishPaperRoute.attempt(first.attemptID, questionID: first.questionID)) {
                                Text("回看「\(EnglishReport.skillTitle(skill.id))」的作答依据")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(attemptID == nil ? "英语个人报告" : "本次报告")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    if !report.attempts.isEmpty {
                        Button("导出 Markdown", systemImage: "doc.text") {
                            do { markdown = .init(url: try EnglishPaperPrint.file(Data(report.markdown.utf8), title: "英语练习报告", ext: "md")) }
                            catch { issue = error.localizedDescription }
                        }
                        Button("导出 PDF", systemImage: "doc.richtext") { export(report) }
                    }
                    Section("GitHub") {
                        if let configuration = sync.configuration {
                            Button("立即同步英语记录", systemImage: "arrow.trianglehead.clockwise") {
                                if configuration.englishRecords == true { performSync(.englishRecords) }
                                else { syncSettings = true }
                            }
                            if !report.attempts.isEmpty {
                                Button("上传报告 Markdown", systemImage: "arrow.up.doc") {
                                    includeWritingDetails = false
                                    uploadPreview = true
                                }
                            }
                        } else {
                            Button("设置 GitHub 同步", systemImage: "gearshape") { syncSettings = true }
                        }
                    }
                } label: {
                    if exporting { ProgressView() } else { Label("导出报告", systemImage: "square.and.arrow.up") }
                }
                .disabled(exporting || sync.syncing || syncOperation)
            }
        }
        .background { ExerciseRenderHost(renderer: renderer).frame(width: 1, height: 1).accessibilityHidden(true) }
        .sheet(isPresented: $syncSettings) {
            SyncSettingsView(model: model, journal: journal, classroom: classroom)
        }
        .sheet(isPresented: $uploadPreview) {
            let selected = report.markdown(includeWritingDetails: includeWritingDetails)
            NavigationStack {
                List {
                    if let configuration = sync.configuration {
                        Section("上传位置") {
                            LabeledContent("仓库", value: configuration.repository.fullName)
                            LabeledContent("分支", value: configuration.branch)
                        }
                    }
                    Toggle("包含写作批改和作答引用", isOn: $includeWritingDetails)
                    Section("报告预览") {
                        Text(selected).font(.callout).textSelection(.enabled)
                    }
                }
                .navigationTitle("上传英语报告")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { uploadPreview = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("上传") {
                            uploadPreview = false
                            performSync(.englishReport(.init(attemptID: attemptID, markdown: selected)))
                        }.disabled(sync.syncing || sync.configuration == nil)
                    }
                }
            }
        }
        .sheet(item: $pdf) { ExercisePDFPreview(url: $0.url) }
        .sheet(item: $markdown) { file in
            NavigationStack {
                ShareLink(item: file.url) { Label("分享 Markdown", systemImage: "square.and.arrow.up") }
                    .padding(24)
                    .navigationTitle("英语练习报告")
            }.presentationDetents([.medium])
        }
        .alert("英语报告", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(issue ?? "") }
    }

    private func attemptSection(_ attempt: EnglishAttempt) -> some View {
        Section(attempt.paper.title) {
            Text(attempt.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
            ForEach(EnglishReport.feedback(attempt), id: \.self) { Text($0).font(.subheadline) }
            ForEach(attempt.paper.submissionParts) { part in
                if let seconds = attempt.parts[part.id]?.seconds {
                    LabeledContent(attempt.onPaper ? part.title + "录入用时" : part.title,
                                   value: "\(seconds / 60) 分 \(seconds % 60) 秒")
                }
            }
            ForEach(attempt.paper.sections) { section in
                let ids = Set(section.items.map(\.id))
                let results = attempt.results.filter { ids.contains($0.questionID) && $0.earned != nil }
                if !results.isEmpty {
                    let earned = results.reduce(0) { $0 + ($1.earned ?? 0) }
                    LabeledContent(section.title, value: "\(earned) / \(results.reduce(0) { $0 + $1.possible })")
                }
            }
            ForEach(attempt.paper.questions.filter { $0.item.kind.extended }) { question in
                if let grade = attempt.grades[question.id]?.last {
                    NavigationLink(value: EnglishPaperRoute.attempt(attempt.id, questionID: question.id)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("第 \(question.number) 题：AI 批改 \(grade.points) / \(question.item.points)")
                            Text(grade.nextStep).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func performSync(_ scope: PersonalSyncScope) {
        guard !syncOperation, !sync.syncing else { return }
        syncOperation = true
        Task {
            defer { syncOperation = false }
            await sync.sync(model: model, ai: ai, journal: journal, classroom: classroom, automatic: false, scope: scope)
            if let problem = sync.issue { issue = problem }
            else { toast.show(sync.status) }
        }
    }

    private func export(_ report: EnglishReport) {
        exporting = true
        Task {
            defer { exporting = false }
            do {
                let title = "英语练习报告"
                let body = report.markdown.split(separator: "\n", omittingEmptySubsequences: false).dropFirst().joined(separator: "\n")
                let print = try await renderer.compose(title: title, sections: [.init(markdown: body)])
                let data = try await renderer.export(print)
                pdf = .init(url: try EnglishPaperPrint.file(data, title: title, ext: "pdf"))
            } catch { issue = error.localizedDescription }
        }
    }
}
