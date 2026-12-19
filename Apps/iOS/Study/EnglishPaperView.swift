import SwiftUI
import LearningCore
import UniformTypeIdentifiers

struct EnglishPaperView: View {
    @ObservedObject var workspace: EnglishPaperWorkspace
    let attemptID: UUID
    let initialQuestionID: String?
    @EnvironmentObject private var ai: AIWorkspace
    @EnvironmentObject private var model: ReaderModel
    @EnvironmentObject private var toast: ToastCenter
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject private var tasks = AssistantBackgroundTasks.shared
    @StateObject private var listening = EnglishListeningController()
    @State private var selection = 0
    @State private var questionJump: UUID?
    @State private var browse = false
    @State private var showMaterial = true
    @State private var submission: Submission?
    @State private var issue: String?
    @State private var showExport = false
    @State private var fullScreenQuestion: EnglishPaper.Question?
    @State private var materialRequest: MaterialRequest?
    @State private var phraseHints: [String: String] = [:]
    @State private var translation: EnglishReadingTranslation.Material?
    @State private var courseRoot: URL?
    @State private var audioURLs: [String: URL] = [:]
    @State private var pendingClip: EnglishPaper.AudioClip?
    @State private var showAudioImporter = false
    @State private var confirmReset = false
    private enum ScrollAnchor { case question }
    private enum Submission: Equatable { case part(String), all, listening(String) }

    private struct ListeningContext {
        let part: EnglishPaper.Part
        let clips: [(section: EnglishPaper.Section, clip: EnglishPaper.AudioClip)]
        let items: [EnglishListeningItem]
        let missing: [EnglishPaper.AudioClip]

        var policy: EnglishPaper.Playback { clips.first?.section.playbackPolicy ?? EnglishPaper.Playback() }
    }

    private struct MaterialRequest: Identifiable {
        let id: String
    }

