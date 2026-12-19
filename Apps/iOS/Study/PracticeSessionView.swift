import SwiftUI
import PracticeCore
import LearningCore
import AICore

struct PracticeDetailView: View {
    private let queue: [UUID]?
    @EnvironmentObject private var practice: PracticeWorkspace
    @EnvironmentObject private var ai: AIWorkspace
    @EnvironmentObject private var toast: ToastCenter
    @Environment(\.toolboxContext) private var toolboxContext
    @State private var currentID: UUID
    @State private var revealed = false
    @State private var lastReviewed: UUID?
    @State private var finished = false
    @State private var notes = false
    @State private var editingAnswer = false
    @State private var toolboxShowing = false
    @State private var assessmentIssue: String?
    @State private var tally: [ReviewConfidence: Int] = [:]
    @State private var deferredCount = 0

    init(id: UUID, queue: [UUID]? = nil) {
        _currentID = State(initialValue: id)
        self.queue = queue
    }

    var body: some View {
        ZStack {
            ReviewSessionBackground(tint: currentTint)
            if finished {
                completion
            } else if let item = practice.items.first(where: { $0.id == currentID }) {
                session(item)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var currentTint: Color {
        practice.items.first { $0.id == currentID }.map { tint($0) } ?? AppTheme.assistant
    }

    private func session(_ item: PracticeItem) -> some View {
        let session = practice.session
        let reviewing = session?.isReviewingPrevious == true
        return VStack(spacing: 12) {
            ReviewProgressHeader(label: reviewing ? "回看题目" : kindLabel(item), symbol: kindSymbol(item), tint: tint(item),
                                 current: min((session?.position ?? 0) + 1, session?.ids.count ?? 1),
                                 total: session?.ids.count ?? 1,
                                 revealed: revealed,
                                 step: session?.step,
                                 totalSteps: session?.totalSteps,
                                 isReviewingPrevious: reviewing)
            ScrollView {
                ReviewFlipCard(revealed: revealed || reviewing, tint: tint(item), revealedHint: "参考答案",
                               action: revealed || reviewing ? nil : revealAnswer,
                               front: { front(item) },
                               back: { back(item) })
                    .padding(.horizontal, 20)
                    .padding(.vertical, 4)
            }
            .id(CardPosition(item: item.id, answer: revealed || reviewing))
            footer(item, reviewing: reviewing)
        }
        .padding(.top, 8)
        .padding(.bottom, 10)
        .modifier(FormulaNavigationTitle(source: item.title))
        .toolbar { menu(item) }
        .sheet(isPresented: $notes) { PracticeNoteEditor(item: item) }
        .sheet(isPresented: $editingAnswer) { PracticeAnswerEditor(item: item) }
        .sheet(isPresented: $toolboxShowing) { toolboxSheet(for: item) }
        .onAppear {
            practice.begin(currentID, ids: queue)
            revealed = practice.session?.revealed ?? false
            lastReviewed = practice.session?.lastGraded
        }
        .alert("自评保存失败", isPresented: Binding(get: { assessmentIssue != nil },
                                                set: { if !$0 { assessmentIssue = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(assessmentIssue ?? "")
        }
    }

    private struct CardPosition: Hashable {
        let item: UUID
        let answer: Bool
    }

    private func front(_ item: PracticeItem) -> some View {
        PracticeMarkdownFace(markdown: item.question)
    }

    private func back(_ item: PracticeItem) -> some View {
        PracticeMarkdownFace(markdown: item.answer.isEmpty ? "暂无参考答案，可在题目笔记中补充或稍后处理。" : item.answer)
    }

    @ViewBuilder private func footer(_ item: PracticeItem, reviewing: Bool) -> some View {
        VStack(spacing: 10) {
            if reviewing {
                ReviewRevealButton(title: "回到当前进度") { practice.resumeCurrent() }
                Text("回看中，评分已暂停；回到当前进度后可继续作答。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if revealed {
                if item.answer.isEmpty {
                    Text("暂无参考答案，可在菜单补充答案或稍后处理。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let reference = assessmentReference(for: item) {
                    ReviewAssessmentPanel(reference: reference, workspace: ai.assessments,
                                          revealed: revealed, issue: $assessmentIssue,
                                          onGrade: { mastery in grade(item, mastery.reviewConfidence) })
                        .id(reference.questionKey)
                }
            } else {
                ReviewRevealButton(title: "显示答案") { revealAnswer() }
            }
            if !reviewing {
                Button {
                    deferCurrent()
                } label: {
                    Text("稍后处理")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
    }

    private var completion: some View {
        ReviewCompletionView(tint: AppTheme.primaryFill, title: "本轮完成",
                             message: deferredCount > 0 ? "已稍后处理 \(deferredCount) 题，仍保留在到期列表。" : nil,
                             labels: [.remembered: "独立完成", .uncertain: "提示后完成", .forgotten: "仍然不会"],
                             tally: tally) {
            if let lastReviewed, let previous = practice.items.first(where: { $0.id == lastReviewed }) {
                ReviewSecondaryButton(title: "撤销上次评分", symbol: "arrow.uturn.backward") {
                    practice.undo(previous)
                    guard practice.issue == nil else { return }
                    currentID = lastReviewed
                    revealed = true
                    finished = false
                    self.lastReviewed = nil
                }
            }
        }
    }

    @ToolbarContentBuilder private func menu(_ item: PracticeItem) -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Section {
                    if canReviewPrevious {
                        Button("回看上一题", systemImage: "chevron.backward") { practice.goBack() }
                    }
                    Button("题目笔记", systemImage: "square.and.pencil") { notes = true }
                    if item.kind != "toolbox" {
                        Button("补充或修改参考答案", systemImage: "text.book.closed") { editingAnswer = true }
                    }
                    if let source = toolboxSource(for: item) {
                        Button(source.kind == "toolbox" ? "查看工具原卡" : "查看关联工具", systemImage: "wrench.and.screwdriver") {
                            toolboxShowing = true
                        }
                    }
                    NavigationLink {
                        ReviewHistoryView(item: item)
                    } label: {
                        Label("历史作答", systemImage: "clock.arrow.circlepath")
                    }
                    if let source = item.source {
                        Button("复制来源路径", systemImage: QuestionActionIcon.copy.symbol) {
                            UIPasteboard.general.string = source.path
                            toast.show("已复制来源路径", icon: QuestionActionIcon.copy.symbol)
                        }
                    }
                }
                Section {
                    if revealed {
                        Button("隐藏答案", systemImage: "eye.slash") {
                            practice.reveal(false)
                            if practice.issue == nil { revealed = false }
                        }
                    }
                    Toggle("收藏", systemImage: item.favorite ? "star.fill" : "star", isOn: Binding(get: { item.favorite }, set: { value in
                        practice.update(item) { $0.favorite = value }
                        if practice.issue == nil { toast.show(value ? "已收藏" : "已取消收藏", icon: value ? "star.fill" : "star") }
                    }))
                    Toggle("错题", systemImage: item.mistake ? "flag.fill" : "flag", isOn: Binding(get: { item.mistake }, set: { value in practice.update(item) { $0.mistake = value } }))
                    Toggle("安排复习", systemImage: item.scheduled ? "calendar.badge.clock" : "calendar", isOn: Binding(get: { item.scheduled }, set: { value in practice.update(item) { $0.scheduled = value } }))
                }
                Section {
                    if item.isRemoved {
                        Button("恢复复习", systemImage: "arrow.uturn.backward") { practice.restoreReview(item) }
                    } else {
                        Button("不再复习", systemImage: "minus.circle", role: .destructive) { practice.removeFromReview(item) }
                    }
                    Button("撤销上次评分", systemImage: "arrow.uturn.backward") {
                        if let lastReviewed, let previous = practice.items.first(where: { $0.id == lastReviewed }) {
                            practice.undo(previous)
                            if practice.issue == nil { currentID = lastReviewed; self.lastReviewed = nil; revealed = true }
                        }
                    }
                    .disabled(lastReviewed == nil)
                }
            } label: {
                Image(systemName: "ellipsis").appMenuIcon()
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
        }
    }

    private func toolboxSource(for item: PracticeItem) -> StudySource? {        guard item.kind != "vocabulary",
              let source = item.source,
              ["exercise", "toolbox"].contains(source.kind),
              let context = toolboxContext,
              source.courseID == context.courseID else { return nil }
        if item.kind == "toolbox" && !revealed { return nil }
        return source
    }

    @ViewBuilder private func toolboxSheet(for item: PracticeItem) -> some View {
        if let source = toolboxSource(for: item), let context = toolboxContext {
            Group {
                if source.kind == "toolbox" {
                    ToolboxView(snapshot: context.snapshot, courseID: context.courseID, onOpen: context.open, filterIDs: [source.path])
                } else {
                    QuestionToolboxView(context: context, question: .init(path: source.path, number: source.questionNumber ?? Int(source.anchor)))
                }
            }
            .environment(\.font, nil)
        }
    }

    private func revealAnswer() {
        practice.reveal(true)
        guard practice.issue == nil else { return }
        revealed = true
    }

    private func grade(_ item: PracticeItem, _ choice: ReviewConfidence) {
        syncAssessmentEvidence(for: item)
        guard practice.issue == nil else { return }
        practice.grade(item, choice.rawValue)
        guard practice.issue == nil else { return }
        tally[choice, default: 0] += 1
        lastReviewed = item.id
        advanced()
    }

    private func syncAssessmentEvidence(for item: PracticeItem) {
        guard let reference = assessmentReference(for: item),
              let latest = ai.assessments.latest(for: reference) else { return }
        var evidence = practice.session?.evidence ?? ReviewEvidence()
        if evidence.answerRevealed == nil { evidence.answerRevealed = latest.evidence.answerRevealed }
        if evidence.hintLevel == nil { evidence.hintLevel = latest.evidence.hintLevel }
        if evidence.error == nil, let obstacle = latest.obstacle { evidence.error = obstacle.title }
        if evidence.minutes == nil, let duration = latest.duration { evidence.minutes = duration.minutes }
        practice.saveEvidence(evidence)
    }

    private func assessmentReference(for item: PracticeItem) -> QuestionAssessmentReference? {
        let source: StudySource
        if let existing = item.source, !existing.courseID.isEmpty, !existing.anchor.isEmpty {
            source = existing
        } else {
            source = StudySource(courseID: "practice", kind: "review", path: "练习库",
                                 anchor: item.id.uuidString, courseKey: "practice")
        }
        return .init(source: source, title: item.title, question: item.question)
    }

    private var canReviewPrevious: Bool {
        (practice.session?.step ?? 0) > 0 && practice.session?.isReviewingPrevious != true
    }

    private func deferCurrent() {
        practice.deferCurrent()
        guard practice.issue == nil else { return }
        deferredCount += 1
        advanced()
    }

    private func advanced() {
        revealed = false
        assessmentIssue = nil
        if let next = practice.session?.current {
            currentID = next
        } else {
            finished = true
        }
    }

    private func kindLabel(_ item: PracticeItem) -> String {
        switch item.kind {
        case "vocabulary": "英语词汇"
        case "knowledge", "toolbox": "闪卡"
        default: "题目"
        }
    }

    private func kindSymbol(_ item: PracticeItem) -> String {
        switch item.kind {
        case "knowledge", "toolbox": "rectangle.stack.fill"
        default: "questionmark.circle.fill"
        }
    }

    private func tint(_ item: PracticeItem) -> Color {
        (item.kind == "knowledge" || item.kind == "toolbox") ? AppTheme.assistant : AppTheme.review
    }
}

private extension QuestionAssessment.Mastery {
    var reviewConfidence: ReviewConfidence {
        switch self {
        case .independent: .remembered
        case .developing: .uncertain
        case .unable: .forgotten
        }
    }
}

private struct PracticeMarkdownFace: View {
    let markdown: String
    @State private var height: Double = 1

    var body: some View {
        MarkdownContentView(markdown: markdown, onHeight: { height = $0 }, transparentBackground: true)
            .frame(height: max(1, height))
    }
}
