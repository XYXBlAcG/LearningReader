import SwiftUI
import LearningCore
import PracticeCore
import AVFoundation
import AICore

struct EnglishVocabularyDeck {
    let recalls: [RecallExercise]
    let items: [PracticeItem]
    let settings: EnglishReviewSettings
    var now = Date()

    var cards: [PracticeItem] {
        let keys = Set(recalls.map { $0.source.anchor })
        guard let course = recalls.first?.source.courseKey else { return [] }
        return items.filter { $0.subject == .english && $0.source?.courseKey == course && keys.contains($0.source?.anchor ?? "") }
    }

    var due: [RecallExercise] {
        let byAnchor = Dictionary(uniqueKeysWithValues: recalls.map { ($0.source.anchor, $0) })
        return cards.filter { !$0.isRemoved && $0.scheduled && !$0.reviews.isEmpty && EnglishReviewPolicy.eligibleDate(for: $0) <= now }
            .sorted { EnglishReviewPolicy.eligibleDate(for: $0) < EnglishReviewPolicy.eligibleDate(for: $1) }
            .compactMap { byAnchor[$0.source?.anchor ?? ""] }
    }

    var fresh: [RecallExercise] {
        let course = recalls.first?.source.courseKey
        let studied = items.count { $0.subject == .english && $0.source?.courseKey == course && EnglishReviewPolicy.studiedOnDay($0, now: now) }
        let excluded = Set(cards.filter { $0.isRemoved || !$0.reviews.isEmpty }.compactMap { $0.source?.anchor })
        return Array(recalls.lazy.filter { !excluded.contains($0.source.anchor) }.prefix(max(0, settings.newLimit - studied)))
    }

    var suggestedDue: [RecallExercise] { Array(due.prefix(settings.dueLimit)) }
}

enum VocabularyAppearance {
    static let action = AppTheme.primaryFill
    static let actionText = AppTheme.primaryForeground
    static let paper = AppTheme.pageBackground
}

private struct VocabularyText {
    let term: String
    let meaning: String
    let details: VocabularyDetails?

    init(_ item: PracticeItem) {
        term = item.title
        if item.source?.kind == VocabularyImport.sourceKind {
            meaning = item.answer
            details = nil
        } else {
            let parts = item.answer.components(separatedBy: "\n\n")
            meaning = parts.first ?? item.answer
            details = item.vocabulary ?? (parts.count >= 3
                ? .init(paraphrase: parts[1], example: parts.dropFirst(2).joined(separator: "\n\n"), forms: [], sourceLabel: nil)
                : nil)
        }
    }
}

struct EnglishVocabularySession: View {
    var onClose: (() -> Void)?
    @EnvironmentObject private var practice: PracticeWorkspace
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var voice = AVSpeechSynthesizer()
    @State private var tally: [ReviewConfidence: Int] = [:]
    @State private var ratingFeedback = 0
    @State private var scrollPosition = ScrollPosition(edge: .top)
    @ScaledMetric(relativeTo: .largeTitle) private var wordSize = 42

