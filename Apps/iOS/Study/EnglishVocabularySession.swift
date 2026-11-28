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

    var body: some View {
        let now = Date()
        let cards = practice.items.filter { $0.subject == .english && $0.source?.courseKey == source.learningKey }
        let byAnchor = Dictionary(cards.compactMap { item in item.source.map { ($0.anchor, item) } },
                                  uniquingKeysWith: { first, _ in first })
        let targets = lessons.keys.sorted().flatMap { path in
            (lessons[path]?.entries ?? []).map { EnglishVocabularyTarget(entry: $0, path: path) }
        }
        var seen = Set<String>()
        let unique = targets.filter { target in
            if let original = byAnchor[target.id]?.source?.path, lessons[original]?.entries.contains(where: { $0.id == target.id }) == true {
                guard target.path == original else { return false }
            }
            return seen.insert(target.id).inserted
        }
        let due = unique.compactMap { target -> (EnglishVocabularyTarget, Date)? in
            guard let item = byAnchor[target.id], item.scheduled, !item.reviews.isEmpty else { return nil }
            let date = EnglishReviewPolicy.eligibleDate(for: item)
            return date <= now ? (target, date) : nil
        }.sorted { $0.1 < $1.1 }.map(\.0)
        let learnedToday = practice.items.filter {
            $0.subject == .english && $0.reviews.first.map { Calendar.current.isDate($0.date, inSameDayAs: now) } == true
        }.count
        let fresh = Array(unique.filter { byAnchor[$0.id]?.reviews.isEmpty != false }
            .prefix(max(0, practice.englishSettings.newLimit - learnedToday)))
        let suggested = Array(due.prefix(practice.englishSettings.dueLimit))
        Section("学词与搭配") {
            if !suggested.isEmpty {
                Button("复习到期 · \(suggested.count) 项", systemImage: "clock") {
                    queue = Queue(targets: suggested)
                }
                if due.count > suggested.count {
                    Button("复习全部到期词条 · \(due.count) 项", systemImage: "clock.arrow.circlepath") {
                        queue = Queue(targets: due)
                    }
                }
            }
            if !fresh.isEmpty {
                Button("学习新词 · \(fresh.count) 项", systemImage: "rectangle.stack") {
                    queue = Queue(targets: fresh)
                }
            }
            if suggested.isEmpty && fresh.isEmpty {
                Text("今天暂无待学词条").foregroundStyle(.secondary)
            }
        }
        .fullScreenCover(item: $queue) { value in
            NavigationStack {
                EnglishVocabularySession(targets: value.targets, source: source)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { queue = nil } } }
            }
        }
    }
}

private struct EnglishVocabularySession: View {
    let targets: [EnglishVocabularyTarget]
    let source: CourseSource
    @EnvironmentObject private var practice: PracticeWorkspace
    @State private var started = false
    @State private var typed = ""
    @State private var voice = AVSpeechSynthesizer()

    var body: some View {
        Group {
            if !started {
                ProgressView("正在准备词卡")
            } else if let issue = practice.issue {
                ContentUnavailableView("无法继续", systemImage: "exclamationmark.circle", description: Text(issue))
            } else if let session = practice.englishSession, let id = session.current,
                      let item = practice.items.first(where: { $0.id == id }),
                      let target = targets.first(where: { $0.id == item.source?.anchor }) {
                let entry = target.entry
                let revealed = session.revealed
                let learning = item.reviews.isEmpty
                let fillsBlank = !learning && entry.cloze != nil
                let accepted = entry.accepted ?? [entry.term]
                let guess = typed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                let correct = accepted.contains {
                    $0.split(whereSeparator: \.isWhitespace).joined(separator: " ").caseInsensitiveCompare(guess) == .orderedSame
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        ProgressView(value: Double(session.position + 1), total: Double(session.ids.count))
                        LabeledContent(learning ? "学习" : "回忆", value: "\(session.position + 1) / \(session.ids.count)").font(.subheadline)
                        if !fillsBlank || revealed {
                            HStack {
                                Text(entry.term).font(.largeTitle.bold())
                                Spacer()
                                Button("朗读词语", systemImage: "speaker.wave.2") { pronounce(entry.term) }.labelStyle(.iconOnly)
                            }
                        }
                        Text(fillsBlank && !revealed
                             ? (entry.cloze ?? entry.example).replacingOccurrences(of: "{{answer}}", with: "_____ (\(entry.paraphrase))")
                             : entry.example)
                            .font(.title3)
                        if !learning && !revealed && !fillsBlank {
                            Text("回忆这个词在句中的含义").font(.subheadline).foregroundStyle(.secondary)
                        }
                        if learning || revealed {
                            Button("朗读例句", systemImage: "speaker.wave.2") { pronounce(entry.example) }
                                .buttonStyle(.borderless)
                        }
                        if revealed {
                            Text(entry.meaning).font(.title2.bold())
                            Text(entry.paraphrase)
                            if let forms = entry.forms, !forms.isEmpty { LabeledContent("相关词语与词形", value: forms.joined(separator: " · ")) }
                            Text(entry.source ?? (entry.origin == .teacher ? "老师指定" : entry.origin == .passage ? "课文语境" : "练习例句"))
                                .font(.caption).foregroundStyle(.secondary)
                            if fillsBlank && !guess.isEmpty {
                                Label(correct ? "拼写正确" : "你的答案  " + typed,
                                      systemImage: correct ? "checkmark.circle" : "pencil")
                            }
                            HStack {
                                ForEach(ReviewConfidence.allCases) { grade in
                                    Button {
                                        practice.grade(item, grade.rawValue)
                                    } label: {
                                        if fillsBlank && grade == (guess.isEmpty ? .uncertain : correct ? .remembered : .forgotten) {
                                            Label(grade.title, systemImage: "checkmark.circle")
                                        } else {
                                            Text(grade.title)
                                        }
                                    }
                                        .buttonStyle(.borderedProminent)
                                        .tint(grade == .forgotten ? .red : grade == .uncertain ? .orange : AppTheme.accent)
                                        .frame(maxWidth: .infinity)
                                }
                            }
                        } else {
                            if fillsBlank {
                                TextField("输入缺失的单词或短语", text: $typed)
                                    .textFieldStyle(.roundedBorder).textInputAutocapitalization(.never).autocorrectionDisabled()
                                    .submitLabel(.done).onSubmit { practice.revealVocabulary() }
                            }
                            Button("显示释义") { practice.revealVocabulary() }
                                .buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
                        }
                        if let issue = practice.issue { Text(issue).foregroundStyle(.red).font(.footnote) }
                    }
                    .padding(24).frame(maxWidth: 680)
                    .frame(maxWidth: .infinity, alignment: .top)
                }
                .id(item.id)
                .scrollDismissesKeyboard(.interactively)
            } else {
                ContentUnavailableView("本轮完成", systemImage: "checkmark.circle",
                                       description: Text("今天完成的词条最早明天再出现。"))
            }
        }
        .navigationTitle("学词与搭配")
        .task {
            guard !started else { return }
            practice.beginVocabulary(targets.map { $0.entry.recall(path: $0.path, source: source) })
            started = true
        }
        .onChange(of: practice.englishSession?.current) {
            typed = ""
            voice.stopSpeaking(at: .immediate)
        }
        .onDisappear { voice.stopSpeaking(at: .immediate) }
    }

    private func pronounce(_ text: String) {
        voice.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        voice.speak(utterance)
    }

}
