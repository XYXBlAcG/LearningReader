import SwiftUI
import PracticeCore
import AICore

private struct ChoiceReviewQueue: Identifiable {
    let id = UUID()
    let itemIDs: [UUID]
}

struct ChoiceMistakesView: View {
    let courseTitles: [String: String]
    let onBatch: ([PracticeItem]) -> Void
    let onSource: (StudySource) -> Void
    @EnvironmentObject private var practice: PracticeWorkspace
    @State private var course: String
    @State private var chapter = ""
    @State private var selected: Set<UUID> = []
    @State private var includeCorrected = false
    @State private var query = ""
    @State private var batchSize = 3
    @State private var reviewQueue: ChoiceReviewQueue?
    @State private var pendingReviewBatch: [PracticeItem]?

    init(courseTitles: [String: String], initialCourse: String, onBatch: @escaping ([PracticeItem]) -> Void,
         onSource: @escaping (StudySource) -> Void) {
        self.courseTitles = courseTitles
        self.onBatch = onBatch
        self.onSource = onSource
        _course = State(initialValue: initialCourse)
    }

    private var mistakes: [PracticeItem] {
        practice.items.filter { $0.choice != nil && $0.mistake && !$0.isRemoved }
    }

    private var scoped: [PracticeItem] {
        mistakes.filter { course.isEmpty || $0.source?.courseID == course }
    }

    private var visible: [PracticeItem] {
        scoped.filter { item in
            (includeCorrected || item.choice?.latest?.correct != true)
            && (chapter.isEmpty || item.source?.path == chapter)
            && (query.isEmpty || (item.question + item.title + sourceTitle(item)).localizedCaseInsensitiveContains(query))
        }.sorted { lhs, rhs in
            let left = lhs.choice?.lastDiscussedAt ?? 0
            let right = rhs.choice?.lastDiscussedAt ?? 0
            if left != right { return left < right }
            return (lhs.choice?.latest?.at ?? 0) > (rhs.choice?.latest?.at ?? 0)
        }
    }

    private var batch: [PracticeItem] {
        selected.isEmpty ? Array(visible.prefix(batchSize)) : visible.filter { selected.contains($0.id) }
    }

    private var reviewItems: [PracticeItem] {
        let chosen = visible.filter { selected.contains($0.id) }
        let rest = visible.filter { !selected.contains($0.id) }
        return Array((chosen + rest).prefix(10))
    }

