import SwiftUI
import PracticeCore
import LearningCore
import AICore

struct PracticeDetailView: View {
    private let queue: [UUID]?
    @EnvironmentObject private var practice: PracticeWorkspace
    @EnvironmentObject private var ai: AIWorkspace
    @EnvironmentObject private var toast: ToastCenter
    @State private var currentID: UUID
    @State private var revealed = false
    @State private var lastReviewed: UUID?
    @State private var finished = false
    @State private var notes = false
    @State private var evidence = false
    @State private var editingAnswer = false
    @State private var assessmentIssue: String?
    @State private var pendingMastery: QuestionAssessment.Mastery?
    @State private var tally: [ReviewConfidence: Int] = [:]

    init(id: UUID, queue: [UUID]? = nil) {
        _currentID = State(initialValue: id)
        self.queue = queue
    }

    var body: some View {
        ZStack {
            ReviewSessionBackground(tint: AppTheme.assistant)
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

    private func session(_ item: PracticeItem) -> some View {
        let session = practice.session
        let reviewing = session?.isReviewingPrevious == true
        return VStack(spacing: 12) {
            ReviewProgressHeader(label: reviewing ? "回看题目" : kindLabel(item), symbol: kindSymbol(item), tint: tint(item),
                                 current: min((session?.position ?? 0) + 1, session?.ids.count ?? 1),
                                 total: session?.ids.count ?? 1,
                                 revealed: revealed,
                                 detail: tallyDetail,
                                 step: session?.step,
                                 totalSteps: session?.totalSteps,
                                 isReviewingPrevious: reviewing,
                                 onBack: (session?.step ?? 0) > 0 && !reviewing ? { practice.goBack() } : nil)
            QuestionToolboxButton(source: item.kind == "vocabulary" || (item.kind == "toolbox" && !revealed) ? nil : item.source)
                .font(.caption)
            ScrollView {
                ReviewFlipCard(revealed: revealed || reviewing, tint: tint(item), hint: frontHint(item), revealedHint: "参考答案",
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
        .sheet(isPresented: $evidence) { ReviewEvidenceEditor() }
        .sheet(isPresented: $editingAnswer) { PracticeAnswerEditor(item: item) }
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
        VStack(alignment: .leading, spacing: 16) {
            FormulaSummary(source: item.title)
                .font(.title3.weight(.semibold))
            PracticeMarkdownFace(markdown: item.question)
        }
    }

    private func back(_ item: PracticeItem) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            FormulaSummary(source: item.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            PracticeMarkdownFace(markdown: item.answer.isEmpty ? "暂无参考答案，可在题目笔记中补充或稍后处理。" : item.answer)
        }
    }

    @ViewBuilder private func footer(_ item: PracticeItem, reviewing: Bool) -> some View {
        VStack(spacing: 10) {
            if reviewing {
                ReviewRevealButton(title: "回到当前进度", tint: AppTheme.accent) { practice.resumeCurrent() }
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
                    QuickAssessmentBar(reference: reference, workspace: ai.assessments,
                                       issue: $assessmentIssue, revealed: true,
                                       onSelect: { mastery in choose(mastery, for: item) })
                    .id(reference.questionKey)
                }
                if pendingMastery != nil {
                    Button("下一题", systemImage: "arrow.right") {
                        guard let mastery = pendingMastery else { return }
                        pendingMastery = nil
                        grade(item, mastery.reviewConfidence)
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button("作答记录（自评）") { evidence = true }
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ReviewRevealButton(title: "显示答案", tint: AppTheme.accent) { revealAnswer() }
            }
            if !reviewing {
                Button("稍后处理") { deferCurrent() }
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
    }

    private var tallyDetail: String? {
        guard !tally.isEmpty else { return nil }
        return "独立完成 \(tally[.remembered] ?? 0) · 提示后完成 \(tally[.uncertain] ?? 0) · 仍不会 \(tally[.forgotten] ?? 0)"
    }

    private var completion: some View {
        ReviewCompletionView(tint: AppTheme.accent, title: "本轮完成",
                             message: "稍后处理的题目仍保留在到期列表。", tally: tally) {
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
                Button("题目笔记", systemImage: "square.and.pencil") { notes = true }
                if item.kind != "toolbox" {
                    Button("补充或修改参考答案", systemImage: "text.book.closed") { editingAnswer = true }
                }
                NavigationLink("历史作答") { ReviewHistoryView(item: item) }
                if revealed {
                    Button("隐藏答案") {
                        practice.reveal(false)
                        if practice.issue == nil { revealed = false }
                    }
                }
                Toggle("收藏", isOn: Binding(get: { item.favorite }, set: { value in
                    practice.update(item) { $0.favorite = value }
                    if practice.issue == nil { toast.show(value ? "已收藏" : "已取消收藏", icon: value ? "star.fill" : "star") }
                }))
                Toggle("错题", isOn: Binding(get: { item.mistake }, set: { value in practice.update(item) { $0.mistake = value } }))
                Toggle("安排复习", isOn: Binding(get: { item.scheduled }, set: { value in practice.update(item) { $0.scheduled = value } }))
                if item.isRemoved {
                    Button("恢复复习", systemImage: "arrow.uturn.backward") { practice.restoreReview(item) }
                } else {
                    Button("不再复习", systemImage: "minus.circle", role: .destructive) { practice.removeFromReview(item) }
                }
                Button("撤销上次评分") {
                    if let lastReviewed, let previous = practice.items.first(where: { $0.id == lastReviewed }) {
                        practice.undo(previous)
                        if practice.issue == nil { currentID = lastReviewed; self.lastReviewed = nil; revealed = true }
                    }
                }
                .disabled(lastReviewed == nil)
            } label: {
                Image(systemName: "ellipsis.circle").appMenuIcon()
            }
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

    private func choose(_ mastery: QuestionAssessment.Mastery, for item: PracticeItem) {
        switch mastery {
        case .independent:
            pendingMastery = nil
            grade(item, .remembered)
        case .developing, .unable:
            pendingMastery = mastery
        }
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

    private func deferCurrent() {
        practice.deferCurrent()
        guard practice.issue == nil else { return }
        advanced()
    }

    private func advanced() {
        revealed = false
        pendingMastery = nil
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
        default: "问答题"
        }
    }

    private func kindSymbol(_ item: PracticeItem) -> String {
        switch item.kind {
        case "knowledge", "toolbox": "rectangle.stack.fill"
        default: "questionmark.circle.fill"
        }
    }

    private func frontHint(_ item: PracticeItem) -> String {
        (item.kind == "knowledge" || item.kind == "toolbox") ? "先回忆，再翻面" : "先作答，再看答案"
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
        MarkdownContentView(markdown: markdown, onHeight: { height = $0 })
            .frame(height: max(1, height))
    }
}
