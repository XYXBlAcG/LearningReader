import SwiftUI
import PracticeCore
import AICore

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
            (includeCorrected || item.choice?.latest?.correct == false)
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
                                    Text("答错 \(record.attempts.filter { !$0.correct }.count) 次"
                                         + (record.latest?.correct == true ? " · 已纠正" : "")
                                         + (record.lastDiscussedAt == nil ? "" : " · 已发给 AI"))
                                        .foregroundStyle(.secondary)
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
            HStack {
                Menu {
                    Picker("每批题量", selection: $batchSize) {
                        ForEach([3, 5, 10], id: \.self) { size in Text("\(size) 道").tag(size) }
                    }
                } label: { Label("每批 \(batchSize) 道", systemImage: "slider.horizontal.3") }
                    .buttonStyle(.glass)
                Spacer()
                Button("问 AI · \(batch.count) 道", systemImage: "sparkles") { onBatch(batch) }
                    .buttonStyle(.glassProminent)
                    .tint(AppTheme.accent)
                    .disabled(batch.isEmpty)
            }
            .frame(maxWidth: 680)
            .padding(.horizontal, 20).padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
    }

    private func sourceTitle(_ item: PracticeItem) -> String {
        guard let source = item.source else { return "本地练习" }
        let courseName = courseTitles[source.courseID]
        if source.kind == "aiChoice" { return [courseName, "问 AI"].compactMap { $0 }.joined(separator: " · ") }
        return [courseName, (source.path as NSString).lastPathComponent].compactMap { $0 }.joined(separator: " · ")
    }

    private func detail(_ item: PracticeItem) -> some View {
        List {
            Section {
                MarkdownContentView(markdown: item.question + "\n\n" + item.answer, onHeight: nil)
                    .frame(minHeight: 360)
            }
            if let record = item.choice {
                Section("作答记录") {
                    ForEach(Array(record.attempts.enumerated().reversed()), id: \.offset) { _, attempt in
                        Label(attempt.selected.joined(separator: "、"), systemImage: attempt.correct ? "checkmark.circle" : "xmark.circle")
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
