import SwiftUI
import PracticeCore
import LearningCore

struct PracticeDetailView: View {
    private let queue: [UUID]?
    @EnvironmentObject private var practice: PracticeWorkspace
    @EnvironmentObject private var toast: ToastCenter
    @State private var currentID: UUID
    @State private var revealed = false
    @State private var flipped = false
    @State private var lastReviewed: UUID?
    @State private var finished = false
    @State private var notes = false
    @State private var evidence = false
    @State private var editingAnswer = false
    @State private var questionHeight: Double = 1
    @State private var answerHeight: Double = 1

    init(id: UUID, queue: [UUID]? = nil) {
        _currentID = State(initialValue: id)
        self.queue = queue
    }

    var body: some View {
        Group {
            if finished {
                completion
            } else if let item = practice.items.first(where: { $0.id == currentID }) {
                session(item)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(AppTheme.pageBackground)
    }

    private func session(_ item: PracticeItem) -> some View {
        VStack(spacing: 12) {
            progressHeader(item)
            QuestionToolboxButton(source:item.kind=="toolbox" && !flipped ? nil:item.source).font(.caption)
            ScrollView {
                ZStack {
                    face(item, showsAnswer: false)
                        .opacity(flipped ? 0 : 1)
                        .allowsHitTesting(!flipped)
                        .accessibilityHidden(flipped)
                    face(item, showsAnswer: true)
                        .opacity(flipped ? 1 : 0)
                        .allowsHitTesting(flipped)
                        .accessibilityHidden(!flipped)
                }
                .animation(.easeInOut(duration: 0.22), value: flipped)
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
            footer(item)
        }
        .padding(.top, 8)
        .padding(.bottom, 10)
        .modifier(FormulaNavigationTitle(source:item.title))
        .toolbar { menu(item) }
        .sheet(isPresented: $notes) { PracticeNoteEditor(item: item) }
        .sheet(isPresented: $evidence) { ReviewEvidenceEditor() }
        .sheet(isPresented: $editingAnswer) { PracticeAnswerEditor(item: item) }
        .onAppear {
            practice.begin(currentID, ids: queue)
            revealed = practice.session?.revealed ?? false
            flipped = revealed
            lastReviewed = practice.session?.lastGraded
        }
    }

    private func progressHeader(_ item: PracticeItem) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text((item.kind == "knowledge" || item.kind == "toolbox") ? "闪卡" : "问答题")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint(item))
                if let session = practice.session {
                    Text("本轮 \(min(session.position + 1, session.ids.count)) / \(session.ids.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if revealed {
                    Label("已显示答案", systemImage: "eye")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            if let session = practice.session {
                ProgressView(value: Double(session.position), total: Double(max(1, session.ids.count)))
                    .tint(AppTheme.accent)
            }
        }
        .padding(.horizontal, 16)
    }

    private func face(_ item: PracticeItem, showsAnswer: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: (item.kind == "knowledge" || item.kind == "toolbox") ? "rectangle.stack" : "questionmark.circle")
                    .font(.caption)
                    .foregroundStyle(tint(item))
                Text(showsAnswer ? "参考答案" : ((item.kind == "knowledge" || item.kind == "toolbox") ? "先回忆，再翻面" : "先作答，再看答案"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if !showsAnswer && !item.answer.isEmpty {
                    Text("点击翻面").font(.caption2).foregroundStyle(.tertiary)
                }
            }
            VStack(alignment: .leading, spacing: 16) {
                if showsAnswer {
                    FormulaSummary(source:item.title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    MarkdownContentView(markdown: item.answer.isEmpty ? "暂无参考答案，可在题目笔记中补充或稍后处理。" : item.answer, onHeight: { answerHeight = $0 })
                        .frame(height: max(1, answerHeight))
                } else {
                    FormulaSummary(source:item.title).font(.title3.weight(.semibold))
                    MarkdownContentView(markdown: item.question, onHeight: { questionHeight = $0 })
                        .frame(height: max(1, questionHeight))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.05), lineWidth: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture { if !flipped { revealAnswer() } }
    }

    @ViewBuilder private func footer(_ item: PracticeItem) -> some View {
        VStack(spacing: 10) {
            if flipped {
                if item.answer.isEmpty {
                    Text("暂无参考答案，可在菜单补充答案或稍后处理。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    ForEach(ReviewConfidence.allCases) { choice in
                        Button {
                            grade(item, choice)
                        } label: {
                            VStack(spacing: 3) {
                                Image(systemName: symbol(choice)).font(.callout)
                                Text(choice.title).font(.caption.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .foregroundStyle(choiceColor(choice))
                            .background(choiceColor(choice).opacity(0.13), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(CatalogPressStyle())
                        .disabled(item.answer.isEmpty)
                    }
                }
                Button("作答记录（自评）") { evidence = true }
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Button { revealAnswer() } label: {
                    Text("显示答案")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accent)
                .controlSize(.large)
            }
            Button("稍后处理") { deferCurrent() }
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
    }

    private var completion: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 52))
                .foregroundStyle(AppTheme.accent)
            Text("本轮完成").font(.title2.bold())
            Text("稍后处理的题目仍保留在到期列表。")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let lastReviewed, let item = practice.items.first(where: { $0.id == lastReviewed }) {
                Button("撤销上次评分") {
                    practice.undo(item)
                    if practice.issue == nil {
                        currentID = lastReviewed
                        revealed = true
                        flipped = true
                        finished = false
                        self.lastReviewed = nil
                    }
                }
                .buttonStyle(.bordered)
            }
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ToolbarContentBuilder private func menu(_ item: PracticeItem) -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button("题目笔记", systemImage: "square.and.pencil") { notes = true }
                if item.kind != "toolbox"{Button("补充或修改参考答案", systemImage: "text.book.closed") { editingAnswer = true }}
                NavigationLink("历史作答") { ReviewHistoryView(item: item) }
                if flipped {
                    Button("隐藏答案") {
                        practice.reveal(false)
                        if practice.issue == nil { revealed = false; flipped = false }
                    }
                }
                Toggle("收藏", isOn: Binding(get: { item.favorite }, set: { value in
                    practice.update(item) { $0.favorite = value }
                    if practice.issue == nil { toast.show(value ? "已收藏" : "已取消收藏", icon: value ? "star.fill" : "star") }
                }))
                Toggle("错题", isOn: Binding(get: { item.mistake }, set: { value in practice.update(item) { $0.mistake = value } }))
                Toggle("安排复习", isOn: Binding(get: { item.scheduled }, set: { value in practice.update(item) { $0.scheduled = value } }))
                Button("撤销上次评分") {
                    if let lastReviewed, let previous = practice.items.first(where: { $0.id == lastReviewed }) {
                        practice.undo(previous)
                        if practice.issue == nil { currentID = lastReviewed; self.lastReviewed = nil; revealed = true; flipped = true }
                    }
                }
                .disabled(lastReviewed == nil)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    private func revealAnswer() {
        practice.reveal(true)
        guard practice.issue == nil else { return }
        revealed = true
        withAnimation { flipped = true }
    }

    private func grade(_ item: PracticeItem, _ choice: ReviewConfidence) {
        practice.grade(item, choice.rawValue)
        guard practice.issue == nil else { return }
        lastReviewed = item.id
        advanced()
    }

    private func deferCurrent() {
        practice.deferCurrent()
        guard practice.issue == nil else { return }
        advanced()
    }

    private func advanced() {
        revealed = false
        flipped = false
        if let next = practice.session?.current {
            currentID = next
        } else {
            finished = true
        }
    }

    private func tint(_ item: PracticeItem) -> Color {
        (item.kind == "knowledge" || item.kind == "toolbox") ? AppTheme.assistant : AppTheme.review
    }

    private func symbol(_ choice: ReviewConfidence) -> String {
        switch choice {
        case .forgotten: return "xmark.circle"
        case .uncertain: return "questionmark.circle"
        case .remembered: return "checkmark.circle"
        }
    }

    private func choiceColor(_ choice: ReviewConfidence) -> Color {
        switch choice {
        case .forgotten: return .red
        case .uncertain: return AppTheme.review
        case .remembered: return AppTheme.accent
        }
    }
}
