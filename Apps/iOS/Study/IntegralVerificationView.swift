import SwiftUI
import AICore
import PracticeCore

struct IntegralVerificationView: View {
    let context: IntegralQuestionContext
    var initialSelection: Int? = nil
    var resultID: UUID? = nil
    @EnvironmentObject private var ai: AIWorkspace

    var body: some View {
        IntegralVerificationForm(context: context, initialSelection: initialSelection, resultID: resultID, workspace: ai.integralVerification)
    }
}

private struct IntegralVerificationForm: View {
    let context: IntegralQuestionContext
    let initialSelection: Int?
    let resultID: UUID?
    @ObservedObject var workspace: IntegralVerificationWorkspace
    @EnvironmentObject private var ai: AIWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var id: UUID?
    @State private var previous = false
    @State private var photoSource: AIImageSource?
    @State private var pendingImage: AIImage?
    @State private var attachment: IntegralVerificationDraft.Result?

    var body: some View {
        NavigationStack {
            if let id, let draft = workspace.drafts[id] {
                form(draft)
            } else {
                ProgressView()
            }
        }
        .environment(\.font, nil)
        .onAppear {
            guard id == nil else { return }
            let opened = workspace.open(context)
            if let initialSelection { workspace.select(initialSelection, in: opened) }
            id = opened
        }
    }

    private func form(_ draft: IntegralVerificationDraft) -> some View {
        let id = draft.id
        let entry = draft.entry
        return Form {
            basis(draft)
            answer(draft)
            Section {
                if let label = workspace.running[id] {
                    HStack {
                        ProgressView()
                        Text(label).font(.callout)
                        Spacer()
                        Button("停止") { workspace.cancel(id) }
                    }
                } else {
                    Button("开始核验", systemImage: "checkmark.circle") { workspace.verify(id) }
                        .disabled(!entry.input.normalized.isValid)
                    Button("请 AI 复核", systemImage: "sparkles") { workspace.review(id, ai: ai) }
                        .disabled(!entry.input.normalized.isValid)
                }
                if let issue = entry.issue ?? workspace.storageIssue {
                    Text(issue).font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let result = entry.symbolic { resultSection(result, entry: entry) }
            if let opinion = resultID.flatMap({ entry.reviews[$0] }) ?? entry.opinion {
                resultSection(opinion, entry: entry)
            }
        }
        .navigationTitle("不定积分核验")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(workspace.running[id] == nil ? "完成" : "继续学习") { dismiss() } }
            ToolbarItem(placement: .primaryAction) { AssistantQuickLauncher() }
        }
        .sheet(item: $photoSource, onDismiss: {
            guard let image = pendingImage else { return }
            pendingImage = nil
            workspace.recognize(id, image: image, ai: ai)
        }) { source in
            AIPhotoFlow(source: source, purpose: .transcribe) { image in
                pendingImage = image
                photoSource = nil
            }
        }
        .sheet(isPresented: $previous) {
            if let old = workspace.previousDraft(for: id) {
                IntegralVerificationView(context: old.context)
            }
        }
        .sheet(isPresented: Binding(get: { attachment != nil }, set: { if !$0 { attachment = nil } })) {
            if let reference = draft.context.assessment, let attachment {
                QuestionAssessmentView(reference: reference, workspace: ai.assessments, verification: attachment.verification)
            }
        }
    }

