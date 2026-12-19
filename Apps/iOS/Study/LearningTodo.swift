import Foundation
import SwiftUI
import UIKit
import PracticeCore

struct LearningTodoLink: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case document, paper }
    var kind: Kind
    var title: String
    var detail: String?
    var location: LearningLocation?
    var runID: UUID?

    var isValid: Bool {
        switch kind {
        case .document:
            guard let location else { return false }
            return !location.courseID.isEmpty && !location.kind.isEmpty && !location.path.isEmpty && !location.title.isEmpty
        case .paper:
            return runID != nil
        }
    }

    var key: String {
        switch kind {
        case .document: return "document:" + (location?.key ?? "")
        case .paper: return "paper:" + (runID?.uuidString ?? "")
        }
    }

    static func document(_ location: LearningLocation, detail: String? = nil) -> Self {
        .init(kind: .document, title: location.title, detail: detail, location: location)
    }

    static func paper(_ run: WeeklyPracticeRun, detail: String? = nil) -> Self {
        .init(kind: .paper, title: run.kind.title + " " + run.day, detail: detail, runID: run.id)
    }

    @MainActor
    static func options(model: ReaderModel, weekly: WeeklyPracticeWorkspace) -> [Self] {
        var result: [Self] = []
        if let course = model.selected, let snapshot = model.snapshot {
            for document in snapshot.course.documents {
                let name = (document.path as NSString).lastPathComponent
                let stem = name.hasSuffix(".md") ? String(name.dropLast(3)) : name
                let title = stem.isEmpty ? document.path : stem
                let location = LearningLocation(courseKey: course.learningKey, courseID: course.id,
                                                kind: document.kind.rawValue, path: document.path, title: title)
                result.append(.document(location, detail: course.title))
            }
        }
        for run in weekly.runs where run.state == .ready && !run.visibleQuestions.isEmpty {
            result.append(.paper(run))
        }
        return result
    }
}

struct LearningTodoTask: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var title: String
    var repeatsDaily = false
    var createdAt = Date()
    var completedAt: Date?
    var link: LearningTodoLink?
}

@MainActor
final class LearningTodoStore: ObservableObject {
    @Published private(set) var tasks: [LearningTodoTask] = []
    @Published private(set) var issue: String?
    @Published private(set) var isReadOnly = false
    private let url: URL
    private let calendar: Calendar

    private struct Archive: Codable {
        var version = 1
        var tasks: [LearningTodoTask] = []
    }

    init(root: URL = URL.applicationSupportDirectory.appendingPathComponent("LearningReader/Todo"),
         calendar: Calendar = .current) {
        self.calendar = calendar
        url = root.appendingPathComponent("tasks.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let data = try Data(contentsOf: url)
            let archive = try JSONDecoder().decode(Archive.self, from: data)
            tasks = archive.tasks
            if archive.version != 1 {
                isReadOnly = true
                issue = "今日清单来自较新的版本，已停止写入以保护原文件。"
            }
        } catch {
            isReadOnly = true
            issue = "无法读取今日清单，已停止写入以保护原文件：" + error.localizedDescription
        }
    }

    func active(on date: Date = Date()) -> [LearningTodoTask] {
        tasks.filter { task in
            if task.repeatsDaily { return !isCompleted(task, on: date) }
            return task.completedAt == nil
        }
    }

    func completed(on date: Date = Date()) -> [LearningTodoTask] {
        tasks.filter { task in
            guard let completedAt = task.completedAt else { return false }
            return calendar.isDate(completedAt, inSameDayAs: date)
        }
    }

    func isCompleted(_ task: LearningTodoTask, on date: Date = Date()) -> Bool {
        guard let completedAt = task.completedAt else { return false }
        if task.repeatsDaily { return calendar.isDate(completedAt, inSameDayAs: date) }
        return true
    }