    var body: some View {
        List {
            Section {
                Picker("课程", selection: $course) {
                    Text("全部课程").tag("")
                    ForEach(Array(Set(mistakes.compactMap { $0.source?.courseID }.filter { !$0.isEmpty })).sorted(), id: \.self) { id in
                        Text(courseTitles[id] ?? id).tag(id)
                    }
                }
                Picker("练习", selection: $chapter) {
                    Text("全部练习").tag("")
                    ForEach(Array(Set(scoped.compactMap { $0.source?.kind == "exercise" ? $0.source?.path : nil })).sorted(), id: \.self) { path in
                        Text((path as NSString).lastPathComponent).tag(path)
                    }
                }
                Toggle("显示已纠正", isOn: $includeCorrected)
            }
            Section {
                if visible.isEmpty {
                    ContentUnavailableView("当前没有选择题错题", systemImage: "checkmark.circle")
                }
                ForEach(visible) { item in
                    HStack(alignment: .top, spacing: 12) {
                        Button {
                            if selected.contains(item.id) { selected.remove(item.id) }
                            else if selected.count < 10 { selected.insert(item.id) }
                        } label: {
                            Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title3).frame(width: 32, height: 38)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(selected.contains(item.id) ? "取消选择" : "选入本批")
                        NavigationLink {
                            detail(item)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                FormulaSummary(source: item.question.components(separatedBy: "\n\n").first ?? item.title)
                                    .lineLimit(2)
                                Text(sourceTitle(item)).foregroundStyle(.secondary)
                                if let record = item.choice {
                                    if record.attempts.isEmpty {
                                        Text("自测错题，尚未作答")
                                            .foregroundStyle(.secondary)
                                    } else {
                                        Text("答错 \(record.attempts.filter { !$0.correct }.count) 次"
                                             + (record.latest?.correct == true ? "，已纠正" : "")
                                             + (record.lastDiscussedAt == nil ? "" : "，已发给 AI")
                                             + (record.latest?.errorTag.map { "，错因：\($0)" } ?? ""))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .font(.subheadline)
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "搜索题干或练习")
        .navigationTitle("选择题错题")
        .onChange(of: course) { _, _ in chapter = ""; selected = [] }
        .onChange(of: chapter) { _, _ in selected = [] }
        .onChange(of: includeCorrected) { _, _ in selected = [] }
        .onChange(of: query) { _, _ in selected = [] }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 10) {
                Menu {
                    Picker("每批题量", selection: $batchSize) {
                        ForEach([3, 5, 10], id: \.self) { size in Text("\(size) 道").tag(size) }
                    }
                } label: { Label("每批 \(batchSize) 道", systemImage: "slider.horizontal.3") }
                    .buttonStyle(.glass)
                Spacer(minLength: 4)
                Button("开始复习") { startReview() }
                    .buttonStyle(CompactPrimaryButtonStyle())
                    .disabled(reviewItems.isEmpty)
                Button("问 AI \(batch.count) 道") { onBatch(batchPayload(batch)) }
                    .buttonStyle(ChoiceBarButtonStyle())
                    .disabled(batch.isEmpty)
            }
            .frame(maxWidth: 680)
            .padding(.horizontal, 20).padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(AppTheme.pageBackground)
        }
        .fullScreenCover(item: $reviewQueue, onDismiss: {
            if let items = pendingReviewBatch {
                pendingReviewBatch = nil
                onBatch(batchPayload(items))
            }
        }) { queue in
            ChoiceReviewView(itemIDs: queue.itemIDs, onBatchRequest: { items in
                pendingReviewBatch = items
                reviewQueue = nil
            })
        }
    }

    private func startReview() {
        let items = reviewItems
        guard !items.isEmpty else { return }
        reviewQueue = ChoiceReviewQueue(itemIDs: items.map(\.id))
    }

    /// 供现有 AI 复盘入口展示：把结构化选项 id 转成 A/B 标签；未作答的捕获错题附一条仅用于提示的占位错误记录。
    private func batchPayload(_ items: [PracticeItem]) -> [PracticeItem] {
        items.map { item in
            guard let choice = item.choice else { return item }
            let content = ChoiceReviewContent.resolve(item)
            var copy = item
            var history = choice
            history.correct = content.displayTokens(for: choice.correct)
            var attempts = choice.attempts.map { attempt in
                ChoicePracticeAttempt(selected: content.displayTokens(for: attempt.selected),
                                      correct: attempt.correct, at: attempt.at, errorTag: attempt.errorTag)
            }
            if !attempts.contains(where: { !$0.correct }) {
                attempts.append(ChoicePracticeAttempt(selected: ["未作答（自测错题捕获）"], correct: false,
                                                      at: Date().timeIntervalSince1970 * 1000))
            }
            history.attempts = attempts
            copy.choice = history
            return copy
        }
    }

    private func sourceTitle(_ item: PracticeItem) -> String {
        guard let source = item.source else { return "本地练习" }
        let courseName = courseTitles[source.courseID]
        if source.kind == "aiChoice" { return [courseName, "问 AI"].compactMap { $0 }.joined(separator: "：") }
        return [courseName, (source.path as NSString).lastPathComponent].compactMap { $0 }.joined(separator: "：")
    }

    private func detail(_ item: PracticeItem) -> some View {
        let content = ChoiceReviewContent.resolve(item)
        return List {
            Section {
                MarkdownContentView(markdown: item.question + "\n\n" + item.answer, onHeight: nil)
                    .frame(minHeight: 360)
            }
            if let record = item.choice {
                Section("作答记录") {
                    if let comparison = record.comparison {
                        Text(comparison.text)
                            .font(.caption)
                            .foregroundStyle(comparison.improved == true ? AppTheme.accentText : comparison.improved == false ? AppTheme.dangerText : Color.secondary)
                    }
                    if record.attempts.isEmpty {
                        Text("这道错题来自自测捕获，尚未在选择题复习中作答。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(record.attempts.enumerated().reversed()), id: \.offset) { index, attempt in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline) {
                                Label("第 \(index + 1) 次：\(attempt.selected.isEmpty ? "未记录选项" : content.displayLabels(for: attempt.selected))", systemImage: attempt.correct ? "checkmark.circle" : "xmark.circle")
                                Spacer(minLength: 8)
                                Text(attempt.date, format: .dateTime.month().day().hour().minute())
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let tag = attempt.errorTag, !tag.isEmpty {
                                Text("错因：\(tag)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 2)
                            }
                        }
                    }
                }
            }
            if let source = item.source, source.kind == "exercise" {
                Button("打开原题", systemImage: "arrow.up.right") { onSource(source) }
            }
        }
        .navigationTitle(item.title)
    }
}

private struct ChoiceReviewView: View {
    let itemIDs: [UUID]
    let onBatchRequest: ([PracticeItem]) -> Void
    @EnvironmentObject private var practice: PracticeWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var selected: Set<String> = []
    @State private var submitted: ChoicePracticeAttempt?
    @State private var comparison: ChoicePracticeComparison?
    @State private var errorTag: String?
    @State private var answeredCount = 0
    @State private var correctCount = 0
    @State private var wrongIDs: [UUID] = []

    init(itemIDs: [UUID], onBatchRequest: @escaping ([PracticeItem]) -> Void) {
        self.itemIDs = itemIDs
        self.onBatchRequest = onBatchRequest
    }

    private var finished: Bool { index >= itemIDs.count }

    private var currentItem: PracticeItem? {
        guard itemIDs.indices.contains(index) else { return nil }
        return practice.items.first { $0.id == itemIDs[index] }
    }

    private var readOnlyCount: Int { max(0, itemIDs.count - answeredCount) }

    private var accuracy: Int {
        guard answeredCount > 0 else { return 0 }
        return Int((Double(correctCount) / Double(answeredCount) * 100).rounded())
    }

    private var wrongItems: [PracticeItem] {
        wrongIDs.compactMap { id in practice.items.first { $0.id == id } }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppTheme.pageBackground.ignoresSafeArea()
                if finished {
                    summaryPage
                } else if let item = currentItem {
                    questionPage(item)
                } else {
                    missingPage
                }
            }
            .navigationTitle("选择题复习")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(finished ? "完成" : "退出") { dismiss() }
                        .foregroundStyle(AppTheme.accentText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
        }
    }

    private func questionPage(_ item: PracticeItem) -> some View {
        let content = ChoiceReviewContent.resolve(item)
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    progressHeader(item)
                    ChoiceReviewMarkdown(markdown: content.stem.isEmpty ? item.title : content.stem)
                    if content.hasOptions {
                        optionsSection(item, content: content)
                    } else {
                        Text("此题缺少结构化选项，可只读查看题干与解析。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let submitted {
                        feedbackSection(item, content: content, attempt: submitted)
                    } else if !content.hasOptions {
                        explanationSection(content)
                    }
                }
                .frame(maxWidth: 680)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
            }
            footerBar(item, content: content)
        }
    }

    private func progressHeader(_ item: PracticeItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("第 \(min(index + 1, itemIDs.count)) / \(itemIDs.count) 题")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(item.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            ProgressView(value: Double(min(index + 1, itemIDs.count)), total: Double(max(itemIDs.count, 1)))
                .tint(AppTheme.accentText)
        }
    }

    private func optionsSection(_ item: PracticeItem, content: ChoiceReviewContent) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if content.isMultiple {
                Text("多选题，选出所有正确选项")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(content.options.enumerated()), id: \.offset) { position, option in
                optionRow(option, position: position, item: item, content: content)
            }
        }
    }

