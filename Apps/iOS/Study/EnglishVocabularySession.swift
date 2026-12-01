import SwiftUI
import LearningCore
import PracticeCore
import AVFoundation

private struct EnglishVocabularyTarget: Identifiable {
    let entry: EnglishQuizReview.Entry
    let path: String
    var id: String { entry.id }
}

struct EnglishVocabularyActions: View {
    private struct Queue: Identifiable {
        let id = UUID()
        let targets: [EnglishVocabularyTarget]
    }

    let lessons: [String: EnglishQuizReview]
    let source: CourseSource
    @EnvironmentObject private var practice: PracticeWorkspace
    @State private var queue: Queue?

    private var cards: [PracticeItem] {
        practice.items.filter { $0.subject == .english && $0.source?.courseKey == source.learningKey }
    }

    private var byAnchor: [String: PracticeItem] {
        Dictionary(cards.compactMap { item in item.source.map { ($0.anchor, item) } },
                   uniquingKeysWith: { first, _ in first })
    }

    private var targets: [EnglishVocabularyTarget] {
        var seen = Set<String>()
        return lessons.keys.sorted().flatMap { path in
            (lessons[path]?.entries ?? []).map { EnglishVocabularyTarget(entry: $0, path: path) }
        }.filter { target in
            if byAnchor[target.id]?.isRemoved == true { return false }
            if let original = byAnchor[target.id]?.source?.path,
               lessons[original]?.entries.contains(where: { $0.id == target.id }) == true,
               target.path != original { return false }
            return seen.insert(target.id).inserted
        }
    }

    private var due: [EnglishVocabularyTarget] {
        let now = Date()
        return targets.compactMap { target -> (EnglishVocabularyTarget, Date)? in
            guard let item = byAnchor[target.id], item.scheduled, !item.reviews.isEmpty else { return nil }
            let date = EnglishReviewPolicy.eligibleDate(for: item)
            return date <= now ? (target, date) : nil
        }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    private var learnedToday: Int {
        let now = Date()
        return cards.filter { EnglishReviewPolicy.studiedOnDay($0, now: now) }.count
    }

    private var streak: Int {
        EnglishReviewPolicy.dailyStreak(items: cards, now: Date())
    }

    private var fresh: [EnglishVocabularyTarget] {
        Array(targets.filter { byAnchor[$0.id]?.reviews.isEmpty != false }
            .prefix(max(0, practice.englishSettings.newLimit - learnedToday)))
    }

    private var suggested: [EnglishVocabularyTarget] {
        Array(due.prefix(practice.englishSettings.dueLimit))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                CatalogIcon(symbol: "rectangle.stack.fill", tint: AppTheme.accent, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text("英语词卡").font(.headline)
                    Text("今日已学 \(learnedToday) 个词 · 连续 \(streak) 天")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if streak > 1 {
                    Label("\(streak) 天", systemImage: "flame.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.review)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(AppTheme.review.opacity(0.12), in: Capsule())
                }
            }
            HStack(spacing: 8) {
                statChip(title: "到期", value: due.count, symbol: "clock")
                statChip(title: "新词", value: fresh.count, symbol: "sparkles")
                Text("每轮答对 3 次过关")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            if suggested.isEmpty && fresh.isEmpty {
                Label("今天已完成，明天见", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.accent)
                    .padding(.vertical, 4)
            } else {
                if !suggested.isEmpty {
                    Button {
                        queue = Queue(targets: suggested)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "clock.arrow.circlepath")
                            Text("复习到期")
                            Spacer(minLength: 0)
                            Text("\(suggested.count) 词")
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .background {
                            let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
                            shape.fill(AppTheme.accent.gradient)
                            shape.fill(LinearGradient(colors: [Color.white.opacity(0.16), Color.clear],
                                                      startPoint: .top, endPoint: .bottom))
                        }
                    }
                    .buttonStyle(CatalogPressStyle())
                    if due.count > suggested.count {
                        Button("复习全部到期 · \(due.count) 词") {
                            queue = Queue(targets: due)
                        }
                        .font(.caption)
                        .foregroundStyle(AppTheme.accent)
                    }
                }
                if !fresh.isEmpty {
                    Button {
                        queue = Queue(targets: fresh)
                    } label: {
                        Label("学习新词 · \(fresh.count) 词", systemImage: "rectangle.stack")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(AppTheme.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(CatalogPressStyle())
                }
            }
        }
        .padding(18)
        .catalogCard()
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .fullScreenCover(item: $queue) { value in
            NavigationStack {
                EnglishVocabularySession(targets: value.targets, source: source)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("完成") { queue = nil }
                        }
                    }
            }
        }
    }

    private func statChip(title: String, value: Int, symbol: String) -> some View {
        Label("\(title) \(value)", systemImage: symbol)
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.05), in: Capsule())
    }
}