    var body: some View {
        ZStack {
            ReviewSessionBackground(tint: AppTheme.accent)
            VStack(spacing: 0) {
                if let session = practice.englishSession {
                    header(session)
                    if let id = session.current, let item = practice.items.first(where: { $0.id == id }) {
                        card(item, session: session)
                    } else if session.completed {
                        ReviewCompletionView(tint: AppTheme.primaryFill, title: "本轮完成",
                                             message: "已处理 \(session.ids.count - session.remainingCount) 个词条",
                                             subject: .english, tally: tally) {
                            Button("完成", action: close).buttonStyle(.bordered)
                        }
                    } else {
                        ContentUnavailableView("找不到当前词条", systemImage: "text.book.closed")
                    }
                } else {
                    Button("返回", action: close).buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: 660)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: practice.englishSession?.history) { voice.stopSpeaking(at: .immediate) }
        .onChange(of: practice.englishSession?.current) { voice.stopSpeaking(at: .immediate) }
        .onDisappear { voice.stopSpeaking(at: .immediate) }
        .sensoryFeedback(.selection, trigger: ratingFeedback)
        .onAppear { UserDefaults.standard.set(HomeResumePreference.vocabulary.rawValue, forKey: HomeVisibility.lastActivityKey) }
    }

    private func close() { if let onClose { onClose() } else { dismiss() } }

    private func header(_ session: ReviewSession) -> some View {
        HStack(spacing: 8) {
            Button(action: close) {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("退出本轮")
            Spacer(minLength: 0)
            Text("\(session.masteredCount) / \(session.ids.count)")
                .font(.subheadline.monospacedDigit().weight(.semibold)).foregroundStyle(.primary)
                .accessibilityLabel("已掌握 \(session.masteredCount) 个词，共 \(session.ids.count) 个")
            Spacer(minLength: 0)
            Menu {
                if (session.history?.count ?? 0) > 1, !session.completed {
                    Button("回看上一词", systemImage: "arrow.uturn.backward") { practice.goBack(subject: .english) }
                }
                if !session.isReviewingPrevious, session.current != nil {
                    Button("稍后处理", systemImage: "clock") { practice.deferCurrent(subject: .english) }
                }
                if let id = session.lastGraded, let item = practice.items.first(where: { $0.id == id }) {
                    Button("撤销上次评分", systemImage: "arrow.uturn.backward") {
                        let confidence = item.reviews.last.flatMap { ReviewConfidence(rawValue: $0.grade) }
                        practice.undo(item)
                        if practice.issue == nil, let confidence {
                            tally[confidence] = max(0, (tally[confidence] ?? 0) - 1)
                            ratingFeedback += 1
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .appMenuIcon()
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("词卡操作")
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 20)
    }

    private func card(_ item: PracticeItem, session: ReviewSession) -> some View {
        let word = VocabularyText(item)
        let reviewing = session.isReviewingPrevious
        let reverse = session.shouldUseReverseRecall(for: item.id) && !reviewing
        let revealed = reviewing || session.revealed
        let position = WordPresentation(id: item.id, attempt: session.attemptCount(for: item.id))
        let options = !reverse && !reviewing && (session.history?.count ?? 0).isMultiple(of: 5)
            ? choiceOptions(item, meaning: word.meaning, session: session) : []
        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    if reverse {
                        Text(word.meaning).font(.largeTitle.bold())
                        if revealed {
                            wordHeading(word.term).transition(.opacity)
                        } else {
                            Text("回想对应英文").font(.subheadline).foregroundStyle(.secondary)
                        }
                    } else {
                        wordHeading(word.term)
                        if revealed { Text(word.meaning).font(.title2.weight(.semibold)).transition(.opacity) }
                    }
                }
                if session.queueMode, !reviewing, session.attemptCount(for: item.id) > 0 {
                    Label {
                        Text(reverse
                             ? "最后一轮：看释义回忆英文"
                             : "第 \(session.attemptCount(for: item.id) + 1) 次回忆（本轮目标 \(session.requiredAttempts(for: item.id)) 次）")
                    } icon: {
                        Image(systemName: reverse ? "arrow.triangle.2.circlepath" : "repeat")
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                if !options.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("检查：选出正确释义")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.secondary)
                        ForEach(options, id: \.self) { value in
                            choiceRow(value, isCorrect: value == word.meaning, session: session, id: item.id)
                        }
                    }
                }
                if let details = word.details, (options.isEmpty && !reverse || revealed) {
                    if !details.example.isEmpty { Text(highlighted(details.example, term: word.term)).font(.title3).lineSpacing(4) }
                    if revealed {
                        Text(details.paraphrase).foregroundStyle(.secondary)
                        if !details.forms.isEmpty { Text(details.forms.joined(separator: "、")).foregroundStyle(.secondary) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.vertical, 22)
            .background {
                RoundedRectangle(cornerRadius: StudyAppearance.radiusCard, style: .continuous)
                    .fill(AppTheme.surface)
            }
            .overlay {
                RoundedRectangle(cornerRadius: StudyAppearance.radiusCard, style: .continuous)
                    .strokeBorder(AppTheme.accent.opacity(0.14), lineWidth: 1)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: revealed)
            .id(position)
            .transition(reduceMotion ? .identity : .offset(x: 6).combined(with: .opacity))
        }
        .defaultScrollAnchor(.top)
        .scrollPosition($scrollPosition)
        .onChange(of: position) { scrollPosition.scrollTo(edge: .top) }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                if reviewing {
                    action("回到当前进度") { practice.resumeCurrent(subject: .english) }
                    Text("回看中，评分已暂停；回到当前进度后可继续作答。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                } else if revealed {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(spacing: 10) { grades(item) }
                    } else {
                        HStack(spacing: 10) { grades(item) }
                    }
                } else if options.isEmpty {
                    action(reverse ? "显示英文" : "查看释义") { practice.reveal(true, subject: .english) }
                }
                if let issue = practice.issue { Text(issue).font(.footnote).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 20).padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(VocabularyAppearance.paper)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.17), value: position)
    }

    private struct WordPresentation: Hashable {
        let id: UUID
        let attempt: Int
    }

    private func wordHeading(_ term: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(term).font(.system(size: wordSize, weight: .bold))
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Button("朗读 \(term)", systemImage: "speaker.wave.2") {
                voice.stopSpeaking(at: .immediate)
                let utterance = AVSpeechUtterance(string: term)
                utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
                voice.speak(utterance)
            }
            .labelStyle(.iconOnly).frame(width: 44, height: 44).buttonStyle(.plain)
        }
    }

    private func action(_ title: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) { Text(title) }
            .buttonStyle(PrimaryFillButtonStyle())
    }

    private func grades(_ item: PracticeItem) -> some View {
        ForEach(ReviewConfidence.allCases) { choice in
            Button {
                guard practice.englishSession?.current == item.id, practice.englishSession?.revealed == true else { return }
                let count = item.reviews.count
                practice.grade(item, choice.rawValue)
                if practice.issue == nil { ratingFeedback += 1 }
                if practice.issue == nil, let applied = practice.items.first(where: { $0.id == item.id }),
                   applied.reviews.count > count, let raw = applied.reviews.last?.grade,
                   let confidence = ReviewConfidence(rawValue: raw) {
                    tally[confidence, default: 0] += 1
                }
            } label: {
                Text(choice.title(for: .english))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(choice == .forgotten ? AppTheme.dangerText : choice == .uncertain ? AppTheme.warningText : AppTheme.accentText)
                    .padding(.horizontal, 6).frame(minHeight: 50)
                    .frame(maxWidth: .infinity)
                    .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard))
                    .overlay {
                        RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard)
                            .strokeBorder(StudyAppearance.separator, lineWidth: 1)
                    }
            }
            .buttonStyle(.plain)
        }
    }

    private func choiceRow(_ value: String, isCorrect: Bool, session: ReviewSession, id: UUID) -> some View {
        let picked = session.choiceMeaning == value
        let showResult = session.revealed && (isCorrect || picked)
        let fill: Color = showResult
            ? (isCorrect ? AppTheme.accentSurface : AppTheme.dangerSurface)
            : (picked ? AppTheme.accentSurface : Color.primary.opacity(0.035))
        let border: Color = showResult
            ? (isCorrect ? AppTheme.accentText.opacity(0.55) : AppTheme.dangerText.opacity(0.5))
            : (picked ? AppTheme.accentText.opacity(0.7) : Color.primary.opacity(0.08))
        return Button {
            practice.chooseVocabularyMeaning(value, for: id)
        } label: {
            HStack(spacing: 10) {
                Text(value)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if showResult {
                    Image(systemName: isCorrect ? "checkmark.circle" : "xmark.circle")
                        .foregroundStyle(isCorrect ? AppTheme.accentText : AppTheme.dangerText)
                        .accessibilityLabel(isCorrect ? "正确释义" : "选错了")
                } else if picked {
                    Image(systemName: "checkmark.circle")
                        .foregroundStyle(AppTheme.accentText)
                        .accessibilityLabel("已选择")
                }
            }
            .padding(.horizontal, 14).frame(minHeight: 52)
            .background(fill, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard))
            .overlay {
                RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard).strokeBorder(border, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard))
        }
        .buttonStyle(.plain)
        .disabled(session.revealed)
    }

    private func choiceOptions(_ item: PracticeItem, meaning: String, session: ReviewSession) -> [String] {
        let ids = Set(session.ids)
        let other = Set(practice.items.lazy.filter { ids.contains($0.id) && $0.id != item.id }
            .map { VocabularyText($0).meaning }.filter { !$0.isEmpty && $0 != meaning })
        guard other.count >= 3 else { return [] }
        let key = item.id.uuidString
        let ordered = other.sorted { StudySource.hash(key + $0) < StudySource.hash(key + $1) }
        return (Array(ordered.prefix(3)) + [meaning]).sorted { StudySource.hash($0 + key) < StudySource.hash($1 + key) }
    }

    private func highlighted(_ example: String, term: String) -> AttributedString {
        var value = AttributedString(example)
        if let range = value.range(of: term, options: [.caseInsensitive]) {
            value[range].inlinePresentationIntent = .stronglyEmphasized
        }
        return value
    }
}