    @ViewBuilder
    private func optionRow(_ option: ChoiceOption, position: Int, item: PracticeItem, content: ChoiceReviewContent) -> some View {
        let locked = submitted != nil
        let chosen = submitted?.selected.contains(option.id) ?? selected.contains(option.id)
        let label = content.displayLabel(for: option, position: position)
        let visual = optionVisual(optionID: option.id, content: content)
        let row = HStack(alignment: .top, spacing: 10) {
            Text(label)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(visual.tint)
                .frame(width: 28, height: 28)
                .background(visual.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            FormulaSummary(source: option.text)
                .font(.body)
                .foregroundStyle(visual.tint)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            if let icon = visual.icon {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(visual.tint)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(visual.fill, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous)
                .strokeBorder(visual.border, lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous))

        VStack(alignment: .leading, spacing: 0) {
            if locked {
                row.accessibilityElement(children: .combine)
            } else {
                Button {
                    toggleSelection(option.id, content: content)
                } label: {
                    row
                }
                .buttonStyle(.plain)
                .accessibilityLabel("选项 \(label)，\(option.text)")
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
            if locked, let feedback = option.feedback?.trimmingCharacters(in: .whitespacesAndNewlines), !feedback.isEmpty {
                FormulaSummary(source: feedback)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 50)
                    .padding(.top, 6)
            }
        }
    }

    private struct OptionVisual {
        let tint: Color
        let fill: Color
        let border: Color
        let icon: String?
    }

    private func optionVisual(optionID: String, content: ChoiceReviewContent) -> OptionVisual {
        let locked = submitted != nil
        let chosen = submitted?.selected.contains(optionID) ?? selected.contains(optionID)
        let expected = content.correct.contains(optionID)
        if locked {
            if expected {
                return OptionVisual(tint: AppTheme.accentText, fill: AppTheme.accentSurface,
                                    border: AppTheme.accentText.opacity(0.45), icon: "checkmark.circle.fill")
            }
            if chosen {
                return OptionVisual(tint: AppTheme.dangerText, fill: AppTheme.dangerSurface,
                                    border: AppTheme.dangerText.opacity(0.45), icon: "xmark.circle.fill")
            }
            return OptionVisual(tint: Color.secondary, fill: Color.primary.opacity(0.03),
                                border: StudyAppearance.separator, icon: nil)
        }
        if chosen {
            return OptionVisual(tint: AppTheme.accentText, fill: AppTheme.accentSurface,
                                border: AppTheme.accentText.opacity(0.55), icon: nil)
        }
        return OptionVisual(tint: Color.primary, fill: AppTheme.surface,
                            border: StudyAppearance.separator, icon: nil)
    }

    private func feedbackSection(_ item: PracticeItem, content: ChoiceReviewContent, attempt: ChoicePracticeAttempt) -> some View {
        let correct = attempt.correct
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(correct ? AppTheme.accentText : AppTheme.dangerText)
                Text(correct ? "回答正确" : "回答错误")
                    .font(.headline)
                    .foregroundStyle(correct ? AppTheme.accentText : AppTheme.dangerText)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("你的选择：\(content.displayLabels(for: attempt.selected))")
                Text("正确选项：\(content.displayLabels(for: content.correct))")
            }
            .font(.subheadline)
            if let comparison {
                Text(comparison.text)
                    .font(.caption)
                    .foregroundStyle(comparison.improved == true ? AppTheme.accentText : comparison.improved == false ? AppTheme.dangerText : Color.secondary)
            }
            if let explanation = content.explanation, !explanation.isEmpty {
                Divider()
                Text("解析")
                    .font(.subheadline.weight(.semibold))
                ChoiceReviewMarkdown(markdown: explanation)
            }
            if !correct {
                errorTagSection(item)
            }
            if let issue = practice.issue, !issue.isEmpty {
                Text("保存失败：\(issue)")
                    .font(.caption)
                    .foregroundStyle(AppTheme.dangerText)
            }
        }
        .reviewPaperSurface(padding: 16)
    }