    private func basis(_ draft: IntegralVerificationDraft) -> some View {
        let id = draft.id
        return Section("核验基准") {
            Text(draft.context.title).font(.headline)
            if workspace.previousDraft(for: id) != nil {
                Button("题干已更新，查看旧草稿", systemImage: "clock.arrow.circlepath") { previous = true }
            }
            if draft.context.problems.count > 1 {
                Picker("小问", selection: Binding(get: { draft.selection }, set: { workspace.select($0, in: id) })) {
                    Text("手动输入").tag(-1)
                    ForEach(Array(draft.context.problems.enumerated()), id: \.offset) { index, item in
                        Text(item.integrand).tag(index)
                    }
                }
            }
            Picker("对照方式", selection: Binding(get: { draft.entry.input.mode }, set: { mode in
                workspace.update(id) {
                    $0.input.mode = mode
                    $0.input.target = mode == .integrand ? draft.problem?.integrand ?? "" : ""
                }
            })) {
                ForEach(QuestionVerification.Basis.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            TextField(draft.entry.input.mode.title + "的 LaTeX", text: input(\.target, in: id), axis: .vertical)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
            if !draft.context.referenceCandidates.isEmpty {
                Menu("从参考答案提取原函数", systemImage: "function") {
                    ForEach(draft.context.referenceCandidates, id: \.self) { formula in
                        Button(formula, systemImage: "function") { useReference(formula, in: id) }
                    }
                }
            }
            if let formula = draft.entry.localReference {
                Button("使用本地求得的原函数") { useReference(formula, in: id) }
            } else if draft.problem != nil {
                Button("在本机求参考原函数") { workspace.solveReference(id) }
                    .disabled(workspace.running[id] != nil)
            }
            TextField("积分变量", text: input(\.variable, in: id))
                .autocorrectionDisabled().textInputAutocapitalization(.never)
            TextField("区间，可留空", text: input(\.interval, in: id)).autocorrectionDisabled()
        }
    }

    private func answer(_ draft: IntegralVerificationDraft) -> some View {
        let id = draft.id
        let entry = draft.entry
        return Section("你的答案") {
            HStack {
                Button("拍照", systemImage: "camera") { photoSource = .camera }
                Spacer()
                Button("选照片", systemImage: "photo") { photoSource = .library }
            }
            .buttonStyle(.borderless)
            .disabled(workspace.running[id] != nil)
            if entry.photo {
                Menu("已保留裁剪照片", systemImage: "photo") {
                    Button("重新识别", systemImage: "arrow.clockwise") { workspace.recognize(id, ai: ai) }
                        .disabled(workspace.running[id] != nil)
                    Button("移除照片", systemImage: "trash", role: .destructive) { workspace.removePhoto(id) }
                        .disabled(workspace.running[id] != nil)
                }
            }
            let candidates = resultID.flatMap { entry.transcriptions[$0] } ?? entry.candidates
            if !candidates.isEmpty {
                Menu("应用识别候选", systemImage: "text.viewfinder") {
                    ForEach(candidates, id: \.self) { formula in
                        Button(formula, systemImage: "function") { workspace.update(id) { $0.input.candidate = formula } }
                    }
                }
            }
            TextField("输入或修正 LaTeX", text: input(\.candidate, in: id), axis: .vertical)
                .font(.body.monospaced()).lineLimit(2...6)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
            let formula = IntegralQuestionContext.clean(entry.input.candidate)
            if !formula.isEmpty { IntegralMathContent(markdown: "$$\n" + formula + "\n$$") }
        }
    }

    private func resultSection(_ result: IntegralVerificationDraft.Result, entry: IntegralVerificationDraft.Entry) -> some View {
        let verification = result.verification
        let current = result.matches(entry.input)
        return Section(verification.method == .symbolic ? "符号核验" : "AI 复核") {
            Text(verification.title).font(.headline)
            if !current {
                Text("此结果对应修改前的公式或区间。").font(.caption).foregroundStyle(.secondary)
            }
            IntegralMathContent(markdown: result.markdown)
            if current && context.assessment != nil {
                Button("附到作答自评", systemImage: "square.and.pencil") { attachment = result }
            }
        }
    }

    private func input(_ path: WritableKeyPath<IntegralVerificationInput, String>, in id: UUID) -> Binding<String> {
        Binding(get: { workspace.drafts[id]?.entry.input[keyPath: path] ?? "" }, set: { value in
            workspace.update(id) { $0.input[keyPath: path] = value }
        })
    }

    private func useReference(_ formula: String, in id: UUID) {
        workspace.update(id) {
            $0.input.mode = .reference
            $0.input.target = formula
        }
    }
}

struct IntegralMathContent: View {
    let markdown: String
    @State private var height: CGFloat = 90

    var body: some View {
        MarkdownContentView(markdown: markdown, onHeight: { height = max(58, $0) })
            .frame(height: height)
    }
}