    @discardableResult
    func add(title: String, repeatsDaily: Bool = false, link: LearningTodoLink? = nil, now: Date = Date()) -> Bool {
        guard !isReadOnly else { return false }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return false }
        let validLink = link?.isValid == true ? link : nil
        let task = LearningTodoTask(title: title, repeatsDaily: repeatsDaily, createdAt: now, link: validLink)
        tasks.insert(task, at: 0)
        guard save() else {
            tasks.removeAll { $0.id == task.id }
            return false
        }
        return true
    }

    func toggle(_ id: UUID, now: Date = Date()) {
        guard !isReadOnly else { return }
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        let previous = tasks
        tasks[index].completedAt = isCompleted(tasks[index], on: now) ? nil : now
        if !save() { tasks = previous }
    }

    func rename(_ id: UUID, title: String) {
        guard !isReadOnly else { return }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        let previous = tasks
        tasks[index].title = title
        if !save() { tasks = previous }
    }

    func setRepeats(_ id: UUID, _ repeatsDaily: Bool) {
        guard !isReadOnly else { return }
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        let previous = tasks
        tasks[index].repeatsDaily = repeatsDaily
        if !save() { tasks = previous }
    }

    func setLink(_ id: UUID, _ link: LearningTodoLink?) {
        guard !isReadOnly else { return }
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        guard link == nil || link?.isValid == true else { return }
        let previous = tasks
        tasks[index].link = link
        if !save() { tasks = previous }
    }

    func delete(_ id: UUID) {
        guard !isReadOnly else { return }
        let previous = tasks
        tasks.removeAll { $0.id == id }
        if !save() { tasks = previous }
    }

    @discardableResult
    private func save() -> Bool {
        guard !isReadOnly else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(Archive(tasks: tasks))
            try data.write(to: url, options: .atomic)
            issue = nil
            return true
        } catch {
            issue = "无法保存今日清单：" + error.localizedDescription
            return false
        }
    }
}

struct LearningTodoView: View {
    var linkOptions: [LearningTodoLink] = []
    var focusDraftOnAppear = false
    var onOpen: ((LearningTodoLink) -> Void)? = nil
    @EnvironmentObject private var store: LearningTodoStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var draft = ""
    @State private var repeatsDaily = false
    @State private var draftLink: LearningTodoLink?
    @State private var now = Date()
    @State private var editing: LearningTodoTask?
    @State private var editTitle = ""
    @FocusState private var adding: Bool