    private func errorTagSection(_ item: PracticeItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("错因（选填）")
                .font(.caption)
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(ChoiceErrorTag.common, id: \.self) { tag in
                    Button {
                        toggleErrorTag(tag, item: item)
                    } label: {
                        Text(tag)
                            .font(.footnote.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundStyle(errorTag == tag ? AppTheme.accentText : Color.secondary)
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(errorTag == tag ? AppTheme.accentSurface : Color.primary.opacity(0.04), in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(errorTag == tag ? AppTheme.accentText.opacity(0.55) : StudyAppearance.separator, lineWidth: 1)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(errorTag == tag ? .isSelected : [])
                }
            }
        }
    }

    @ViewBuilder
    private func explanationSection(_ content: ChoiceReviewContent) -> some View {
        if let explanation = content.explanation, !explanation.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("解析")
                    .font(.subheadline.weight(.semibold))
                ChoiceReviewMarkdown(markdown: explanation)
            }
            .reviewPaperSurface(padding: 16)
        }
    }

    @ViewBuilder
    private func footerBar(_ item: PracticeItem, content: ChoiceReviewContent) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(StudyAppearance.separator).frame(height: 0.5)
            Group {
                if content.hasOptions && submitted == nil {
                    Button("提交答案") { submit(item, content: content) }
                        .buttonStyle(PrimaryFillButtonStyle())
                        .disabled(selected.isEmpty)
                } else {
                    Button(index + 1 >= itemIDs.count ? "查看结果" : "下一题") { advance() }
                        .buttonStyle(PrimaryFillButtonStyle())
                }
            }
            .frame(maxWidth: 680)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
        }
        .background(AppTheme.pageBackground)
    }

    private var missingPage: some View {
        VStack(spacing: 16) {
            ContentUnavailableView("这道题已不在学习记录中", systemImage: "questionmark.circle")
            Button(index + 1 >= itemIDs.count ? "查看结果" : "下一题") { advance() }
                .buttonStyle(ChoiceSecondaryButtonStyle())
                .frame(maxWidth: 240)
        }
        .padding(20)
    }

    private var summaryPage: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 10) {
                    Text("本次复习完成")
                        .font(.headline)
                    if answeredCount > 0 {
                        Text("\(accuracy)%")
                            .font(.system(size: 42, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(correctCount == answeredCount ? AppTheme.accentText : Color.primary)
                        Text("答对 \(correctCount) / \(answeredCount) 题")
                            .font(.subheadline)
                    } else {
                        Text("共查看 \(itemIDs.count) 题")
                            .font(.title3.weight(.semibold))
                    }
                    if readOnlyCount > 0 {
                        Text(answeredCount > 0 ? "另有 \(readOnlyCount) 题缺少结构化选项，仅查看了解析" : "这些题缺少结构化选项，仅查看了解析")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .reviewPaperSurface(padding: 20)
                VStack(spacing: 10) {
                    if !wrongItems.isEmpty {
                        Button {
                            onBatchRequest(wrongItems)
                        } label: {
                            Label("问 AI 复盘本次错题", systemImage: "sparkles")
                        }
                        .buttonStyle(PrimaryFillButtonStyle())
                    }
                    if wrongItems.isEmpty {
                        Button("再复习一遍") { restart() }
                            .buttonStyle(PrimaryFillButtonStyle())
                    } else {
                        Button("再复习一遍") { restart() }
                            .buttonStyle(ChoiceSecondaryButtonStyle())
                    }
                    Button {
                        dismiss()
                    } label: {
                        Text("返回错题列表")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(SecondaryTextButtonStyle())
                }
            }
            .frame(maxWidth: 680)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
    }

    private func toggleSelection(_ id: String, content: ChoiceReviewContent) {
        guard submitted == nil else { return }
        if content.isMultiple {
            if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
        } else {
            selected = [id]
        }
    }

    private func submit(_ item: PracticeItem, content: ChoiceReviewContent) {
        guard submitted == nil, !selected.isEmpty else { return }
        let ordered = content.options.map(\.id).filter { selected.contains($0) }
        let answer = ordered.isEmpty ? Array(selected).sorted() : ordered
        let passed = Set(answer) == Set(content.correct)
        let attempt = ChoicePracticeAttempt(selected: answer, correct: passed, at: Date().timeIntervalSince1970 * 1000)
        practice.recordChoiceAttempt(item, selected: answer, correct: passed)
        submitted = attempt
        answeredCount += 1
        if passed { correctCount += 1 } else { wrongIDs.append(item.id) }
        comparison = practice.items.first { $0.id == item.id }?.choice?.comparison
    }

    private func toggleErrorTag(_ tag: String, item: PracticeItem) {
        guard submitted?.correct == false else { return }
        let next = errorTag == tag ? nil : tag
        errorTag = next
        if var attempt = submitted {
            attempt.errorTag = next
            submitted = attempt
        }
        practice.updateLastChoiceErrorTag(item, tag: next)
    }

    private func advance() {
        selected = []
        submitted = nil
        comparison = nil
        errorTag = nil
        index += 1
    }

    private func restart() {
        index = 0
        selected = []
        submitted = nil
        comparison = nil
        errorTag = nil
        answeredCount = 0
        correctCount = 0
        wrongIDs = []
    }
}

private struct ChoiceReviewMarkdown: View {
    let markdown: String
    @State private var height: Double = 1

    var body: some View {
        MarkdownContentView(markdown: markdown, onHeight: { height = max(1, $0) }, transparentBackground: true)
            .frame(height: max(1, height))
    }
}

private struct ChoiceReviewContent {
    let stem: String
    let options: [ChoiceOption]
    let correct: [String]
    let explanation: String?
    let kind: ChoicePracticeKind?

    var hasOptions: Bool { options.count >= 2 }
    var isMultiple: Bool { kind == .multiple || correct.count > 1 }

    func displayLabel(for option: ChoiceOption, position: Int) -> String {
        Self.displayLabel(for: option, position: position)
    }

    static func displayLabel(for option: ChoiceOption, position: Int) -> String {
        let upper = option.id.uppercased()
        if upper.count == 1, let scalar = upper.unicodeScalars.first, (65...70).contains(Int(scalar.value)) {
            return upper
        }
        let offset = min(max(position, 0), 25)
        return String(UnicodeScalar(65 + offset)!)
    }

    func displayLabels(for ids: [String]) -> String {
        let tokens = displayTokens(for: ids)
        return tokens.isEmpty ? "无" : tokens.joined(separator: "、")
    }

    func displayTokens(for ids: [String]) -> [String] {
        guard !ids.isEmpty else { return [] }
        let known = Set(options.map(\.id))
        let labels = options.enumerated().compactMap { position, option -> String? in
            ids.contains(option.id) ? displayLabel(for: option, position: position) : nil
        }
        let extras = ids.filter { !known.contains($0) }
        return labels + extras
    }

    private static let optionRegex = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]\s+)?\*{0,2}([A-F])\s*[.．、:：]\s*\*{0,2}\s*(.*)$"#)
    private static let answerLineRegex = try! NSRegularExpression(pattern: #"\**\s*(?:参考(?:作答|答案)|正确答案|答案)\s*[：:]\s*\**\s*(?:[A-F]\s*[、,，/和]?\s*)+\s*[。.]?\**"#)

    static func resolve(_ item: PracticeItem) -> ChoiceReviewContent {
        let record = item.choice
        let correct = record?.correct ?? []
        let structured = (record?.options ?? []).filter {
            !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let storedExplanation = nonEmpty(record?.explanation)
        if structured.count >= 2 {
            let stem = stripStructuredOptions(from: item.question, options: structured)
            return ChoiceReviewContent(stem: stem.isEmpty ? item.question : stem,
                                       options: structured,
                                       correct: correct,
                                       explanation: storedExplanation ?? explanation(from: item.answer),
                                       kind: record?.kind)
        }
        let parsed = parseOptions(from: item.question)
        if parsed.options.count >= 2 {
            let stem = parsed.stem.isEmpty ? item.question : parsed.stem
            return ChoiceReviewContent(stem: stem,
                                       options: parsed.options,
                                       correct: correct,
                                       explanation: storedExplanation ?? explanation(from: item.answer),
                                       kind: record?.kind ?? (correct.count > 1 ? ChoicePracticeKind.multiple : ChoicePracticeKind.single))
        }
        return ChoiceReviewContent(stem: item.question,
                                   options: [],
                                   correct: correct,
                                   explanation: nonEmpty(item.answer) ?? storedExplanation,
                                   kind: record?.kind)
    }

    private static func stripStructuredOptions(from question: String, options: [ChoiceOption]) -> String {
        let blocks = question.components(separatedBy: "\n\n")
        let letterSuffix = options.enumerated().map { position, option in
            "\(displayLabel(for: option, position: position)). \(option.text)"
        }
        let rawSuffix = options.map { "\($0.id). \($0.text)" }
        for suffix in [letterSuffix, rawSuffix] where !suffix.isEmpty {
            if blocks.count >= suffix.count, Array(blocks.suffix(suffix.count)) == suffix {
                return blocks.dropLast(suffix.count).joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        let parsed = parseOptions(from: question)
        if !parsed.options.isEmpty, !parsed.stem.isEmpty {
            return parsed.stem
        }
        return question.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseOptions(from markdown: String) -> (stem: String, options: [ChoiceOption]) {
        let invalid = (stem: markdown.trimmingCharacters(in: .whitespacesAndNewlines), options: [ChoiceOption]())
        let lines = markdown.components(separatedBy: .newlines)
        var stemLines: [String] = []
        var options: [ChoiceOption] = []
        var seen = Set<String>()
        var started = false
        var currentID: String?
        var currentLines: [String] = []

        func flush() {
            guard let id = currentID else { return }
            let text = currentLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            options.append(ChoiceOption(id: id, text: text, feedback: nil))
            currentID = nil
            currentLines = []
        }

        for line in lines {
            if let match = optionMatch(line) {
                if started { flush() } else { started = true }
                let id = match.id.uppercased()
                if seen.contains(id) { return invalid }
                seen.insert(id)
                currentID = id
                let rest = match.text.trimmingCharacters(in: .whitespacesAndNewlines)
                currentLines = rest.isEmpty ? [] : [rest]
            } else if started {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                let indented = line.hasPrefix(" ") || line.hasPrefix("\t")
                if indented, !trimmed.isEmpty, currentID != nil {
                    currentLines.append(trimmed)
                }
            } else {
                stemLines.append(line)
            }
        }
        flush()
        let valid = (2...6).contains(options.count) && options.allSatisfy { !$0.text.isEmpty }
        guard valid else { return invalid }
        let stem = stemLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (stem, options)
    }

    private static func optionMatch(_ line: String) -> (id: String, text: String)? {
        let text = line as NSString
        guard let match = optionRegex.firstMatch(in: line, range: NSRange(location: 0, length: text.length)),
              match.numberOfRanges >= 3 else { return nil }
        return (text.substring(with: match.range(at: 1)), text.substring(with: match.range(at: 2)))
    }

    private static func explanation(from answer: String) -> String? {
        var lines = answer.components(separatedBy: .newlines)
        while let first = lines.first {
            let trimmed = first.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                lines.removeFirst()
            } else {
                break
            }
        }
        var text = lines.joined(separator: "\n")
        let range = NSRange(location: 0, length: (text as NSString).length)
        text = answerLineRegex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

private struct ChoiceSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AppTheme.accentText)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous)
                    .strokeBorder(StudyAppearance.separator, lineWidth: 1)
            }
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous))
    }
}

private struct ChoiceBarButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(AppTheme.accentText.opacity(isEnabled ? 1 : 0.4))
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous)
                    .strokeBorder(StudyAppearance.separator, lineWidth: 1)
            }
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous))
    }
}
