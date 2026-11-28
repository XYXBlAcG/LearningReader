import SwiftUI
import AICore
import PracticeCore

extension StudyQuestion {
    var assessmentReference: QuestionAssessmentReference? {
        source.flatMap { .init(source: $0, title: label, question: request) }
    }
}

struct QuestionAssessmentView: View {
    let reference: QuestionAssessmentReference
    @ObservedObject var workspace: QuestionAssessmentWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var mastery: QuestionAssessment.Mastery?
    @State private var firstStep: QuestionAssessment.FirstStep?
    @State private var obstacle: QuestionAssessment.Obstacle?
    @State private var duration: QuestionAssessment.Duration?
    @State private var evidence = ReviewEvidence()
    @State private var editing: QuestionAssessment?
    @State private var issue: String?
    @State private var verification: QuestionVerification?
    @State private var reflection = ""
    private let incomingVerification: QuestionVerification?

    init(reference: QuestionAssessmentReference, workspace: QuestionAssessmentWorkspace, verification: QuestionVerification? = nil) {
        self.reference = reference
        self.workspace = workspace
        incomingVerification = verification
        _verification = State(initialValue: verification)
    }
    @State private var showOtherRecords = false

    private var courseRecords: [QuestionAssessment] { workspace.archive.matching(courseKey: reference.courseKey) }
    private var history: [QuestionAssessment] { workspace.archive.attempts(for: reference) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(reference.title).font(.headline)
                    Text(reference.source.path).font(.caption).foregroundStyle(.secondary)
                    if let last = history.first {
                        LabeledContent("最近自评", value: last.mastery.title)
                    }
                    if let message = issue ?? workspace.loadIssue { Text(message).foregroundStyle(.red) }
                }
                Section(editing == nil ? "本次作答" : "修改作答") {
                    Picker("掌握情况", selection: $mastery) {
                        Text("请选择").tag(QuestionAssessment.Mastery?.none)
                        ForEach(QuestionAssessment.Mastery.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }
                    Picker("起手情况", selection: $firstStep) {
                        Text("未记录").tag(QuestionAssessment.FirstStep?.none)
                        ForEach(QuestionAssessment.FirstStep.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }
                    Picker("首个卡点", selection: $obstacle) {
                        Text("未记录").tag(QuestionAssessment.Obstacle?.none)
                        ForEach(QuestionAssessment.Obstacle.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }
                    DisclosureGroup("补充情况") {
                        Picker("提示程度", selection: $evidence.hintLevel) {
                            Text("未记录").tag(Int?.none)
                            ForEach(Array(["无提示", "澄清条件", "指出原理", "给关键构造", "已看答案"].enumerated()), id: \.offset) { index, label in
                                Text(label).tag(Optional(index))
                            }
                        }
                        answerStatus("结论正确", value: $evidence.resultCorrect)
                        answerStatus("证明完整", value: $evidence.proofComplete)
                        Picker("用时", selection: $duration) {
                            Text("未记录").tag(QuestionAssessment.Duration?.none)
                            ForEach(QuestionAssessment.Duration.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                        }
                    }
                }
                Section("我的作答复盘") {
                    TextEditor(text: $reflection).frame(minHeight: 150)
                        .accessibilityLabel("我的作答复盘")
                    Menu("插入复盘提示", systemImage: "text.badge.plus") {
                        ForEach(["试过的方法", "卡在哪里", "想通的关键", "下次怎么做"], id: \.self) { prompt in
                            Button(prompt) {
                                reflection += (reflection.isEmpty ? "" : "\n\n") + prompt + "："
                            }
                        }
                    }
                    if reflection.utf8.count > QuestionAssessment.reflectionByteLimit {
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
                        .disabled(mastery == nil || workspace.loadIssue != nil || reflection.utf8.count > QuestionAssessment.reflectionByteLimit)
                }
            }
            .dismissKeyboardToolbar()
        }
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
        mastery = item?.mastery
        firstStep = item?.firstStep
        obstacle = item?.obstacle
        duration = item?.duration
        evidence = item?.evidence ?? ReviewEvidence()
        reflection = item?.reflection ?? ""
        verification = incomingVerification ?? (item?.reference.questionKey == reference.questionKey ? item?.verification : nil)
    }

    private func save() {
        guard let mastery else { return }
        var item = editing ?? QuestionAssessment(reference: reference, mastery: mastery)
        item.reference = reference
        item.mastery = mastery
        item.firstStep = firstStep
        item.obstacle = obstacle
        item.duration = duration
        item.evidence = evidence
        item.verification = verification
        let written = reflection.trimmingCharacters(in: .whitespacesAndNewlines)
        item.reflection = written.isEmpty ? nil : written
        item.updatedAt = max(Date(), item.updatedAt)
        do { try workspace.save(item); dismiss() }
        catch { issue = error.localizedDescription }
    }
}
