import SwiftUI
import AICore
import PracticeCore

extension StudyQuestion {
    var assessmentReference: QuestionAssessmentReference? {
        source.flatMap { .init(source: $0, title: label, question: request) }
    }
}

struct QuestionAssessmentForm: Equatable {
    var mastery: QuestionAssessment.Mastery?
    var firstStep: QuestionAssessment.FirstStep?
    var obstacle: QuestionAssessment.Obstacle?
    var duration: QuestionAssessment.Duration?
    var evidence: ReviewEvidence
    var reflection: String

    init() {
        mastery = nil
        firstStep = nil
        obstacle = nil
        duration = nil
        evidence = ReviewEvidence()
        reflection = ""
    }

    init(editing item: QuestionAssessment) {
        mastery = item.mastery
        firstStep = item.firstStep
        obstacle = item.obstacle
        duration = item.duration
        evidence = item.evidence
        reflection = item.reflection ?? ""
    }

    func materialize(editing item: QuestionAssessment?, reference: QuestionAssessmentReference,
                     verification: QuestionVerification?) -> QuestionAssessment? {
        guard let mastery else { return nil }
        var assessment = item ?? QuestionAssessment(reference: reference, mastery: mastery)
        assessment.reference = reference
        assessment.mastery = mastery
        assessment.firstStep = firstStep
        assessment.obstacle = obstacle
        assessment.duration = duration
        assessment.evidence = evidence
        assessment.verification = verification
        let written = reflection.trimmingCharacters(in: .whitespacesAndNewlines)
        assessment.reflection = written.isEmpty ? nil : written
        return assessment
    }

    static func sameContent(_ lhs: QuestionAssessment, _ rhs: QuestionAssessment) -> Bool {
        lhs.reference == rhs.reference && lhs.mastery == rhs.mastery
            && lhs.firstStep == rhs.firstStep && lhs.obstacle == rhs.obstacle
            && lhs.duration == rhs.duration && lhs.evidence == rhs.evidence
            && lhs.verification == rhs.verification && lhs.reflection == rhs.reflection
    }
}

struct QuestionAssessmentView: View {
    let reference: QuestionAssessmentReference
    @ObservedObject var workspace: QuestionAssessmentWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var form = QuestionAssessmentForm()
    @State private var editing: QuestionAssessment?
    @State private var issue: String?
    @State private var verification: QuestionVerification?
    private let incomingVerification: QuestionVerification?

    init(reference: QuestionAssessmentReference, workspace: QuestionAssessmentWorkspace, verification: QuestionVerification? = nil) {
        self.reference = reference
        self.workspace = workspace
        incomingVerification = verification
        _verification = State(initialValue: verification)
    }
    @State private var showOtherRecords = false