    private var active: [LearningTodoTask] { store.active(on: now) }
    private var completed: [LearningTodoTask] { store.completed(on: now) }

    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    TextField("添加任务，例如：复习昨天的错题", text: $draft)
                        .focused($adding)
                        .submitLabel(.done)
                        .onSubmit(add)
                    Button("添加任务", systemImage: "plus.circle.fill", action: add)
                        .labelStyle(.iconOnly)
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isReadOnly)
                }
                Toggle("每天重复", isOn: $repeatsDaily)
                    .disabled(store.isReadOnly)
                if !linkOptions.isEmpty {
                    Menu {
                        Button("不关联", systemImage: "xmark.circle") { draftLink = nil }
                        ForEach(linkOptions, id: \.key) { option in
                            Button((draftLink?.key == option.key ? "✓ " : "") + option.title,
                                   systemImage: option.kind == .paper ? "doc.richtext" : "doc.text") {
                                draftLink = option
                            }
                        }
                    } label: {
                        LabeledContent("关联学习内容", value: draftLink?.title ?? "不关联")
                    }
                    .disabled(store.isReadOnly)
                }
            } footer: {
                Text(linkOptions.isEmpty
                     ? "每天重复的任务第二天会重新出现；一次性任务没做完会自动留在清单里。"
                     : "每天重复的任务第二天会重新出现；关联课程内容后，点任务标题可直接打开对应文件。")
            }

            if store.isReadOnly {
                Section {
                    Label("今日清单为只读，已停止写入以保护原文件。", systemImage: "lock")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                if active.isEmpty {
                    Text(completed.isEmpty ? "今天还没有任务。先写一件最想完成的事。" : "今天的任务都完成了。")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(active) { task in
                        if store.isReadOnly {
                            todoRow(task)
                        } else {
                            activeRow(task)
                        }
                    }
                }
            } header: {
                Text(active.isEmpty ? "待办" : "待办（\(active.count)）")
            }

            if !completed.isEmpty {
                Section("已完成（\(completed.count)）") {
                    ForEach(completed) { task in
                        if store.isReadOnly {
                            todoRow(task)
                        } else {
                            completedRow(task)
                        }
                    }
                }
            }

            if let issue = store.issue {
                Section {
                    Text(issue).font(.caption).foregroundStyle(AppTheme.dangerText)
                }
            }
        }
        .appSettingsChrome()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("今日清单")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            now = Date()
            if focusDraftOnAppear { adding = true }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { now = Date() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            now = Date()
        }
        .alert("编辑任务", isPresented: Binding(get: { editing != nil },
                                                set: { if !$0 { editing = nil } })) {
            TextField("任务内容", text: $editTitle)
            Button("取消", role: .cancel) { editing = nil }
            Button("保存") {
                if let task = editing { store.rename(task.id, title: editTitle) }
                editing = nil
            }
        }
    }

    private func activeRow(_ task: LearningTodoTask) -> some View {
        todoRow(task)
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button("删除", systemImage: "trash", role: .destructive) {
                    remove(task)
                }
            }
            .contextMenu {
                Button("编辑", systemImage: "pencil") {
                    beginEditing(task)
                }
                Button(task.repeatsDaily ? "改为一次性" : "每天重复",
                       systemImage: task.repeatsDaily ? "arrow.clockwise" : "repeat") {
                    updateRepeat(task)
                }
                if !linkOptions.isEmpty {
                    Menu("关联学习内容", systemImage: "link") {
                        Button("不关联", systemImage: "xmark.circle") { store.setLink(task.id, nil) }
                        ForEach(linkOptions, id: \.key) { option in
                            Button((task.link?.key == option.key ? "✓ " : "") + option.title,
                                   systemImage: option.kind == .paper ? "doc.richtext" : "doc.text") {
                                store.setLink(task.id, option)
                            }
                        }
                    }
                }
                Button("删除", systemImage: "trash", role: .destructive) {
                    remove(task)
                }
            }
    }

    private func completedRow(_ task: LearningTodoTask) -> some View {
        todoRow(task)
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button("删除", systemImage: "trash", role: .destructive) {
                    remove(task)
                }
            }
    }

    private func todoRow(_ task: LearningTodoTask) -> some View {
        let done = store.isCompleted(task, on: now)
        return HStack(spacing: 12) {
            Button {
                toggle(task)
            } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(done ? AppTheme.accentText : Color.secondary)
                    .symbolEffect(.bounce, value: reduceMotion ? false : done)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(store.isReadOnly)
            .accessibilityLabel(done ? "恢复 \(task.title)" : "完成 \(task.title)")
            .accessibilityValue(task.repeatsDaily ? "每天重复" : "")

            Button {
                if let link = task.link, let onOpen {
                    onOpen(link)
                } else {
                    toggle(task)
                }
            } label: {
                HStack(spacing: 8) {
                    Text(task.title)
                        .font(.body)
                        .foregroundStyle(done ? Color.secondary : Color.primary)
                        .strikethrough(done, color: .secondary)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    if let link = task.link {
                        Image(systemName: onOpen == nil ? "link" : "arrow.up.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("关联 \(link.title)")
                    }
                    if task.repeatsDaily {
                        Text("每天")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(store.isReadOnly && task.link == nil)
        }
    }

    private func toggle(_ task: LearningTodoTask) {
        let date = Date()
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25, extraBounce: 0.08)) {
            store.toggle(task.id, now: date)
            now = date
        }
    }

    private func add() {
        guard store.add(title: draft, repeatsDaily: repeatsDaily, link: draftLink) else { return }
        draft = ""
        repeatsDaily = false
        draftLink = nil
        adding = true
    }

    private func remove(_ task: LearningTodoTask) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
            store.delete(task.id)
        }
    }

    private func updateRepeat(_ task: LearningTodoTask) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
            store.setRepeats(task.id, !task.repeatsDaily)
        }
    }

    private func beginEditing(_ task: LearningTodoTask) {
        editTitle = task.title
        editing = task
    }
}
