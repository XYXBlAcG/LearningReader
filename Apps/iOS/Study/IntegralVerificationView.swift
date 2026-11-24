import SwiftUI
import AICore
import PracticeCore

struct IntegralVerificationView: View {
    let context: IntegralQuestionContext
    @EnvironmentObject private var ai: AIWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var input: IntegralVerificationInput
    @State private var problem: IntegralQuestionContext.Problem?
    @State private var photoSource: AIImageSource?
    @State private var pendingImage: AIImage?
    @State private var candidates: [String] = []
    @State private var result: QuestionVerification?
    @State private var details = ""
    @State private var showAssessment = false
    @State private var issue: String?
    @State private var running: Task<Void, Never>?
    @State private var activity = ""
    @State private var engine = IntegralCAS()

    init(context: IntegralQuestionContext) {
        self.context = context
        let initial = context.problems.count == 1 ? context.problems.first : nil
        _problem = State(initialValue: initial)
        _input = State(initialValue: .init(target: initial?.integrand ?? "", candidate: "",
                                           variable: initial?.variable ?? "x", interval: initial?.interval ?? "", mode: .integrand))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("核验基准") {
                    Text(context.title).font(.headline)
                    if context.problems.count > 1 {
                        Picker("小问", selection: $problem) {
                            Text("请选择").tag(IntegralQuestionContext.Problem?.none)
                            ForEach(context.problems, id: \.self) { item in
                                Text(item.integrand).tag(Optional(item))
                            }
                        }
                    }
                    Picker("对照方式", selection: $input.mode) {
                        ForEach(QuestionVerification.Basis.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    TextField(input.mode.title + "的 LaTeX", text: $input.target, axis: .vertical)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    if input.mode == .reference, !context.referenceCandidates.isEmpty {
                        Menu("从参考答案选择公式") {
                            ForEach(context.referenceCandidates, id: \.self) { formula in
                                Button(formula) { input.target = formula }
                            }
                        }
                    } else if input.mode == .reference {
                        Text("可以从课程答案复制末式。核验只对比这条参考式。").font(.caption).foregroundStyle(.secondary)
                    }
                    TextField("积分变量", text: $input.variable)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    TextField("区间，可留空", text: $input.interval).autocorrectionDisabled()
                }
                .disabled(running != nil)

                Section("你的答案") {
                    HStack {
                        Button("拍照", systemImage: "camera") { photoSource = .camera }
                        Spacer()
                        Button("选照片", systemImage: "photo") { photoSource = .library }
                    }
                    .buttonStyle(.borderless)
                    if candidates.count > 1 {
                        Picker("识别到的公式", selection: Binding(get: {
                            candidates.contains(input.candidate) ? input.candidate : ""
                        }, set: { input.candidate = $0 })) {
                            Text("请选择一行").tag("")
                            ForEach(candidates, id: \.self) { Text($0).tag($0) }
                        }
                    }
                    TextField("输入或修正 LaTeX", text: $input.candidate, axis: .vertical)
                        .font(.body.monospaced()).lineLimit(2...6)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    if !input.candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        IntegralMathContent(markdown: "$$\n" + IntegralQuestionContext.clean(input.candidate) + "\n$$")
                    }
                }
                .disabled(running != nil)

                Section {
                    if running != nil {
                        HStack {
                            ProgressView()
                            Text(activity).font(.callout)
                            Spacer()
                            Button("取消") { running?.cancel() }
                        }
                    } else {
                        Button("开始核验", systemImage: "checkmark.circle", action: verify)
                            .disabled(!request.isValid)
                        if issue != nil || result?.verdict == .indeterminate || result?.method == .ai {
                            Button("请 AI 复核", systemImage: "sparkles", action: reviewByAI)
                                .disabled(!request.isValid)
                        }
                    }
                    if let issue { Text(issue).font(.footnote).foregroundStyle(.secondary) }
                }

                if let result {
                    Section("核验结果") {
                        LabeledContent(result.title, value: result.method == .symbolic ? "符号计算" : "AI 参考")
                        IntegralMathContent(markdown: details)
                        if context.assessment != nil {
                            Button("附到作答自评", systemImage: "square.and.pencil") { showAssessment = true }
                                .disabled(running != nil)
                        }
                    }
                }
            }
            .navigationTitle("不定积分核验")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } } }
            .onChange(of: problem) {
                guard let problem else {
                    input.target = ""
                    input.interval = ""
                    return
                }
                input.mode = .integrand
                input.target = problem.integrand
                input.variable = problem.variable
                input.interval = problem.interval
            }
            .onChange(of: input.mode) { _, new in
                input.target = new == .integrand ? problem?.integrand ?? "" : ""
            }
            .onChange(of: input) {
                result = nil
                details = ""
                issue = nil
            }
            .sheet(item: $photoSource, onDismiss: {
                guard let image = pendingImage else { return }
                pendingImage = nil
                recognize(image)
            }) { source in
                AIPhotoFlow(source: source, purpose: .transcribe) { image in
                    pendingImage = image
                    photoSource = nil
                }
            }
            .sheet(isPresented: $showAssessment) {
                if let reference = context.assessment, let result {
                    QuestionAssessmentView(reference: reference, workspace: ai.assessments, verification: result)
                }
            }
            .onDisappear { running?.cancel() }
        }
    }

    private var request: IntegralVerificationInput {
        .init(target: IntegralQuestionContext.clean(input.target), candidate: IntegralQuestionContext.clean(input.candidate),
              variable: input.variable.trimmingCharacters(in: .whitespacesAndNewlines),
              interval: input.interval.trimmingCharacters(in: .whitespacesAndNewlines), mode: input.mode)
    }

    private func recognize(_ image: AIImage) {
        perform("正在识别公式…") {
            let result = try await IntegralVerificationAI.transcribe(image, workspace: ai)
            candidates = result
            input.candidate = result.count == 1 ? result[0] : ""
        }
    }

    private func verify() {
        let checked = request
        guard checked.isValid else { return }
        perform("正在进行符号计算…") {
            let data = try await engine.run(checked.wire)
            let outcome = try JSONDecoder().decode(IntegralSymbolicResult.self, from: data)
            details = outcome.summaryMarkdown
            result = .init(method: .symbolic, basis: outcome.mode, verdict: outcome.status, target: checked.target, formula: checked.candidate,
                           variable: checked.variable, checkedInterval: checked.interval, detail: outcome.assessmentMarkdown)
        }
    }

    private func reviewByAI() {
        let checked = request
        guard checked.isValid else { return }
        perform("等待 AI 复核…") {
            let outcome = try await IntegralVerificationAI.judge(checked, workspace: ai)
            details = outcome.explanation
            result = .init(method: .ai, basis: checked.mode, verdict: outcome.verdict, target: checked.target, formula: checked.candidate,
                           variable: checked.variable, checkedInterval: checked.interval, detail: outcome.explanation)
        }
    }

    private func perform(_ label: String, action: @escaping @MainActor () async throws -> Void) {
        guard running == nil else { return }
        issue = nil
        activity = label
        running = Task {
            defer { running = nil }
            do { try await action() }
            catch where Task.isCancelled { }
            catch {
                let error = error as NSError
                issue = error.userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription
            }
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