private struct EnglishVocabularySession: View {
    let targets: [EnglishVocabularyTarget]
    let source: CourseSource
    @EnvironmentObject private var practice: PracticeWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var started = false
    @State private var voice = AVSpeechSynthesizer()
    @State private var tally: [ReviewConfidence: Int] = [:]
    @State private var choiceSelection: String?

    private var cards: [PracticeItem] {
        practice.items.filter { $0.subject == .english && $0.source?.courseKey == source.learningKey }
    }

    private var learnedToday: Int {
        let now = Date()
        return cards.filter { EnglishReviewPolicy.studiedOnDay($0, now: now) }.count
    }

    private var streak: Int {
        EnglishReviewPolicy.dailyStreak(items: cards, now: Date())
    }

    var body: some View {
        ZStack {
            ReviewSessionBackground(tint: AppTheme.accent)
            if !started {
                ProgressView("正在准备词卡")
            } else if let session = practice.englishSession, let id = session.current,
                      let item = practice.items.first(where: { $0.id == id }),
                      let target = targets.first(where: { $0.id == item.source?.anchor }) {
                card(session: session, item: item, target: target)
            } else {
                completion
            }
        }
        .navigationTitle("英语复习")
        .task {
            guard !started else { return }
            practice.beginVocabulary(targets.map { $0.entry.recall(path: $0.path, source: source) })
            started = true
        }
        .onChange(of: practice.englishSession?.current) {
            voice.stopSpeaking(at: .immediate)
            choiceSelection = nil
        }
        .onDisappear { voice.stopSpeaking(at: .immediate) }
    }

    private func card(session: ReviewSession, item: PracticeItem, target: EnglishVocabularyTarget) -> some View {
        let entry = target.entry
        let learning = item.reviews.isEmpty
        let reviewing = session.isReviewingPrevious
        let reverse = session.shouldUseReverseRecall(for: item.id)
        let options = (!reverse && !reviewing && (session.history?.count ?? 0) % 5 == 0) ? choiceOptions(for: entry) : nil
        let revealed = reviewing || session.revealed
        let attemptCount = session.attemptCount(for: item.id)
        let required = session.requiredAttempts(for: item.id)
        let tint = reverse ? AppTheme.assistant : AppTheme.accent
        let action: (() -> Void)? = {
            if reviewing { return nil }
            if options != nil, choiceSelection == nil { return nil }
            return { practice.reveal(true, subject: .english) }
        }()
        return VStack(spacing: 14) {
            ReviewProgressHeader(label: reviewing ? "回看词条" : (reverse ? "中文回忆英文" : (learning ? "学习新词" : "回忆词义")),
                                 symbol: reviewing ? "arrow.uturn.backward" : (reverse ? "character.book.closed.fill" : (learning ? "sparkles" : "text.book.closed.fill")),
                                 tint: tint,
                                 current: session.masteredCount,
                                 total: session.ids.count,
                                 revealed: revealed,
                                 detail: "已掌握 \(session.masteredCount)/\(session.ids.count) · 这个词已过 \(attemptCount) 遍，还需 \(session.remainingPasses(for: item.id)) 遍 · 连续 \(streak) 天",
                                 step: session.step,
                                 totalSteps: session.totalSteps,
                                 isReviewingPrevious: reviewing,
                                 onBack: !reviewing && (session.history?.count ?? 0) > 1 ? { practice.goBack(subject: .english) } : nil)
            ScrollView {
                ReviewFlipCard(revealed: revealed, tint: tint,
                               hint: hint(learning: learning, attempts: attemptCount, required: required,
                                          reverse: reverse, hasChoices: options != nil),
                               revealedHint: reverse ? "英文" : "释义",
                               action: action,
                               front: {
                                   if reverse {
                                       reverseFront(entry)
                                   } else if let options {
                                       choiceFront(entry, options: options)
                                   } else {
                                       front(entry)
                                   }
                               },
                               back: {
                                   if reverse { reverseBack(entry) } else { back(entry) }
                               })
                    .padding(.horizontal, 20)
                    .padding(.vertical, 4)
                    .animation(.snappy(duration: 0.24), value: revealed)
                    .animation(.snappy(duration: 0.2), value: choiceSelection)
            }
            .id(item.id)
            footer(item, session: session, reviewing: reviewing, revealed: revealed, needsChoice: options != nil)
        }
        .animation(.snappy(duration: 0.26), value: session.current)
    }