    private var courseRecords: [QuestionAssessment] { workspace.archive.matching(courseKey: reference.courseKey) }
    private var history: [QuestionAssessment] {
        workspace.archive.attempts(for: reference).sorted { $0.date > $1.date }
    }
    private var latest: QuestionAssessment? {
        workspace.latest(for: reference)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(reference.title).font(.headline)
                    Text(reference.source.path).font(.caption).foregroundStyle(.secondary)
                    if let latest {
                        LabeledContent("最近自评", value: latest.mastery.title)
                    }
                    if let message = issue ?? workspace.loadIssue { Text(message).foregroundStyle(AppTheme.dangerText) }
                }
                Section(editing == nil ? "本次作答" : "修改作答") {
                    Picker("掌握情况", selection: $form.mastery) {
                        Text("请选择").tag(QuestionAssessment.Mastery?.none)
                        ForEach(QuestionAssessment.Mastery.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }
                    Picker("起手情况", selection: $form.firstStep) {
                        Text("未记录").tag(QuestionAssessment.FirstStep?.none)
                        ForEach(QuestionAssessment.FirstStep.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }
                    Picker("首个卡点", selection: $form.obstacle) {
                        Text("未记录").tag(QuestionAssessment.Obstacle?.none)
                        ForEach(QuestionAssessment.Obstacle.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }
                    DisclosureGroup("补充情况") {
                        Picker("提示程度", selection: $form.evidence.hintLevel) {
                            Text("未记录").tag(Int?.none)
                            ForEach(Array(["无提示", "澄清条件", "指出原理", "给关键构造", "已看答案"].enumerated()), id: \.offset) { index, label in
                                Text(label).tag(Optional(index))
                            }
                        }
                        answerStatus("结论正确", value: $form.evidence.resultCorrect)
                        answerStatus("证明完整", value: $form.evidence.proofComplete)
                        TextField("具体卡点或错误记录（可选）", text: Binding(
                            get: { form.evidence.error ?? "" },
                            set: { form.evidence.error = $0.isEmpty ? nil : String($0.prefix(500)) }
                        ))
                        .font(.subheadline)
                        Picker("用时", selection: $form.duration) {
                            Text("未记录").tag(QuestionAssessment.Duration?.none)
                            ForEach(QuestionAssessment.Duration.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                        }
                    }
                }
                Section("我的作答复盘") {
                    TextEditor(text: $form.reflection)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .frame(minHeight: 150)
                        .studyInputSurface()
                        .accessibilityLabel("我的作答复盘")
                    Menu("插入复盘提示", systemImage: "text.badge.plus") {
                        ForEach(["试过的方法", "卡在哪里", "想通的关键", "下次怎么做"], id: \.self) { prompt in
                            Button(prompt, systemImage: "questionmark.circle") {
                                form.reflection += (form.reflection.isEmpty ? "" : "\n\n") + prompt + "："
                            }
                        }
                    }
                    if form.reflection.utf8.count > QuestionAssessment.reflectionByteLimit {
                        Text("复盘内容过长，请精简后保存。").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let verification {
                    Section("答案核验") {
                        LabeledContent(verification.title, value: verification.method == .symbolic ? "符号计算" : "AI 参考")
                        IntegralMathContent(markdown: verification.detail)
                        Button("移除核验结果", role: .destructive) { self.verification = nil }
                    }
                }
                if !history.isEmpty {
                    Section("作答历史") {
                        ForEach(history) { item in
                            Button {
                                load(item)
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    LabeledContent(item.date.formatted(date: .abbreviated, time: .shortened), value: item.mastery.title)
                                    if let reflection = item.reflection {
                                        Text(reflection).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }
                            }
                            .swipeActions {
                                Button("删除", role: .destructive) {
                                    do {
                                        try workspace.delete(item.id)
                                        if editing?.id == item.id { load(nil) }
                                    } catch { issue = error.localizedDescription }
                                }
                            }
                        }
                        if editing != nil { Button("新增一次作答") { load(nil) } }
                    }
                }
                if courseRecords.contains(where: { $0.reference.questionKey != reference.questionKey }) {
                    Section {
                        DisclosureGroup("关联旧记录", isExpanded: $showOtherRecords) {
                            ForEach(courseRecords.filter { $0.reference.questionKey != reference.questionKey }) { item in
                                Button {
                                    load(item)
                                } label: {
                                    LabeledContent {
                                        Text(item.mastery.title)
                                    } label: {
                                        Text(item.reference.title)
                                        Text(item.reference.source.path)
                                    }
                                }
                            }
                        }
                        if let editing, editing.reference.questionKey != reference.questionKey {
                            Text("保存会把所选作答关联到当前题目。").font(.caption)
                        }
                    }
                }
            }
            .navigationTitle("作答自评")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                        .disabled(form.mastery == nil || workspace.loadIssue != nil || form.reflection.utf8.count > QuestionAssessment.reflectionByteLimit)
                }
            }
            .dismissKeyboardToolbar()
        }
        .environment(\.font, nil)
    }

    private func answerStatus(_ title: String, value: Binding<Bool?>) -> some View {
        Picker(title, selection: value) {
            Text("未记录").tag(Bool?.none)
            Text("是").tag(Optional(true))
            Text("否").tag(Optional(false))
        }
    }

    private func load(_ item: QuestionAssessment?) {
        editing = item
        form = item.map { QuestionAssessmentForm(editing: $0) } ?? QuestionAssessmentForm()
        verification = incomingVerification ?? (item?.reference.questionKey == reference.questionKey ? item?.verification : nil)
    }

    private func save() {
        guard var item = form.materialize(editing: editing, reference: reference, verification: verification) else { return }
        if editing == nil, let latest, QuestionAssessmentForm.sameContent(item, latest) {
            dismiss()
            return
        }
        item.updatedAt = max(Date(), item.updatedAt)
        do { try workspace.save(item); dismiss() }
        catch { issue = error.localizedDescription }
    }
}

struct QuickAssessmentBar: View {
    let reference: QuestionAssessmentReference
    @ObservedObject var workspace: QuestionAssessmentWorkspace
    @Binding var issue: String?
    var revealed = false
    var baseline: QuestionAssessment? = nil
    var onSelect: ((QuestionAssessment.Mastery) -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var undo: QuestionAssessmentWorkspace.Change?
    @State private var detail = false

    private var latest: QuestionAssessment? { workspace.latest(for: reference) }
    private let choices: [(String, QuestionAssessment.Mastery, QuestionAssessment.FirstStep)] = [
        ("独立完成", .independent, .independent),
        ("提示后完成", .developing, .prompted),
        ("仍然不会", .unable, .stuck)
    ]
    private let obstacles: [(String, QuestionAssessment.Obstacle)] = [
        ("没想到方法", .method),
        ("定理不熟", .concept),
        ("计算出错", .calculation),
        ("证明不严谨", .reasoning),
        ("其他", .other)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(latest.map { "已标记：\(latestLabel(for: $0))" } ?? "做完后标记")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if let baseline, let latest, baseline.id != latest.id {
                        Text("上次：\(PracticeProgress.label(baseline)) → 这次：\(PracticeProgress.label(latest))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                if undo != nil {
                    Button("撤销") { revert() }
                        .font(.caption)
                }
                Button("详细自评") { detail = true }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.accentText)
                    .buttonStyle(.plain)
                    .frame(minHeight: 32)
            }
            LazyVGrid(columns: dynamicTypeSize.isAccessibilitySize
                      ? [GridItem(.flexible(), spacing: 8)]
                      : Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                      alignment: .leading, spacing: 8) {
                ForEach(Array(choices.enumerated()), id: \.offset) { _, choice in
                    choiceButton(choice.0, mastery: choice.1, firstStep: choice.2)
                }
            }
            if let latest, latest.mastery != .independent {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)],
                          alignment: .leading, spacing: 8) {
                    ForEach(Array(obstacles.enumerated()), id: \.offset) { _, obstacle in
                        obstacleButton(obstacle.0, obstacle: obstacle.1, latest: latest)
                    }
                }
            }
            if latest != nil {
                Toggle("看过答案", isOn: Binding(
                    get: { workspace.latest(for: reference)?.evidence.answerRevealed == true },
                    set: { value in
                        do {
                            undo = try workspace.setAnswerRevealed(value, reference)
                            issue = nil
                        } catch { issue = error.localizedDescription }
                    }
                ))
                .font(.caption)
            }
        }
        .padding(12)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous)
                .strokeBorder(StudyAppearance.separator)
        }
        .sheet(isPresented: $detail) { QuestionAssessmentView(reference: reference, workspace: workspace) }
        .onChange(of: latest?.id) { _, _ in clearStaleUndo() }
        .onChange(of: latest?.date) { _, _ in clearStaleUndo() }
        .onChange(of: latest?.updatedAt) { _, _ in clearStaleUndo() }
    }

    private func choiceButton(_ title: String, mastery: QuestionAssessment.Mastery,
                              firstStep: QuestionAssessment.FirstStep) -> some View {
        let selected = latest?.mastery == mastery
        return Button {
            guard !selected else { return }
            save(mastery: mastery, firstStep: firstStep, obstacle: nil)
        } label: {
            Text(title)
                .font(.footnote.weight(.medium))
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 40)
                .padding(.horizontal, 4)
                .background(selected ? AppTheme.accentSurface : Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: StudyAppearance.radiusControl, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: StudyAppearance.radiusControl, style: .continuous)
                        .strokeBorder(selected ? AppTheme.accentText.opacity(0.6) : Color.primary.opacity(0.08), lineWidth: 1)
                }
                .foregroundStyle(selected ? AppTheme.accentText : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func obstacleButton(_ title: String, obstacle: QuestionAssessment.Obstacle,
                                latest: QuestionAssessment) -> some View {
        let selected = latest.obstacle == obstacle
        return Button {
            save(mastery: latest.mastery, firstStep: latest.firstStep,
                 obstacle: selected ? nil : obstacle)
        } label: {
            Text(title)
                .font(.caption.weight(.medium))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(selected ? AppTheme.accentSurface : Color.primary.opacity(0.04),
                            in: Capsule())
                .foregroundStyle(selected ? AppTheme.accentText : Color.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func latestLabel(for item: QuestionAssessment) -> String {
        choices.first { $0.1 == item.mastery }?.0 ?? item.mastery.title
    }

    private func save(mastery: QuestionAssessment.Mastery, firstStep: QuestionAssessment.FirstStep?,
                      obstacle: QuestionAssessment.Obstacle?) {
        do {
            undo = try workspace.quickSave(reference, mastery: mastery,
                                           firstStep: firstStep, obstacle: obstacle,
                                           revealed: revealed)
            issue = nil
            onSelect?(mastery)
        } catch {
            issue = error.localizedDescription
        }
    }

    private func revert() {
        guard let undo else { return }
        guard let current = latest,
              current.id == undo.current.id,
              current.date == undo.current.date,
              current.updatedAt == undo.current.updatedAt else {
            self.undo = nil
            issue = "这条标记已在其他地方更新，无法撤销。"
            return
        }
        do {
            try workspace.revert(undo)
            self.undo = nil
            issue = nil
        } catch {
            issue = error.localizedDescription
        }
    }

    private func clearStaleUndo() {
        guard let undo else { return }
        guard let current = latest,
              current.id == undo.current.id,
              current.date == undo.current.date,
              current.updatedAt == undo.current.updatedAt else {
            self.undo = nil
            return
        }
    }
}