    var body: some View {
        Group {
            if let attempt = workspace.attempt(attemptID), attempt.paper.questions.indices.contains(selection) {
                let question = attempt.paper.questions[selection]
                let material = attempt.paper.material(for: question.section, blanks: filledBlanks(attempt, sectionID: question.section.id))
                let hasListening = hasListening(attempt, question: question)
                if sizeClass == .regular, material != nil || hasListening {
                    HStack(spacing: 0) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 18) {
                                if let material {
                                    materialContent(attempt, section: question.section, text: material)
                                }
                                if hasListening {
                                    listeningPanel(attempt, question: question)
                                }
                            }
                            .padding(24)
                        }
                        .id(question.section.materialID)
                        .frame(maxWidth: .infinity)
                        Divider()
                        questionScroll(attempt, question: question, material: nil, showsListening: false).frame(maxWidth: .infinity)
                    }
                } else {
                    questionScroll(attempt, question: question, material: material)
                }
            } else {
                ContentUnavailableView("找不到试卷", systemImage: "doc.text")
            }
        }
        .navigationTitle(workspace.attempt(attemptID)?.paper.title ?? "英语试卷")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("题号列表", systemImage: "list.number") { browse = true }
                    NavigationLink(value: EnglishPaperRoute.report(attemptID)) { Label("本次报告", systemImage: "chart.bar.xaxis") }
                    if let attempt = workspace.attempt(attemptID), attempt.paper.questions.indices.contains(selection) {
                        let question = attempt.paper.questions[selection]
                        if let material = attempt.paper.material(for: question.section, blanks: filledBlanks(attempt, sectionID: question.section.id)),
                           !material.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button("查看阅读材料", systemImage: "book") { materialRequest = .init(id: question.section.id) }
                        }
                        if (attempt.runMode != .exam || attempt.paper.contentMode == .practice), attempt.editable(question),
                           question.item.kind != .readingResponse, let part = attempt.paper.part(for: question) {
                            let target = Submission.part(part.id)
                            Button("核对本题或题组", systemImage: "checkmark.circle") { submit(target) }
                                .disabled(unanswered(attempt, target: target) > 0)
                        }
                    }
                    Button("导出试卷…", systemImage: "square.and.arrow.up") { showExport = true }
                    if let attempt = workspace.attempt(attemptID) {
                        Section("作答模式") {
                            Label("当前：\(attempt.runMode.title)", systemImage: modeIcon(attempt.runMode))
                            ForEach(EnglishAttempt.Mode.allCases, id: \.self) { mode in
                                if mode != attempt.runMode {
                                    Button("切换到\(mode.title)模式", systemImage: modeIcon(mode)) {
                                        perform { $0.setMode(mode) }
                                    }
                                }
                            }
                        }
                        Button("重置本卷作答", systemImage: "arrow.counterclockwise", role: .destructive) {
                            confirmReset = true
                        }
                    }
                } label: {
                    Label("试卷操作", systemImage: "ellipsis.circle").labelStyle(.iconOnly).appMenuIcon()
                }
            }
        }
        .sheet(isPresented: $showExport) { EnglishExportView(workspace: workspace, attemptID: attemptID) }
        .sheet(item: $fullScreenQuestion) { question in fullScreenEditor(question) }
        .sheet(item: $materialRequest) { request in
            if let attempt = workspace.attempt(attemptID),
               let section = attempt.paper.sections.first(where: { $0.id == request.id }),
               let material = attempt.paper.material(for: section, blanks: filledBlanks(attempt, sectionID: section.id)) {
                NavigationStack {
                    ScrollView {
                        materialContent(attempt, section: section, text: material)
                            .padding()
                    }
                    .navigationTitle(section.title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("完成") { materialRequest = nil }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $browse) { indexSheet }
        .fullScreenCover(item: $translation) { EnglishReadingTranslation(material: $0) }
        .fileImporter(isPresented: $showAudioImporter, allowedContentTypes: [.audio]) { result in
            guard let clip = pendingClip, let attempt = workspace.attempt(attemptID) else {
                pendingClip = nil
                return
            }
            defer { pendingClip = nil }
            switch result {
            case .success(let url):
                Task { @MainActor in
                    do {
                        _ = try await Task.detached(priority: .userInitiated) {
                            try EnglishAudioLibrary.shared.importAudio(from: url, paperID: attempt.paper.id, clipID: clip.id)
                        }.value
                        resolveAudio(workspace.attempt(attemptID) ?? attempt)
                        toast.show("音频已导入")
                    } catch { issue = error.localizedDescription }
                }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { issue = error.localizedDescription }
            }
        }
        .task(id: attemptID) { await readPhraseHints() }
        .confirmationDialog("交卷", isPresented: Binding(get: { submission != nil }, set: { if !$0 { submission = nil } }), presenting: submission) { target in
            Button("确认交卷") { submit(target) }
                .disabled(workspace.attempt(attemptID).map { $0.runMode == .exam && unanswered($0, target: target) > 0 } ?? true)
            Button("返回补答", role: .cancel) {}
        } message: { target in
            let practice = workspace.attempt(attemptID)?.runMode != .exam
            if case .listening = target {
                Text(practice ? "提交后仍可重新作答本部分，听力也可以再次播放。是否提交？"
                     : "结束后本部分听力将锁定，未作答的题目按空白计分。是否确认？")
            } else if let attempt = workspace.attempt(attemptID) {
                let count = unanswered(attempt, target: target)
                if practice {
                    Text(count > 0 ? "还有 \(count) 题未作答，练习模式仍可提交。提交后可在题目下重新作答本部分。" : "提交后仍可重新作答本部分。是否提交？")
                } else {
                    Text(count > 0 ? "还有 \(count) 题未作答。请返回补答。" : "提交后作答将锁定，是否确认？")
                }
            }
        }
        .confirmationDialog("重置本卷作答？", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("重置", role: .destructive) {
                listening.stop()
                do {
                    try workspace.reset(attemptID)
                    selection = 0
                    toast.show("已重置本卷作答")
                } catch { issue = error.localizedDescription }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会清除本卷的答案、批改、听力记录和作答照片，保留当前作答模式。")
        }
        .alert("英语作答", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(issue ?? "") }
        .onAppear {
            configureListeningCallbacks()
            if let attempt = workspace.attempt(attemptID) { resolveAudio(attempt) }
            if let attempt = workspace.attempt(attemptID),
               let target = initialQuestionID ?? attempt.selectedQuestionID,
               let first = attempt.paper.questions.firstIndex(where: { $0.id == target }),
               first != 0 || initialQuestionID != nil {
                selectQuestion(first)
            }
            startVisiblePart()
        }
        .onChange(of: selection) { _, _ in
            startVisiblePart()
            stopListeningIfNeeded()
        }
        .onDisappear { listening.stop() }
    }

    private func selectQuestion(_ index: Int) {
        selection = index
        questionJump = UUID()
    }

    private func filledBlanks(_ attempt: EnglishAttempt, sectionID: String) -> [String: String] {
        var filled: [String: String] = [:]
        for entry in attempt.paper.questions where entry.section.id == sectionID && entry.item.kind == .bankChoice {
            if let chosen = attempt.responses[entry.id], let label = attempt.displayChoiceTitle(chosen, for: entry) {
                filled[entry.id] = "(\(entry.number)) **\(label)**"
            }
        }
        return filled
    }

    private func questionScroll(_ attempt: EnglishAttempt, question: EnglishPaper.Question, material: String?,
                                showsListening: Bool = true) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let instructions = attempt.paper.instructions, selection == 0 {
                        EnglishMarkdown(text: instructions).font(.callout).foregroundStyle(.secondary)
                    }
                    if let part = attempt.paper.part(for: question), attempt.paper.contentMode == .exam, attempt.paper.submissionParts.count > 1 {
                        LabeledContent(part.title, value: part.minutes.map { "\($0) 分钟" } ?? "")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Text(question.section.title).font(.title2.bold())
                    if let instructions = question.section.instructions {
                        EnglishMarkdown(text: instructions).font(.callout).foregroundStyle(.secondary)
                    }
                    if showsListening, hasListening(attempt, question: question) {
                        listeningPanel(attempt, question: question)
                    }
                    if let material {
                        DisclosureGroup("阅读材料", isExpanded: $showMaterial) {
                            materialContent(attempt, section: question.section, text: material).padding(.top, 10)
                        }
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 14) {
                        LabeledContent("第 \(question.number) 题", value: question.item.kind.title + "（\(question.item.points) 分）")
                            .font(.subheadline.weight(.semibold))
                        EnglishMarkdown(text: prompt(question))
                    }
                    .padding(.top, 8)
                    .id(ScrollAnchor.question)

                    Group {
                        if attempt.editable(question) {
                            editor(attempt, question: question)
                            Toggle("这题是猜的", isOn: Binding(get: { workspace.attempt(attemptID)?.guesses.contains(question.id) == true },
                                                               set: { value in perform { try $0.markGuess(question.id, value) } }))
                                .font(.subheadline)
                        } else {
                            feedback(attempt, question: question)
                        }
                    }
                    .id(question.id)
                }
                .padding(20)
                .frame(maxWidth: 680)
            }
            .onChange(of: question.section.materialID) { _, _ in showMaterial = true }
            .onChange(of: questionJump, initial: true) { _, request in
                if request != nil { proxy.scrollTo(ScrollAnchor.question, anchor: .top) }
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { questionBar(attempt, question: question) }
        }
    }

    private func materialContent(_ attempt: EnglishAttempt, section: EnglishPaper.Section, text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if attempt.isComplete,
               let original = attempt.paper.material(for: section, blanks: Dictionary(uniqueKeysWithValues: section.items.compactMap { item in
                   guard let correct = item.correctChoiceID,
                         let choice = section.choices?.first(where: { $0.id == correct }) else { return nil }
                   return (item.id, choice.text ?? choice.label)
               })), !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("AI 翻译全文", systemImage: "character.bubble") {
                    translation = .init(title: section.title, source: original)
                }
                .buttonStyle(.bordered)
            }
            if let (illustration, alt) = attempt.paper.illustration(for: section), let picture = UIImage(data: illustration.data) {
                Image(uiImage: picture).resizable().scaledToFit().frame(maxHeight: 430).accessibilityLabel(alt)
            }
            EnglishMarkdown(text: text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func listeningPanel(_ attempt: EnglishAttempt, question: EnglishPaper.Question) -> some View {
        if let context = listeningContext(attempt, question: question) {
            let partSubmitted = attempt.parts[context.part.id]?.submittedAt != nil
            let active = listening.partID == context.part.id && listening.item != nil
            let locked = context.policy.playLimit == .once && context.clips.contains {
                EnglishListeningPolicy.isLocked($0.clip, in: $0.section, attempt: attempt)
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Label("听力", systemImage: "headphones").font(.headline)
                    Spacer(minLength: 8)
                    Text(([context.part.minutes.map { "\($0) 分钟" },
                           context.policy.playLimit == .once ? "仅播放一次" : "可重复播放"].compactMap { $0 })
                        .joined(separator: "，"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if active, let item = listening.item {
                    Text(item.clip.title).font(.subheadline.weight(.semibold))
                    if listening.queueCount > 1 {
                        Text("第 \(listening.index + 1) / \(listening.queueCount) 段")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if listening.duration > 0 {
                        ProgressView(value: min(listening.currentTime, listening.duration), total: listening.duration)
                        HStack {
                            Text(clock(listening.currentTime))
                            Spacer()
                            Text(clock(listening.duration))
                        }
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    listeningControls(context, attempt: attempt)
                } else if partSubmitted, attempt.runMode == .exam {
                    Label("本部分听力已结束", systemImage: "checkmark.circle")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else if !context.missing.isEmpty {
                    Text("有 \(context.missing.count) 段音频尚未绑定。").font(.subheadline)
                    ForEach(context.missing) { clip in
                        Button("导入「\(clip.title)」", systemImage: "waveform.badge.plus") {
                            pendingClip = clip
                            showAudioImporter = true
                        }
                        .buttonStyle(.bordered)
                    }
                } else if locked {
                    Label("本部分已开始播放，按当前规则不能重播。", systemImage: "lock")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text("共 \(context.items.count) 段，按顺序播放。")
                        .font(.caption).foregroundStyle(.secondary)
                    Button {
                        startListening(context, attempt: attempt)
                    } label: {
                        Label("开始播放听力", systemImage: "play.circle.fill")
                    }
                    .buttonStyle(CompactPrimaryButtonStyle())
                }
                if let transcript = question.section.transcript, !transcript.isEmpty {
                    if EnglishListeningPolicy.transcriptVisible(in: question.section, attempt: attempt, submitted: partSubmitted) {
                        DisclosureGroup("听力原文") {
                            EnglishMarkdown(text: transcript).padding(.top, 8)
                        }
                    } else if question.section.playbackPolicy.transcriptPolicy != .never {
                        Text("交卷后显示听力原文").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if attempt.runMode == .debug {
                    DisclosureGroup("调试信息") {
                        VStack(alignment: .leading, spacing: 6) {
                            debugRow("作答模式", attempt.runMode.title)
                            debugRow("试卷 ID", attempt.paper.id)
                            debugRow("版本", String(attempt.paper.revision))
                            debugRow("本部分", context.part.id)
                            debugRow("已交卷", partSubmitted ? "是" : "否")
                            debugRow("音频规则", context.policy.playLimit == .once ? "仅一次" : "可重复")
                            debugRow("已播放", attempt.audio?.started.sorted().joined(separator: "、") ?? "无")
                            debugRow("已播完", attempt.audio?.completed.sorted().joined(separator: "、") ?? "无")
                            ForEach(context.clips, id: \.clip.id) { entry in
                                debugRow(entry.clip.id, audioURLs[entry.clip.id]?.lastPathComponent ?? "未绑定")
                            }
                        }
                        .font(.caption.monospaced())
                        .padding(.top, 8)
                    }
                    .font(.caption)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: StudyAppearance.radiusNested))
        }
    }

    @ViewBuilder
    private func listeningControls(_ context: ListeningContext, attempt: EnglishAttempt) -> some View {
        HStack(spacing: 10) {
            switch listening.state {
            case .playing:
                if context.policy.allowsPause {
                    Button("暂停", systemImage: "pause.fill") { listening.pause() }
                        .buttonStyle(.bordered)
                }
                Button("停止", systemImage: "stop.fill") { listening.stop() }
                    .buttonStyle(.bordered)
            case .paused:
                Button("继续", systemImage: "play.fill") { listening.resume() }
                    .buttonStyle(CompactPrimaryButtonStyle())
                Button("停止", systemImage: "stop.fill") { listening.stop() }
                    .buttonStyle(.bordered)
            case .waiting:
                Text("下一段即将播放…").font(.subheadline).foregroundStyle(.secondary)
                Button("停止", systemImage: "stop.fill") { listening.stop() }
                    .buttonStyle(.bordered)
            case .finished:
                Label("本部分播放完毕", systemImage: "checkmark.circle.fill")
                    .font(.subheadline).foregroundStyle(.secondary)
                if context.policy.playLimit == .practice || attempt.runMode != .exam {
                    Button("重新播放", systemImage: "arrow.counterclockwise") {
                        startListening(context, attempt: attempt)
                    }
                    .buttonStyle(.bordered)
                }
            case .failed(let message):
                VStack(alignment: .leading, spacing: 8) {
                    Text(message).font(.caption).foregroundStyle(AppTheme.dangerText)
                    HStack {
                        if context.missing.isEmpty {
                            Button("重试", systemImage: "arrow.clockwise") {
                                startListening(context, attempt: attempt)
                            }
                            .buttonStyle(.bordered)
                        }
                        if let item = listening.item {
                            Button("替换音频", systemImage: "waveform.badge.plus") {
                                pendingClip = item.clip
                                showAudioImporter = true
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            case .idle:
                EmptyView()
            }
        }
    }

    private func listeningContext(_ attempt: EnglishAttempt, question: EnglishPaper.Question) -> ListeningContext? {
        guard let part = attempt.paper.part(for: question) else { return nil }
        let clips = attempt.paper.audioClips(for: part)
        guard !clips.isEmpty else { return nil }
        var items: [EnglishListeningItem] = []
        var missing: [EnglishPaper.AudioClip] = []
        for entry in clips {
            if let url = audioURLs[entry.clip.id] {
                items.append(EnglishListeningItem(sectionID: entry.section.id, sectionTitle: entry.section.title,
                                                  clip: entry.clip, url: url))
            } else {
                missing.append(entry.clip)
            }
        }
        return ListeningContext(part: part, clips: clips, items: items, missing: missing)
    }

    private func hasListening(_ attempt: EnglishAttempt, question: EnglishPaper.Question) -> Bool {
        if question.section.isListening { return true }
        guard let part = attempt.paper.part(for: question) else { return false }
        return !attempt.paper.audioClips(for: part).isEmpty
    }

    private func startListening(_ context: ListeningContext, attempt: EnglishAttempt) {
        guard context.missing.isEmpty, context.items.count == context.clips.count else { return }
        guard attempt.parts[context.part.id]?.submittedAt == nil || attempt.runMode != .exam else {
            issue = "本部分已经交卷。"
            return
        }
        if context.policy.playLimit == .once,
           context.clips.contains(where: { EnglishListeningPolicy.isLocked($0.clip, in: $0.section, attempt: attempt) }) {
            issue = "按当前规则，本部分听力只能播放一次。"
            return
        }
        listening.play(context.items, partID: context.part.id, allowPause: context.policy.allowsPause)
    }

    private func clock(_ value: Double) -> String {
        guard value.isFinite, value >= 0 else { return "0:00" }
        let total = Int(value.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func debugRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
    }

    private func modeIcon(_ mode: EnglishAttempt.Mode) -> String {
        switch mode {
        case .exam: "checkmark.seal"
        case .practice: "pencil.and.outline"
        case .debug: "ladybug"
        }
    }

    private func resolveAudio(_ attempt: EnglishAttempt) {
        var resolved: [String: URL] = [:]
        for entry in attempt.paper.audioClips {
            if let url = EnglishAudioLibrary.shared.resolve(entry.clip, paperID: attempt.paper.id, courseRoot: courseRoot) {
                resolved[entry.clip.id] = url
            }
        }
        audioURLs = resolved
    }

    private func loadAudio(_ attempt: EnglishAttempt) async {
        if let source = model.library.sources.first(where: { $0.learningKey == attempt.courseKey }),
           let snapshot = try? await model.agentSnapshot(courseID: source.id) {
            courseRoot = snapshot.course.root
        }
        resolveAudio(attempt)
    }

    private func configureListeningCallbacks() {
        listening.onStart = { item in
            perform { try $0.startAudio(item.clip.id) }
        }
        listening.onProgress = { item, position in
            perform { try $0.updateAudio(item.clip.id, position: position) }
        }
        listening.onFinish = { item in
            perform { try $0.completeAudio(item.clip.id) }
        }
    }

    private func stopListeningIfNeeded() {
        guard let attempt = workspace.attempt(attemptID),
              attempt.paper.questions.indices.contains(selection),
              let part = attempt.paper.part(for: attempt.paper.questions[selection]) else { return }
        if let playingPart = listening.partID, playingPart != part.id {
            listening.stop()
        }
    }

    @ViewBuilder
    private func editor(_ attempt: EnglishAttempt, question: EnglishPaper.Question) -> some View {
        let answer = response(question.id)
        if !question.choices.isEmpty {
            let used = question.item.kind == .bankChoice && question.section.reuseChoices == false ?
                Dictionary(uniqueKeysWithValues: attempt.paper.questions.filter { $0.section.id == question.section.id && $0.item.kind == .bankChoice && $0.id != question.id }.compactMap {
                    entry in attempt.responses[entry.id].map { ($0, entry.number) }
                }) : [:]
            let choices = attempt.displayChoices(for: question)
            if question.item.kind == .bankChoice, choices.count > 6 {
                compactChoices(choices, used: used, answer: answer, lettersOnly: false)
            } else if question.item.kind == .singleChoice, choices.count >= 10, question.section.materialID != nil {
                compactChoices(choices, used: used, answer: answer, lettersOnly: true)
            } else {
                VStack(spacing: 8) {
                    ForEach(choices) { choice in
                        Button {
                            answer.wrappedValue = choice.id == answer.wrappedValue ? "" : choice.id
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: choice.id == answer.wrappedValue ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(.tint)
                                Text(choice.label).fontWeight(.semibold)
                                if let text = choice.text { EnglishMarkdown(text: text) }
                                Spacer(minLength: 0)
                                if let number = used[choice.id] { Text("第 \(number) 题").font(.caption) }
                            }
                            .foregroundStyle(.primary)
                            .padding(12)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .background(choice.id == answer.wrappedValue ? AppTheme.accentSurface : AppTheme.surface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(choice.id == answer.wrappedValue ? [.isSelected] : [])
                        .disabled(used[choice.id] != nil)
                    }
                }
            }
        } else if question.item.kind.extended {
            VStack(alignment: .leading, spacing: 8) {
                TextEditor(text: answer)
                    .frame(minHeight: 160)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .studyInputSurface()
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityLabel("英文作答")
                HStack(spacing: 8) {
                    let count = EnglishWordCount.count(answer.wrappedValue)
                    if let min = question.item.minWords, let max = question.item.maxWords {
                        Text("\(count) 词（要求 \(min)–\(max) 词）")
                    } else {
                        Text("\(count) 词")
                    }
                    Spacer(minLength: 8)
                    Button("全屏作答", systemImage: "arrow.up.left.and.arrow.down.right") {
                        fullScreenQuestion = question
                    }
                    .font(.subheadline)
                    .buttonStyle(.bordered)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            EnglishWritingPhotos(workspace: workspace, attemptID: attemptID, questionID: question.id, answer: answer)
        } else {
            TextField("填写完整答案", text: answer)
                .textFieldStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .studyInputSurface()
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }

    @ViewBuilder
    private func compactChoices(_ choices: [EnglishPaper.Choice], used: [String: Int],
                                answer: Binding<String>, lettersOnly: Bool) -> some View {
        let columns = dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible(), spacing: 8)]
            : [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(choices) { choice in
                let selected = choice.id == answer.wrappedValue
                let unavailable = used[choice.id] != nil
                Button {
                    answer.wrappedValue = selected ? "" : choice.id
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(choice.label)
                            .font(.subheadline.weight(.semibold).monospaced())
                            .frame(width: 20, alignment: .leading)
                        if !lettersOnly, let text = choice.text {
                            Text(text)
                                .font(.subheadline)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        if unavailable {
                            Image(systemName: "checkmark").font(.caption2.weight(.semibold))
                        } else if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.accentText)
                        }
                    }
                    .foregroundStyle(unavailable ? Color.secondary : Color.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                    .background(fillColor(selected: selected, unavailable: unavailable), in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard))
                    .overlay {
                        RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard)
                            .strokeBorder(selected ? AppTheme.accentText.opacity(0.7) : Color.primary.opacity(0.08), lineWidth: selected ? 1.5 : 1)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard))
                }
                .buttonStyle(.plain)
                .accessibilityLabel([choice.label, choice.text].compactMap { $0 }.joined(separator: ". "))
                .accessibilityAddTraits(selected ? [.isSelected] : [])
                .disabled(unavailable)
            }
        }
    }

    private func fillColor(selected: Bool, unavailable: Bool) -> Color {
        if unavailable { return Color.primary.opacity(0.03) }
        return selected ? AppTheme.accentSurface : Color.primary.opacity(0.035)
    }

    @ViewBuilder
    private func fullScreenEditor(_ question: EnglishPaper.Question) -> some View {
        let answer = response(question.id)
        let count = EnglishWordCount.count(answer.wrappedValue)
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView {
                    EnglishMarkdown(text: prompt(question))
                        .font(.body)
                }
                .frame(maxHeight: 110)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous))
                TextEditor(text: answer)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .studyInputSurface()
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityLabel("英文作答")
                HStack {
                    if let min = question.item.minWords, let max = question.item.maxWords {
                        Text("\(count) 词（要求 \(min)–\(max) 词）")
                    } else {
                        Text("\(count) 词")
                    }
                    Spacer()
                    Text("内容会自动保存").foregroundStyle(.tertiary)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding()
            .navigationTitle("第 \(question.number) 题（\(question.item.kind.title)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { fullScreenQuestion = nil }
                }
            }
        }
    }

    @ViewBuilder
    private func feedback(_ attempt: EnglishAttempt, question: EnglishPaper.Question) -> some View {
        if (attempt.runMode != .exam || attempt.paper.contentMode == .practice),
           let part = attempt.paper.part(for: question),
           attempt.parts[part.id]?.submittedAt != nil {
            Button("重新作答本部分", systemImage: "arrow.counterclockwise") {
                listening.stop()
                do { try workspace.reopen(part.id, in: attemptID) }
                catch { issue = error.localizedDescription }
            }
            .buttonStyle(.bordered)
            .font(.subheadline)
        }
        let answer = attempt.responses[question.id] ?? ""
        let result = attempt.results.first(where: { $0.questionID == question.id })
        LabeledContent("你的作答", value: answer.isEmpty ? "未答" : attempt.displayChoiceTitle(answer, for: question) ?? answer)
        if question.item.kind.extended, !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let isReading = question.item.kind == .readingResponse
            let readingQuestions = isReading ? attempt.paper.questions.filter {
                $0.item.kind == .readingResponse && $0.section.materialID == question.section.materialID
            } : []
            let taskIndex = (readingQuestions.first?.number ?? question.number) - 1
            let waitingForGroup = readingQuestions.contains { attempt.editable($0) }
            let task = tasks.activities.first {
                $0.destination.kind == .englishReview && $0.destination.id == attemptID && $0.destination.selection == taskIndex
            }
            if task?.state.isActive == true {
                ProgressView(isReading ? "正在批改这篇阅读的作答" : "正在批改")
            }
            if let grade = attempt.grades[question.id]?.last {
                Label("AI 练习批改 \(grade.points) / \(question.item.points) 分", systemImage: "sparkles").font(.headline)
                Text("评分依据与改法").font(.caption).foregroundStyle(.secondary)
                ForEach(grade.dimensions, id: \.id) { rating in
                    let label = question.item.rubric?.first(where: { $0.id == rating.id })?.label ?? rating.id
                    VStack(alignment: .leading, spacing: 5) {
                        Text("\(label)：\(rating.score) 分").font(.subheadline.bold())
                        if let quote = rating.quote { Text("“" + quote + "”").italic().textSelection(.enabled) }
                        EnglishMarkdown(text: rating.feedback)
                    }
                }
                Label("下一步练习", systemImage: "arrow.right.circle")
                    .font(.caption).foregroundStyle(.secondary)
                EnglishMarkdown(text: grade.nextStep).font(.callout)
            }
            if let issue = task?.issue { Text(issue).font(.caption).foregroundStyle(.secondary) }
            if let task, task.state == .waitingForNetwork {
                Button("继续批改", systemImage: "arrow.clockwise") { tasks.resume(task.destination) }
                    .buttonStyle(.bordered)
                    .disabled(!tasks.canResume(task.destination))
            } else if waitingForGroup {
                Text("提交这篇阅读的全部作答后批改。").font(.footnote).foregroundStyle(.secondary)
            } else if task?.state.isActive != true {
                Button(isReading ? "批改这篇阅读" : (attempt.grades[question.id] == nil ? "AI 批改" : "重新批改"), systemImage: "sparkles") {
                    workspace.grade(question, in: attemptID, ai: ai)
                }.buttonStyle(.bordered)
            }
        } else if let result, let earned = result.earned {
            let correct = result.status == .correct
            Label("\(earned) / \(result.possible) 分", systemImage: correct ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(correct ? AppTheme.accentText : .secondary)
        }
        if let reference = question.item.correctChoiceID.flatMap({ attempt.displayChoiceTitle($0, for: question) }) ?? question.reference {
            Text(question.item.kind.extended ? "参考示例" : "正确答案").font(.headline)
            EnglishMarkdown(text: reference)
        }
        if let explanation = question.item.explanation { EnglishMarkdown(text: explanation) }
    }

    private func questionBar(_ attempt: EnglishAttempt, question: EnglishPaper.Question) -> some View {
        HStack(spacing: 4) {
            Button { selectQuestion(selection - 1) } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.medium))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(selection == 0 ? Color.secondary.opacity(0.4) : Color.primary)
            .disabled(selection == 0)
            .accessibilityLabel("上一题")
            Button { browse = true } label: {
                Text("\(question.number) / \(attempt.paper.questions.count)")
                    .font(.subheadline.monospacedDigit().weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(minWidth: 56, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .accessibilityLabel("第 \(question.number) 题，共 \(attempt.paper.questions.count) 题，打开答题卡")
            Button { selectQuestion(selection + 1) } label: {
                Image(systemName: "chevron.right")
                    .font(.body.weight(.medium))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(selection + 1 >= attempt.paper.questions.count ? Color.secondary.opacity(0.4) : Color.primary)
            .disabled(selection + 1 >= attempt.paper.questions.count)
            .accessibilityLabel("下一题")
            Spacer(minLength: 4)
            if !attempt.isComplete {
                let remaining = attempt.unansweredQuestions
                if let next = remaining.first {
                    Button { selectQuestion(next.number - 1) } label: {
                        Text("未答 \(remaining.count)")
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary)
                    .accessibilityLabel("还有 \(remaining.count) 题未答，跳到第 \(next.number) 题")
                }
                if let part = attempt.paper.part(for: question), !attempt.paper.audioClips(for: part).isEmpty,
                   attempt.parts[part.id]?.submittedAt == nil {
                    Button { submission = .listening(part.id) } label: {
                        Text(attempt.runMode == .exam ? "结束听力" : "交本部分").lineLimit(1).minimumScaleFactor(0.85)
                    }
                    .buttonStyle(CompactPrimaryButtonStyle())
                } else {
                    Button { submission = .all } label: {
                        Text("提交全部").lineLimit(1).minimumScaleFactor(0.85)
                    }
                    .buttonStyle(CompactPrimaryButtonStyle())
                    .disabled(!remaining.isEmpty && attempt.runMode == .exam)
                }
            } else {
                NavigationLink(value: EnglishPaperRoute.report(attemptID)) {
                    Text("报告").lineLimit(1)
                }
                .buttonStyle(.bordered)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.regularMaterial)
    }

    private var indexSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let attempt = workspace.attempt(attemptID) {
                        let total = attempt.paper.questions.count
                        let answered = attempt.paper.questions.filter { attempt.responses[$0.id] != nil }.count
                        HStack {
                            Text("已答 \(answered) / \(total)")
                            Spacer()
                            Text("剩 \(total - answered) 题")
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        ForEach(attempt.paper.documentParts) { part in
                            let questions = attempt.paper.questions.filter { part.sectionIDs.contains($0.section.id) }
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text(part.title).font(.headline)
                                    Spacer()
                                    Text("\(questions.filter { attempt.responses[$0.id] != nil }.count)/\(questions.count)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
                                    ForEach(questions) { question in
                                        indexCell(attempt, question: question)
                                    }
                                }
                            }
                        }
                        HStack(spacing: 14) {
                            indexLegend("已答", style: .answered)
                            indexLegend("猜的", style: .guessed)
                            indexLegend("未答", style: .unanswered)
                            indexLegend("当前", style: .current)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .navigationTitle("答题卡")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { browse = false } }
                if let next = workspace.attempt(attemptID)?.unansweredQuestions.first {
                    ToolbarItem(placement: .primaryAction) {
                        Button("下一未答") {
                            selectQuestion(next.number - 1)
                            browse = false
                        }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled()
    }

    private func indexCell(_ attempt: EnglishAttempt, question: EnglishPaper.Question) -> some View {
        let answered = attempt.responses[question.id] != nil
        let guess = attempt.guesses.contains(question.id)
        let current = attempt.paper.questions.indices.contains(selection) && attempt.paper.questions[selection].id == question.id
        let fill = guess ? AppTheme.warningSurface : answered ? AppTheme.accentSurface : Color.primary.opacity(0.035)
        let border: Color = current ? AppTheme.accentText : guess ? AppTheme.warningText : answered ? Color.clear : Color.primary.opacity(0.12)
        return Button {
            selectQuestion(question.number - 1)
            browse = false
        } label: {
            HStack(spacing: 2) {
                Text("\(question.number)")
                    .font(.subheadline.monospacedDigit().weight(current ? .bold : .regular))
                if guess {
                    Text("猜").font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(AppTheme.warningText)
                }
            }
            .foregroundStyle(answered || guess ? Color.primary : Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 42)
            .background(fill, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusControl))
            .overlay(RoundedRectangle(cornerRadius: StudyAppearance.radiusControl).strokeBorder(border, lineWidth: current ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("第 \(question.number) 题，\(guess ? "猜的" : answered ? "已答" : "未答")\(current ? "，当前" : "")")
    }

    private enum IndexLegendStyle { case answered, guessed, unanswered, current }

    private func indexLegend(_ title: String, style: IndexLegendStyle) -> some View {
        HStack(spacing: 5) {
            let fill: Color = style == .guessed ? AppTheme.warningSurface : style == .answered || style == .current ? AppTheme.accentSurface : Color.primary.opacity(0.035)
            let border: Color = style == .current ? AppTheme.accentText : style == .guessed ? AppTheme.warningText : style == .unanswered ? Color.primary.opacity(0.12) : .clear
            RoundedRectangle(cornerRadius: 3)
                .fill(fill)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(border, lineWidth: style == .current ? 1.5 : 1))
                .frame(width: 14, height: 14)
            Text(title)
        }
    }

    private func response(_ questionID: String) -> Binding<String> {
        Binding(get: { workspace.attempt(attemptID)?.responses[questionID] ?? "" },
                set: { value in perform { try $0.answer(value, to: questionID) } })
    }

    private func perform(_ edit: (inout EnglishAttempt) throws -> Void) {
        do { try workspace.update(attemptID, edit) }
        catch { issue = error.localizedDescription }
    }

    private func startVisiblePart() {
        if let attempt = workspace.attempt(attemptID), attempt.paper.questions.indices.contains(selection) {
            let question = attempt.paper.questions[selection]
            perform { try $0.visit(question.id) }
        }
    }

    private func prompt(_ question: EnglishPaper.Question) -> String {
        let original = EnglishPaperPrint.displayPrompt(question)
        guard question.item.kind == .textEntry, let hint = phraseHints[question.id],
              let blank = original.range(of: #"_{3,}"#, options: .regularExpression) else { return original }
        var result = original
        result.insert(contentsOf: " (" + hint + ")", at: blank.upperBound)
        return result
    }

    private func readPhraseHints() async {
        guard let attempt = workspace.attempt(attemptID) else { return }
        resolveAudio(attempt)
        guard let course = model.library.sources.first(where: { $0.learningKey == attempt.courseKey }) else { return }
        do {
            let snapshot = try await model.agentSnapshot(courseID: course.id)
            courseRoot = snapshot.course.root
            resolveAudio(attempt)
            let paper = attempt.paper
            let hints = try await BackgroundWork.run {
                try EnglishQuizReview.catalog(in: snapshot.course).values.lazy
                    .map { $0.phraseHints(for: paper) }.first(where: { !$0.isEmpty }) ?? [:]
            }
            try Task.checkCancellation()
            phraseHints = hints
        } catch is CancellationError {
        } catch {
            return
        }
    }

    private func unanswered(_ attempt: EnglishAttempt, target: Submission) -> Int {
        if case .listening = target { return 0 }
        let questions = attempt.unansweredQuestions
        if case .part(let id) = target {
            return questions.filter { attempt.paper.part(for: $0)?.id == id }.count
        }
        return questions.count
    }

    private func submit(_ target: Submission) {
        do {
            var submitted = Set<String>()
            try workspace.update(attemptID) { attempt in
                switch target {
                case .all:
                    submitted = Set(try attempt.submitAll())
                case .part(let id):
                    submitted = Set(attempt.paper.questions.filter {
                        attempt.editable($0) && attempt.paper.part(for: $0)?.id == id
                    }.map(\.id))
                    try attempt.submit(id)
                case .listening(let id):
                    submitted = Set(attempt.paper.questions.filter {
                        attempt.editable($0) && attempt.paper.part(for: $0)?.id == id
                    }.map(\.id))
                    try attempt.submit(id)
                }
            }
            listening.stop()
            try workspace.gradeSubmitted(submitted, in: attemptID, ai: ai)
        } catch { issue = error.localizedDescription }
    }

}