    private func hint(learning: Bool, attempts: Int, required: Int, reverse: Bool, hasChoices: Bool) -> String {
        if reverse {
            return "看中文，回忆对应的英文单词或短语"
        }
        if hasChoices {
            return choiceSelection == nil ? "从下面选出正确的中文释义" : "已选择，点「查看释义」继续"
        }
        if attempts > 0 {
            return "这个词要过 \(required) 遍，已过 \(attempts) 遍；还剩 \(max(0, required - attempts)) 遍"
        }
        return learning ? "新词：先读一读，再翻面看释义" : "看这个词或短语，回忆它的意思"
    }

    private func front(_ entry: EnglishQuizReview.Entry) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Text(entry.kind == .word ? "单词" : "短语")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(AppTheme.accent.opacity(0.12), in: Capsule())
                Spacer(minLength: 0)
                speakButton(entry.term)
            }
            Text(entry.term)
                .font(.system(size: 42, weight: .bold, design: .serif))
                .minimumScaleFactor(0.55)
                .lineLimit(3)
                .textSelection(.enabled)
            Text(highlighted(entry.example, term: entry.term))
                .font(.title3)
                .foregroundStyle(.primary.opacity(0.82))
                .lineSpacing(4)
        }
    }

    private func choiceFront(_ entry: EnglishQuizReview.Entry, options: [EnglishChoiceOption]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text(entry.kind == .word ? "单词" : "短语")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(AppTheme.accent.opacity(0.12), in: Capsule())
                Spacer(minLength: 0)
                Text("选择正确的中文释义")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(entry.term)
                .font(.system(size: 38, weight: .bold, design: .serif))
                .minimumScaleFactor(0.6)
                .lineLimit(3)
                .textSelection(.enabled)
            VStack(spacing: 8) {
                ForEach(options) { option in
                    choiceRow(option, entry: entry)
                }
            }
            if let choiceSelection {
                Text(choiceSelection == entry.meaning ? "回答正确" : "正确答案是上面标绿的一项")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(choiceSelection == entry.meaning ? AppTheme.accent : AppTheme.review)
            }
        }
    }

    private func choiceRow(_ option: EnglishChoiceOption, entry: EnglishQuizReview.Entry) -> some View {
        let answered = choiceSelection != nil
        let isCorrect = option.meaning == entry.meaning
        let isPicked = choiceSelection == option.meaning
        let tint: Color = answered ? (isCorrect ? AppTheme.accent : (isPicked ? .red : .secondary)) : .primary
        return Button {
            guard !answered else { return }
            choiceSelection = option.meaning
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        } label: {
            HStack(spacing: 10) {
                Text(option.meaning)
                    .font(.callout)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if answered, isCorrect {
                    Image(systemName: "checkmark.circle.fill")
                } else if isPicked {
                    Image(systemName: "xmark.circle.fill")
                }
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(answerBackground(isCorrect: isCorrect, isPicked: isPicked, answered: answered),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(answerBorder(isCorrect: isCorrect, isPicked: isPicked, answered: answered), lineWidth: 1)
            }
        }
        .buttonStyle(CatalogPressStyle())
        .disabled(answered)
    }

    private func answerBackground(isCorrect: Bool, isPicked: Bool, answered: Bool) -> Color {
        guard answered else { return Color.primary.opacity(0.05) }
        if isCorrect { return AppTheme.accent.opacity(0.14) }
        if isPicked { return Color.red.opacity(0.10) }
        return Color.primary.opacity(0.03)
    }

    private func answerBorder(isCorrect: Bool, isPicked: Bool, answered: Bool) -> Color {
        guard answered else { return Color.primary.opacity(0.08) }
        if isCorrect { return AppTheme.accent.opacity(0.6) }
        if isPicked { return Color.red.opacity(0.45) }
        return Color.primary.opacity(0.05)
    }

    private func reverseFront(_ entry: EnglishQuizReview.Entry) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("中文 → 英文")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.assistant)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(AppTheme.assistant.opacity(0.12), in: Capsule())
            Text(entry.meaning)
                .font(.system(size: 34, weight: .bold))
                .fixedSize(horizontal: false, vertical: true)
            Text("回忆对应的英文单词或短语")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func reverseBack(_ entry: EnglishQuizReview.Entry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(entry.term)
                    .font(.system(size: 38, weight: .bold, design: .serif))
                    .minimumScaleFactor(0.6)
                    .lineLimit(3)
                Spacer(minLength: 0)
                speakButton(entry.term)
            }
            Text(highlighted(entry.example, term: entry.term))
                .font(.title3)
                .foregroundStyle(.primary.opacity(0.82))
                .lineSpacing(4)
            Text(entry.paraphrase)
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let forms = entry.forms, !forms.isEmpty {
                Text("相关词形与搭配：" + forms.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func back(_ entry: EnglishQuizReview.Entry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(entry.meaning)
                    .font(.title.bold())
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                speakButton(entry.term)
            }
            Text(entry.paraphrase)
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(highlighted(entry.example, term: entry.term))
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineSpacing(3)
            if let forms = entry.forms, !forms.isEmpty {
                Text("相关词形与搭配：" + forms.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func choiceOptions(for entry: EnglishQuizReview.Entry) -> [EnglishChoiceOption]? {
        var meanings = Set<String>()
        for target in targets {
            let meaning = target.entry.meaning
            if meaning != entry.meaning { meanings.insert(meaning) }
        }
        guard meanings.count >= 3 else { return nil }
        let sorted = meanings.sorted()
        let seed = stableHash(entry.id)
        var picked: [String] = []
        var cursor = seed % sorted.count
        while picked.count < 3 {
            let value = sorted[cursor % sorted.count]
            if !picked.contains(value) { picked.append(value) }
            cursor += 1
        }
        picked.append(entry.meaning)
        picked.sort { stableHash($0 + entry.id) < stableHash($1 + entry.id) }
        return picked.enumerated().map { EnglishChoiceOption(id: "\($0.offset)-\($0.element)", meaning: $0.element) }
    }

    private func stableHash(_ value: String) -> Int {
        var hash = 5381
        for byte in value.utf8 { hash = (hash &* 33) &+ Int(byte) }
        return abs(hash)
    }

    @ViewBuilder private func footer(_ item: PracticeItem, session: ReviewSession, reviewing: Bool, revealed: Bool, needsChoice: Bool) -> some View {
        VStack(spacing: 10) {
            if reviewing {
                ReviewRevealButton(title: "回到当前进度", tint: AppTheme.accent) { practice.resumeCurrent(subject: .english) }
                Text("回看中，评分已暂停；回到当前进度后继续。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if needsChoice, choiceSelection == nil {
                Text("先选一个中文释义，再翻面确认。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if revealed {
                ReviewGradeBar(subject: .english) { choice in
                    let before = item.reviews.count
                    practice.grade(item, choice.rawValue)
                    guard practice.issue == nil else { return }
                    if let updated = practice.items.first(where: { $0.id == item.id }),
                       updated.reviews.count > before,
                       let grade = updated.reviews.last?.grade,
                       let confidence = ReviewConfidence(rawValue: grade) {
                        tally[confidence, default: 0] += 1
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                ReviewRevealButton(title: item.reviews.isEmpty ? "查看释义" : "显示释义", tint: AppTheme.accent) {
                    practice.reveal(true, subject: .english)
                }
            }
            if !reviewing {
                Button("稍后处理") {
                    practice.deferCurrent(subject: .english)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if let issue = practice.issue {
                Text(issue).foregroundStyle(.red).font(.footnote)
            }
        }
        .padding(.horizontal, 20)
        .animation(.snappy(duration: 0.22), value: revealed)
    }

    private var completion: some View {
        ReviewCompletionView(tint: AppTheme.accent, title: "本轮完成",
                             message: "本轮已掌握 \(practice.englishSession?.masteredCount ?? 0)/\(practice.englishSession?.ids.count ?? 0) 个词条" + (streak > 1 ? "，连续 \(streak) 天。" : "，今天完成的词条最早明天再出现。"),
                             subject: .english, tally: tally) {
            VStack(spacing: 10) {
                if let last = practice.englishSession?.lastGraded,
                   let previous = practice.items.first(where: { $0.id == last }) {
                    ReviewSecondaryButton(title: "撤销上次评分", symbol: "arrow.uturn.backward") {
                        practice.undo(previous)
                        tally = [:]
                    }
                }
                ReviewSecondaryButton(title: "完成", symbol: "checkmark") { dismiss() }
            }
        }
    }

    private func speakButton(_ text: String) -> some View {
        Button {
            pronounce(text)
        } label: {
            Label("朗读", systemImage: "speaker.wave.2.fill")
                .font(.footnote.weight(.medium))
                .labelStyle(.iconOnly)
                .frame(width: 36, height: 36)
                .background(AppTheme.accent.opacity(0.12), in: Circle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(AppTheme.accent)
        .accessibilityLabel("朗读 " + text)
    }

    private func highlighted(_ example: String, term: String) -> AttributedString {
        guard let range = example.range(of: term, options: [.caseInsensitive]) else {
            return AttributedString(example)
        }
        var result = AttributedString(example[..<range.lowerBound])
        var match = AttributedString(example[range])
        match.font = .body.bold()
        match.foregroundColor = AppTheme.accent
        result.append(match)
        result.append(AttributedString(example[range.upperBound...]))
        return result
    }

    private func pronounce(_ text: String) {
        voice.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        voice.speak(utterance)
    }
}

private struct EnglishChoiceOption: Identifiable {
    let id: String
    let meaning: String
}
