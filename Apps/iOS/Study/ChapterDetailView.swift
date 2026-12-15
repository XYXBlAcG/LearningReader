import SwiftUI
import LearningCore
import AICore
import PracticeCore

struct ChapterDetailView: View {
    let courseID: String
    let courseKey: String
    let snapshot: CourseSnapshot
    let scope: CourseChapterScope
    let readerTarget: ReaderDocumentTarget?
    @ObservedObject var study: StudyWorkspace
    @ObservedObject var annotations: AnnotationWorkspace
    @ObservedObject var practice: PracticeWorkspace
    @ObservedObject var assessments: QuestionAssessmentWorkspace
    @ObservedObject var weekly: WeeklyPracticeWorkspace
    @ObservedObject var journal: LearningJournal
    @ObservedObject var classroom: ClassroomWorkspace
    let homeChats: [HomeChatStore.Entry]
    let onOpenDocument: (ReaderDocumentTarget) -> Void
    let onOpenSource: (StudySource) -> Void
    let onOpenWeeklyPaper: (WeeklyPracticeRun) -> Void
    let onReview: (UUID) -> Void
    let onOpenClassroom: () -> Void
    let onOpenHomeChat: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var questionTotal: Int?
    @State private var selectedStudy: StudyRecord?
    @State private var selectedAnnotation: CourseAnnotation?
    @State private var selectedAssessment: QuestionAssessmentReference?

    private var map: ChapterLearningMap {
        ChapterLearningMap(courseID: courseID, courseKey: courseKey, scope: scope,
                           readerTarget: readerTarget, journal: journal.archive,
                           assessments: assessments.archive, practiceItems: practice.items,
                           annotations: annotations.items, studies: study.records,
                           lessons: classroom.lessons, weeklyRuns: weekly.runs,
                           homeChats: homeChats, questionTotal: questionTotal)
    }

    var body: some View {
        let map = map
        NavigationStack {
            List {
                Section {
                    summary(map)
                } header: {
                    Text(scope.title)
                }
                Section("本章内容") {
                    ForEach(map.documents) { document in
                        documentRow(document)
                    }
                }
                ForEach(ChapterLearningMap.DetailKind.allCases, id: \.self) { kind in
                    let items = map.details(of: kind)
                    if !items.isEmpty {
                        Section(kind.title) {
                            ForEach(items.prefix(8)) { item in
                                detailRow(item, symbol: kind.symbol)
                            }
                            if items.count > 8 {
                                Text("另有 \(items.count - 8) 条，可从对应入口继续查看。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("本章关联")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
            }
        }
        .task(id: scope) {
            guard questionTotal == nil else { return }
            let parser = ExercisePDFRenderer()
            var total = 0
            for document in scope.documents where document.kind == .exercise {
                guard let source = snapshot.course.documents.first(where: {
                    $0.kind == document.kind && $0.path == document.path
                })?.source else { continue }
                if let questions = try? await parser.questions(in: source) {
                    total += questions.count
                }
            }
            if !Task.isCancelled, total > 0 { questionTotal = total }
        }
        .sheet(item: $selectedStudy) { record in
            NavigationStack {
                SavedStudyView(initial: record, onSource: { source in
                    selectedStudy = nil
                    dismiss()
                    onOpenSource(source)
                })
            }
        }
        .sheet(item: $selectedAnnotation) { item in
            AnnotationEditor(item: item)
        }
        .sheet(item: $selectedAssessment) { reference in
            QuestionAssessmentView(reference: reference, workspace: assessments)
        }
    }

    private func summary(_ map: ChapterLearningMap) -> some View {
        let read = map.documents.filter { $0.state == .read || $0.state == .reading }.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                summaryBadge("已读 \(read)/\(map.documents.count)", tint: AppTheme.accent)
                if map.doubtCount > 0 { summaryBadge("疑问 \(map.doubtCount)", tint: AppTheme.review) }
                if map.weakCount > 0 { summaryBadge("薄弱 \(map.weakCount)", tint: AppTheme.review) }
            }
            let practiceText = map.questionTotal.map { "已练 \(map.attemptedCount)/\($0)" } ?? "已练 \(map.attemptedCount)"
            Text(practiceText + " · 可以将阅读、疑问、练习和课堂记录放在一起回看。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func summaryBadge(_ title: String, tint: Color) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(tint.opacity(0.12), in: Capsule())
    }

    private func documentRow(_ document: ChapterLearningMap.Document) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                dismiss()
                onOpenDocument(document.target)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: document.kind == .note ? "doc.text" : "pencil.and.list.clipboard")
                        .foregroundStyle(document.kind == .note ? AppTheme.classroom : AppTheme.accent)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(document.title)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                        HStack(spacing: 6) {
                            Text(document.state.title)
                                .foregroundStyle(document.state == .reading ? AppTheme.accent : .secondary)
                            if document.doubtCount > 0 { Text("· 疑问 \(document.doubtCount)") }
                            if document.weakCount > 0 { Text("· 薄弱 \(document.weakCount)") }
                            if document.attemptedCount > 0 { Text("· 已练 \(document.attemptedCount)") }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let counterpart = scope.counterpart(of: document.target) {
                Button {
                    dismiss()
                    onOpenDocument(counterpart)
                } label: {
                    Label("打开对应" + (counterpart.kind == .note ? "笔记" : "练习"),
                          systemImage: "arrow.left.arrow.right")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.accent)
                }
                .buttonStyle(.plain)
                .padding(.leading, 32)
            }
        }
        .padding(.vertical, 3)
    }

    private func detailRow(_ item: ChapterLearningMap.Detail, symbol: String) -> some View {
        Button {
            open(item.route)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: symbol)
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    if let subtitle = item.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func open(_ route: ChapterLearningMap.Route) {
        switch route {
        case .document(let target):
            dismiss()
            onOpenDocument(target)
        case .study(let id):
            if let record = study.record(id) { selectedStudy = record }
        case .annotation(let id):
            if let item = annotations.items.first(where: { $0.id == id }) { selectedAnnotation = item }
        case .practice(let id):
            dismiss()
            onReview(id)
        case .weekly(let id):
            guard let run = weekly.runs.first(where: { $0.id == id && $0.state == .ready }) else { return }
            dismiss()
            onOpenWeeklyPaper(run)
        case .classroom:
            dismiss()
            onOpenClassroom()
        case .homeChat(let id):
            dismiss()
            onOpenHomeChat(id)
        case .assessment(let reference):
            selectedAssessment = reference
        }
    }
}
