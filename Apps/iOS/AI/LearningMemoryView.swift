import AICore
import LearningCore
import SwiftUI
import UniformTypeIdentifiers

struct LearningMemoryView: View {
    @EnvironmentObject private var workspace: AIWorkspace
    @EnvironmentObject private var model: ReaderModel
    @State private var onboarding = false
    @State private var editingProfile = false
    @State private var editingContext: ExplanationContext?
    @State private var editingNote: LearnerNote?
    @State private var addingNote = false
    @State private var editingGlobal = false
    @State private var importingText = false
    @State private var confirmingClear = false
    @State private var issue: String?

    private var memory: LearningMemory { workspace.learningMemory }
    private var kinds: [LearnerNoteKind] {
        LearnerNoteKind.allCases.filter { !memory.notes(kind: $0).isEmpty }
    }

    private func profileTitle(_ profile: LearnerProfile) -> String {
        var parts: [String] = []
        if let identity = profile.identity { parts.append(identity.title) }
        if !profile.fieldOfStudy.isEmpty { parts.append(profile.fieldOfStudy) }
        return parts.isEmpty ? "学习画像" : parts.joined(separator: " · ")
    }

    var body: some View {
        List {
            Section {
                if let profile = memory.profile, profile.hasContent {
                    Button { editingProfile = true } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(profileTitle(profile))
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.primary)
                            if !profile.purposes.isEmpty {
                                Text(profile.purposes.map(\.title).joined(separator: "、"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let instruction = profile.instruction {
                                Text(instruction)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Button("建立学习画像", systemImage: "person.crop.circle.badge.plus") { editingProfile = true }
                }
            } header: {
                Text("学习画像")
            } footer: {
                Text("身份、学习目的和讲解详略会加入所有 AI 讲解的默认背景；具体课程或主题的偏好会优先于这里。")
            }

            Section {
                Picker("基础提示词", selection: Binding(
                    get: { workspace.explanationMode },
                    set: { workspace.useExplanationMode($0) })) {
                    ForEach(ExplanationPromptMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                if workspace.explanationMode == .custom {
                    NavigationLink("编辑自定义提示词") { AIPromptEditor() }
                }
                Toggle("讲解时参考学习档案", isOn: Binding(
                    get: { memory.useInExplanations },
                    set: { value in
                        var updated = memory
                        updated.useInExplanations = value
                        workspace.saveLearningMemory(updated)
                    }))
            } header: {
                Text("讲解方式")
            } footer: {
                Text("系统提示词使用知序维护的规范；自定义提示词使用你编辑的内容。学习档案会在此基础上调整讲法。")
            }

            Section {
                ForEach(memory.contexts) { context in
                    Button { editingContext = context } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(context.scopeTitle).foregroundStyle(.primary)
                            Text(context.goals.map(\.title).joined(separator: "、"))
                                .font(.caption).foregroundStyle(.secondary)
                            Text(context.detail.title + "（" + context.hint.title + "）")
                                .font(.caption2).foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button("删除", role: .destructive) { workspace.deleteLearningContext(context.id) }
                    }
                }
                Button("添加课程或主题", systemImage: "plus") { editingContext = ExplanationContext() }
                Button("打开引导设置", systemImage: "sparkles") { onboarding = true }
                if let global = memory.validatedInstructions {
                    Button("编辑通用偏好") { editingGlobal = true }
                        .font(.callout)
                    Text(global).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                } else {
                    Button("添加通用偏好") { editingGlobal = true }
                }
            } header: {
                Text("讲解偏好")
            } footer: {
                Text("按课程与主题分别记住讲解方式；匹配不到时使用通用偏好。")
            }

            Section {
                Button("从我的一段描述整理", systemImage: "text.quote") { importingText = true }
                Button {
                    Task { await workspace.consolidateLearningMemory(force: true) }
                } label: {
                    HStack {
                        Label("根据近期学习记录整理", systemImage: "sparkles")
                        Spacer()
                        if workspace.consolidatingMemory { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(workspace.consolidatingMemory)
            } header: {
                Text("添加学习证据")
            } footer: {
                Text("可以描述自己的学习情况，或导入一段文档，再由知序提炼成带适用条件的观察。")
            }

            if kinds.isEmpty {
                Section("学习证据") {
                    ContentUnavailableView("还没有学习证据",
                                           systemImage: "person.text.rectangle",
                                           description: Text("讲解、练习、英语作答与自评会在每日整理后变成可参考的观察。"))
                    Button("手动添加一条", systemImage: "plus") { addingNote = true }
                }
            } else {
                ForEach(kinds, id: \.self) { kind in
                    Section(kind.title) {
                        ForEach(memory.notes(kind: kind)) { note in
                            Button { editingNote = note } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(note.summary)
                                        .font(.callout)
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.leading)
                                    if let conditions = note.conditions, !conditions.isEmpty {
                                        Text("条件：" + conditions)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    if let detail = note.detail, !detail.isEmpty {
                                        Text(detail)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .multilineTextAlignment(.leading)
                                    }
                                    HStack(spacing: 8) {
                                        if !note.scopeTitle.isEmpty {
                                            Text(note.scopeTitle).font(.caption2).foregroundStyle(.secondary)
                                        }
                                        if note.occurrences > 1 {
                                            Text("出现 \(note.occurrences) 次").font(.caption2).foregroundStyle(.tertiary)
                                        }
                                        if note.paused {
                                            Text("已暂缓").font(.caption2).foregroundStyle(.tertiary)
                                        } else if note.origin == .extracted {
                                            Text(note.confidence.title).font(.caption2).foregroundStyle(.tertiary)
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button("删除", role: .destructive) { workspace.deleteLearnerNote(note.id) }
                                Button(note.paused ? "恢复" : "暂缓") {
                                    var updated = note
                                    updated.paused.toggle()
                                    workspace.updateLearnerNote(updated)
                                }
                                .tint(AppTheme.warningText)
                            }
                        }
                    }
                }
                Section {
                    Button("手动添加一条", systemImage: "plus") { addingNote = true }
                }
            }

            Section {
                Toggle("练习与复习记录", isOn: Binding(
                    get: { memory.collectPractice },
                    set: { value in
                        var updated = memory
                        updated.collectPractice = value
                        workspace.saveLearningMemory(updated)
                    }))
                Toggle("英语作答记录", isOn: Binding(
                    get: { memory.collectEnglish },
                    set: { value in
                        var updated = memory
                        updated.collectEnglish = value
                        workspace.saveLearningMemory(updated)
                    }))
                Toggle("题目自评", isOn: Binding(
                    get: { memory.collectAssessments },
                    set: { value in
                        var updated = memory
                        updated.collectAssessments = value
                        workspace.saveLearningMemory(updated)
                    }))
                Toggle("讲解记录", isOn: Binding(
                    get: { memory.collectExplanations },
                    set: { value in
                        var updated = memory
                        updated.collectExplanations = value
                        workspace.saveLearningMemory(updated)
                    }))
                NavigationLink {
                    LearningMemoryExcludedCoursesView()
                } label: {
                    LabeledContent("不采集的课程", value: memory.excludedCourseIDs.isEmpty ? "无" : "\(memory.excludedCourseIDs.count) 门")
                }
            } header: {
                Text("采集范围")
            } footer: {
                Text("关闭后，对应来源不会进入每日整理；已存在的观察仍可单独暂缓或删除。")
            }

            Section {
                Toggle("每天自动整理", isOn: Binding(
                    get: { memory.autoConsolidate },
                    set: { value in
                        var updated = memory
                        updated.autoConsolidate = value
                        workspace.saveLearningMemory(updated)
                    }))
                Button("清空学习档案", role: .destructive) { confirmingClear = true }
            } header: {
                Text("每日整理")
            } footer: {
                if let date = memory.lastConsolidatedAt {
                    Text("上次整理：" + date.formatted(date: .abbreviated, time: .shortened) + "。每天最多整理一次，使用最近的讲解、练习与作答记录。")
                } else {
                    Text("每天最多整理一次，使用最近的讲解、练习与作答记录，避免反复消耗 token。")
                }
            }

            if let issue { Text(issue).font(.footnote).foregroundStyle(AppTheme.dangerText) }
        }
        .appSettingsChrome()
        .navigationTitle("学习档案")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $onboarding) {
            LearningMemoryOnboardingView(courses: model.library.sources)
        }
        .fullScreenCover(isPresented: $editingProfile) {
            LearnerProfileOnboardingView(initial: workspace.learningMemory.profile)
        }
        .sheet(item: $editingContext) { context in
            LearningContextEditor(context: context)
        }
        .sheet(item: $editingNote) { note in
            LearnerNoteEditor(note: note) { workspace.updateLearnerNote($0) }
        }
        .sheet(isPresented: $addingNote) {
            LearnerNoteEditor(note: LearnerNote(kind: .conceptGap, summary: "")) { note in
                guard !note.summary.isEmpty else { return }
                workspace.addLearnerNote(note)
            }
        }
        .sheet(isPresented: $editingGlobal) { LearningGlobalNoteEditor() }
        .sheet(isPresented: $importingText) { LearningTextImportView() }
        .confirmationDialog("清空学习档案？", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("清空", role: .destructive) { workspace.clearLearningMemory() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会删除本机保存的学习画像、讲解偏好与学习证据，不影响讲解记录和课程内容。")
        }
    }
}

private struct LearningGlobalNoteEditor: View {
    @EnvironmentObject private var workspace: AIWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text).frame(minHeight: 200)
                    Text("只写所有课程都适用的偏好；具体课程请用「讲解偏好」。").font(.caption).foregroundStyle(.secondary)
                }
            }
            .appSettingsChrome()
            .navigationTitle("通用偏好")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save() } }
            }
            .onAppear { text = workspace.learningMemory.instructions }
        }
    }

    private func save() {
        var memory = workspace.learningMemory
        memory.instructions = text
        workspace.saveLearningMemory(memory)
        dismiss()
    }
}

private enum ExplanationCourseStyle: String, CaseIterable {
    case standard = "常规／含推导"
    case humanities = "人文社科"
}

private struct LearningContextEditor: View {
    @EnvironmentObject private var workspace: AIWorkspace
    @EnvironmentObject private var model: ReaderModel
    @Environment(\.dismiss) private var dismiss
    @State var context: ExplanationContext
    @State private var issue: String?
    private var style: Binding<ExplanationCourseStyle> {
        Binding(get: { context.humanitiesFocus == nil ? .standard : .humanities }, set: { value in
            context.humanitiesFocus = value == .humanities ? [.concepts] : nil
        })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("范围") {
                    Picker("课程", selection: $context.courseID) {
                        Text("所有课程").tag(Optional<String>.none)
                        ForEach(model.library.sources) { source in
                            Text(source.title).tag(Optional(source.id))
                        }
                    }
                    .onChange(of: context.courseID) { _, value in
                        context.courseName = model.library.sources.first { $0.id == value }?.title ?? "所有课程"
                    }
                    AssistantTextInput(title: "主题或关键词（可留空）", text: $context.topic)
                }
                Section("最近在做什么") {
                    ForEach(ExplanationGoal.allCases, id: \.self) { goal in
                        Toggle(goal.title, isOn: Binding(
                            get: { context.goals.contains(goal) },
                            set: { included in
                                if included { context.goals.append(goal) }
                                else { context.goals.removeAll { $0 == goal } }
                            }))
                    }
                }
                Section("讲解方式") {
                    Picker("课程类型", selection: style) {
                        ForEach(ExplanationCourseStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Picker(context.humanitiesFocus == nil ? "推导程度" : "讲解深度", selection: $context.detail) {
                        ForEach(ExplanationDetail.allCases, id: \.self) {
                            Text(context.humanitiesFocus == nil ? $0.title : $0.humanitiesTitle).tag($0)
                        }
                    }
                    if context.humanitiesFocus != nil {
                        ForEach(ExplanationHumanitiesFocus.allCases, id: \.self) { option in
                            Toggle(option.title, isOn: Binding(
                                get: { context.humanitiesFocus?.contains(option) == true },
                                set: { value in
                                    let selected = Set(context.humanitiesFocus ?? [])
                                    context.humanitiesFocus = ExplanationHumanitiesFocus.allCases.filter {
                                        $0 == option ? value : selected.contains($0)
                                    }
                                }))
                        }
                    } else if context.approach != nil {
                        Picker("讲解从哪里开始", selection: $context.approach) {
                            ForEach(ExplanationApproach.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                        }
                    } else {
                        Picker("卡住时", selection: $context.hint) {
                            ForEach(ExplanationHint.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                    }
                }
                Section("补充") {
                    AssistantTextInput(title: context.humanitiesFocus == nil
                        ? "例如：先让我自己写一步" : "例如：优先比较容易混淆的表述", text: $context.note, lines: 2...5)
                }
                if context.editedInstruction != nil {
                    Section("自定义讲解偏好") {
                        TextEditor(text: Binding(get: { context.editedInstruction ?? "" }, set: { context.editedInstruction = $0 }))
                            .frame(minHeight: 175)
                        Button("恢复按选项生成") { context.editedInstruction = nil }
                    }
                }
                Button("保存场景") { save() }
                    .disabled(context.goals.isEmpty || context.humanitiesFocus?.isEmpty == true)
            }
            .appSettingsChrome()
            .navigationTitle("学习场景")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .alert("学习场景", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
                Button("好") { issue = nil }
            } message: { Text(issue ?? "") }
        }
    }

    private func save() {
        workspace.saveLearningContext(context)
        if let error = workspace.issue { issue = error } else { dismiss() }
    }
}


struct LearningMemoryOnboardingView: View {
    let courses: [CourseSource]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var workspace: AIWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0
    @State private var goals: Set<ExplanationGoal> = [.followClass]
    @State private var courseID: String?
    @State private var topic = ""
    @State private var level = ExplanationLevel.practicing
    @State private var detail = ExplanationDetail.keySteps
    @State private var hint = ExplanationHint.nudge
    @State private var note = ""
    @State private var approach: ExplanationApproach = .examples
    @State private var style = ExplanationCourseStyle.standard
    @State private var humanitiesFocus: Set<ExplanationHumanitiesFocus> = [.concepts]
    @State private var editedInstruction: String?
    @State private var issue: String?

    private var courseName: String { courses.first { $0.id == courseID }?.title ?? "所有课程" }
    private var questionPractice: Bool { goals.contains(.exam) || goals.contains(.homework) }
    private var orderedGoals: [ExplanationGoal] { ExplanationGoal.allCases.filter(goals.contains) }

    var body: some View {
        ZStack {
            AppTheme.settingsBackground.ignoresSafeArea()
            VStack(spacing: 0) {
                hero
                ScrollView {
                    stepContent
                        .frame(maxWidth: 560, alignment: .leading)
                        .padding(24)
                        .padding(.bottom, 20)
                }
                .id(step)
                .scrollDismissesKeyboard(.interactively)
                .animation(.snappy(duration: 0.28), value: step)
                footer
            }
        }
        .alert("学习档案", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("好") { issue = nil }
        } message: { Text(issue ?? "") }
    }

    private var hero: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [AppTheme.accent.opacity(0.38), AppTheme.assistant.opacity(0.24), AppTheme.settingsBackground],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle()
                    .fill(RadialGradient(colors: [AppTheme.accent.opacity(0.48), .clear], center: .center, startRadius: 8, endRadius: 180))
                    .frame(width: 320, height: 320)
                    .offset(x: CGFloat(sin(time * 0.32)) * 80 - 70, y: CGFloat(cos(time * 0.27)) * 46 - 40)
                Circle()
                    .fill(RadialGradient(colors: [AppTheme.assistant.opacity(0.4), .clear], center: .center, startRadius: 8, endRadius: 160))
                    .frame(width: 290, height: 290)
                    .offset(x: CGFloat(cos(time * 0.24)) * 96 + 120, y: CGFloat(sin(time * 0.36)) * 38 - 110)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("学习档案").font(.headline).foregroundStyle(AppTheme.homeInk.opacity(0.72))
                        Spacer()
                        Button("取消") { dismiss() }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(AppTheme.homeInk.opacity(0.72))
                    }
                    Text("让讲解跟上\n你正在做的事")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.homeInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("不同课程、不同目标，分开记住。")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.homeInk.opacity(0.7))
                    HStack(spacing: 6) {
                        ForEach(0..<4) { index in
                            Capsule()
                                .fill(index == step ? AppTheme.accent : AppTheme.homeInk.opacity(0.16))
                                .frame(width: index == step ? 22 : 7, height: 7)
                        }
                        Spacer()
                        Text("\(step + 1) / 4")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(AppTheme.homeInk.opacity(0.55))
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 24)
                .padding(.top, 58)
                .padding(.bottom, 26)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
        .frame(height: 370)
        .frame(maxWidth: .infinity)
        .clipped()
        .ignoresSafeArea(edges: .top)
    }

    @ViewBuilder private var stepContent: some View {
        switch step {
        case 0:
            VStack(alignment: .leading, spacing: 18) {
                stepTitle("最近在同时推进什么？", detail: "可以多选，知序会把这些目标一起考虑。")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 124), spacing: 10)], spacing: 10) {
                    ForEach(ExplanationGoal.allCases, id: \.self) { goal in
                        choiceCard(goal.title, selected: goals.contains(goal)) {
                            if goals.contains(goal) { goals.remove(goal) } else { goals.insert(goal) }
                        }
                    }
                }
            }
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)))
        case 1:
            VStack(alignment: .leading, spacing: 18) {
                stepTitle("先照顾哪门课？", detail: "之后可以在设置里为更多课程和主题分别添加场景。")
                VStack(spacing: 10) {
                    courseCard(nil, title: "所有课程", subtitle: "通用规则")
                    ForEach(courses) { source in
                        courseCard(source.id, title: source.title, subtitle: "这门课单独设置")
                    }
                }
                AssistantTextInput(title: "主题或关键词（可留空）", text: $topic)
                VStack(alignment: .leading, spacing: 8) {
                    Text("课程类型").font(.headline)
                    if dynamicTypeSize.isAccessibilitySize {
                        stylePicker.pickerStyle(.menu)
                    } else {
                        stylePicker.pickerStyle(.segmented)
                    }
                }
            }
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)))
        case 2:
            VStack(alignment: .leading, spacing: 18) {
                stepTitle(style == .humanities ? "希望怎么讲这门课？" : questionPractice ? "解题讲到哪一步？" : "希望展开多少细节？",
                          detail: style == .humanities ? "先选讲解深度，再选择对你有帮助的方式。"
                          : goals.contains(.foundation) ? "可以先从定义和例子开始。" : "选一个最接近你当前需要的节奏。")
                Text("你现在对这块内容的熟悉程度").font(.headline)
                VStack(spacing: 10) {
                    ForEach(ExplanationLevel.allCases, id: \.self) { value in
                        choiceRow(value.title, selected: level == value) { level = value }
                    }
                }
                VStack(spacing: 10) {
                    ForEach(ExplanationDetail.allCases, id: \.self) { value in
                        choiceRow(style == .humanities ? value.humanitiesTitle : value.title, selected: detail == value) { detail = value }
                    }
                }
                Text(style == .humanities ? "讲解重点（可多选）" : questionPractice ? "卡住时怎么帮你？" : "新概念从哪里讲起？")
                    .font(.headline).padding(.top, 6)
                VStack(spacing: 10) {
                    if style == .humanities {
                        ForEach(ExplanationHumanitiesFocus.allCases, id: \.self) { option in
                            choiceRow(option.title, selected: humanitiesFocus.contains(option)) {
                                if humanitiesFocus.contains(option) { humanitiesFocus.remove(option) }
                                else { humanitiesFocus.insert(option) }
                            }
                        }
                    } else if questionPractice {
                        ForEach(ExplanationHint.allCases, id: \.self) { value in
                            choiceRow(value.title, selected: hint == value) { hint = value }
                        }
                    } else {
                        ForEach(ExplanationApproach.allCases, id: \.self) { value in
                            choiceRow(value.title, selected: approach == value) { approach = value }
                        }
                    }
                }
            }
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)))
        default:
            VStack(alignment: .leading, spacing: 18) {
                stepTitle("这样就记住了", detail: "之后打开「讲一讲」时会自动带上这组偏好。")
                VStack(alignment: .leading, spacing: 10) {
                    summaryRow("范围", value: topic.isEmpty ? courseName : courseName + "：" + topic)
                    summaryRow("目标", value: orderedGoals.map(\.title).joined(separator: "、"))
                    summaryRow("基础", value: level.title)
                    if style == .humanities {
                        summaryRow("深度", value: detail.humanitiesTitle)
                        summaryRow("重点", value: ExplanationHumanitiesFocus.allCases.filter(humanitiesFocus.contains).map(\.title).joined(separator: "、"))
                    } else {
                        summaryRow("推导", value: detail.title)
                        summaryRow(questionPractice ? "卡住时" : "开头", value: questionPractice ? hint.title : approach.title)
                    }
                }
                .padding(16)
                .background(AppTheme.homeSurface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusSecondaryCard, style: .continuous))
                if let editedInstruction {
                    TextEditor(text: Binding(get: { self.editedInstruction ?? editedInstruction }, set: { self.editedInstruction = $0 }))
                        .frame(minHeight: 185)
                        .scrollContentBackground(.hidden)
                        .padding(10).background(AppTheme.homeSurface, in: .rect(cornerRadius: StudyAppearance.radiusSmallCard))
                        .accessibilityLabel("讲解偏好")
                    Button("恢复按选项生成") { self.editedInstruction = nil }
                } else {
                    AssistantTextInput(title: "补充偏好（可留空）", text: $note, lines: 2...5)
                    Text(contextPreview.instruction).font(.callout).foregroundStyle(.secondary)
                    Button("编辑这份偏好", systemImage: "pencil") { editedInstruction = contextPreview.instruction }
                }
            }
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)))
        }
    }

    private var stylePicker: some View {
        Picker("课程类型", selection: $style) {
            ForEach(ExplanationCourseStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if step > 0 {
                Button("上一步") {
                    withAnimation(.snappy(duration: 0.25)) { step -= 1 }
                }
                .buttonStyle(SecondaryFillButtonStyle())
            }
            Button {
                if step == 3 { save() }
                else { withAnimation(.snappy(duration: 0.25)) { step += 1 } }
            } label: {
                Text(step == 3 ? "保存并开启" : "继续").frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryFillButtonStyle())
            .disabled((step == 0 && goals.isEmpty) || (step == 2 && style == .humanities && humanitiesFocus.isEmpty))
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    private func stepTitle(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.title2.bold())
            Text(detail).font(.callout).foregroundStyle(.secondary)
        }
    }

    private func choiceCard(_ title: String, symbol: String? = nil, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.footnote.weight(.semibold))
                        .frame(width: 18)
                }
                Text(title).font(.subheadline.weight(.medium))
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark.circle.fill") }
            }
            .foregroundStyle(selected ? AppTheme.accentText : .primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? AppTheme.accent.opacity(0.12) : AppTheme.homeSurface,
                        in: RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func choiceRow(_ title: String, subtitle: String? = nil, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.body)
                    if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? AppTheme.accentText : .secondary)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .background(selected ? AppTheme.accent.opacity(0.10) : AppTheme.homeSurface,
                        in: RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func courseCard(_ id: String?, title: String, subtitle: String) -> some View {
        choiceRow(title, subtitle: subtitle, selected: courseID == id) { courseID = id }
    }

    private func summaryRow(_ title: String, value: String) -> some View {
        HStack(alignment: .top) {
            Text(title).font(.caption).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
            Text(value).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var contextPreview: ExplanationContext {
        ExplanationContext(courseID: courseID, courseName: courseName,
                           topic: topic.trimmingCharacters(in: .whitespacesAndNewlines),
                           goals: orderedGoals, detail: detail, hint: hint,
                           note: note.trimmingCharacters(in: .whitespacesAndNewlines),
                           approach: questionPractice ? nil : approach, editedInstruction: editedInstruction,
                           humanitiesFocus: style == .humanities ? ExplanationHumanitiesFocus.allCases.filter(humanitiesFocus.contains) : nil)
    }

    private func save() {
        guard !goals.isEmpty else { return }
        let context = contextPreview
        workspace.saveLearningContext(context)
        if let error = workspace.issue { issue = error } else { dismiss() }
    }
}

private struct LearnerNoteEditor: View {
    @State var note: LearnerNote
    let onSave: (LearnerNote) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var summary: String
    @State private var detail: String
    @State private var courseName: String
    @State private var topic: String
    @State private var conditions: String

    init(note: LearnerNote, onSave: @escaping (LearnerNote) -> Void) {
        _note = State(initialValue: note)
        _summary = State(initialValue: note.summary)
        _detail = State(initialValue: note.detail ?? "")
        _courseName = State(initialValue: note.courseName ?? "")
        _topic = State(initialValue: note.topic ?? "")
        _conditions = State(initialValue: note.conditions ?? "")
        self.onSave = onSave
    }

    private var trimmedSummary: String { summary.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("类型", selection: $note.kind) {
                        ForEach(LearnerNoteKind.allCases, id: \.self) { kind in
                            Label(kind.title, systemImage: kind.symbol).tag(kind)
                        }
                    }
                    TextField("一句话观察", text: $summary, axis: .vertical)
                        .lineLimit(1...3)
                } header: {
                    Text("观察")
                } footer: {
                    Text("写你在学习里反复出现的做法或卡点，例如「换元前不先看区间端点」。")
                }
                Section("适用条件（可选）") {
                    TextField("例如：中等难度阅读题、仅限本周练习", text: $conditions, axis: .vertical)
                        .lineLimit(1...3)
                }
                Section("依据（可选）") {
                    TextField("这条观察来自哪次讲解或作答", text: $detail, axis: .vertical)
                        .lineLimit(2...4)
                }
                Section("适用范围（可选）") {
                    TextField("课程名称", text: $courseName)
                    TextField("主题或关键词", text: $topic)
                }
                if note.origin == .extracted {
                    Section {
                        Picker("可信度", selection: $note.confidence) {
                            ForEach([LearnerNote.Confidence.provisional, .confirmed], id: \.self) { value in
                                Text(value.title).tag(value)
                            }
                        }
                    }
                }
            }
            .appSettingsChrome()
            .navigationTitle(note.summary.isEmpty ? "添加观察" : "编辑观察")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        var updated = note
                        updated.summary = trimmedSummary
                        updated.detail = detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : detail
                        updated.courseName = courseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : courseName
                        updated.topic = topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : topic
                        updated.conditions = conditions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : conditions
                        onSave(updated)
                        dismiss()
                    }
                    .disabled(trimmedSummary.isEmpty)
                }
            }
        }
    }
}

struct LearningTextImportView: View {
    @EnvironmentObject private var workspace: AIWorkspace
    @EnvironmentObject private var toast: ToastCenter
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var importing = false
    @State private var readingFile = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 220)
                        .textInputAutocapitalization(.never)
                } header: {
                    Text("描述或粘贴一段内容")
                } footer: {
                    Text("例如：我最近在准备英语阅读，作者目的题在中等难度文章里比较稳，但一上难度就容易只凭关键词判断；词汇搭配还没复习完，暂时先不要把它当成薄弱点。")
                }
                Section {
                    Button("从文件导入", systemImage: "folder") { readingFile = true }
                }
                if importing {
                    Section { ProgressView("正在提炼") }
                }
                if let issue = workspace.issue {
                    Text(issue).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .appSettingsChrome()
            .navigationTitle("整理学习档案")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("提炼") { Task { await importText() } }
                        .disabled(importing || text.trimmingCharacters(in: .whitespacesAndNewlines).count < 12)
                }
            }
            .fileImporter(isPresented: $readingFile, allowedContentTypes: [.plainText, UTType(filenameExtension: "md") ?? .plainText]) { result in
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let data = try Data(contentsOf: url)
                    text = String(decoding: data, as: UTF8.self)
                } catch { workspace.issue = error.localizedDescription }
            }
        }
    }

    private func importText() async {
        importing = true
        defer { importing = false }
        let id = UUID()
        let input = text
        let started = AssistantBackgroundTasks.shared.start(
            .init(kind: .learningMemory, id: id),
            detail: "整理学习档案",
            input: .learningMemory(text: input)
        ) { [workspace] in
            try await workspace.runLearningImportTask(id: id, text: input)
        }
        if started {
            toast.show("已开始整理，可在任务中查看", icon: "sparkles")
            dismiss()
        } else {
            workspace.issue = "已有一个整理任务在运行。"
        }
    }
}

struct LearningMemoryExcludedCoursesView: View {
    @EnvironmentObject private var workspace: AIWorkspace
    @EnvironmentObject private var model: ReaderModel

    var body: some View {
        List {
            Section {
                ForEach(model.library.sources) { source in
                    Toggle(source.title, isOn: Binding(
                        get: { workspace.learningMemory.excludedCourseIDs.contains(source.id) },
                        set: { excluded in
                            var memory = workspace.learningMemory
                            if excluded {
                                if !memory.excludedCourseIDs.contains(source.id) {
                                    memory.excludedCourseIDs.append(source.id)
                                }
                            } else {
                                memory.excludedCourseIDs.removeAll { $0 == source.id }
                            }
                            workspace.saveLearningMemory(memory)
                        }))
                }
            } footer: {
                Text("关闭的课程不会把练习、自评或讲解记录用于每日整理。")
            }
        }
        .appSettingsChrome()
        .navigationTitle("不采集的课程")
        .navigationBarTitleDisplayMode(.inline)
    }
}


struct LearnerProfileOnboardingView: View {
    var initial: LearnerProfile?
    var isFirstRun = false
    var onFinish: (() -> Void)?
    @EnvironmentObject private var workspace: AIWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0
    @State private var identity: LearnerIdentity?
    @State private var fieldOfStudy: String
    @State private var purposes: Set<ExplanationGoal>
    @State private var focus: String
    @State private var detail: LearnerDetail
    @State private var note: String
    @State private var issue: String?
    @State private var confirmsRemove = false

    init(initial: LearnerProfile? = nil, isFirstRun: Bool = false, onFinish: (() -> Void)? = nil) {
        self.initial = initial
        self.isFirstRun = isFirstRun
        self.onFinish = onFinish
        let profile = initial ?? LearnerProfile()
        _identity = State(initialValue: profile.identity)
        _fieldOfStudy = State(initialValue: profile.fieldOfStudy)
        _purposes = State(initialValue: Set(profile.purposes))
        _focus = State(initialValue: profile.focus)
        _detail = State(initialValue: profile.detail)
        _note = State(initialValue: profile.note)
    }

    private var draftProfile: LearnerProfile {
        LearnerProfile(identity: identity, fieldOfStudy: fieldOfStudy,
                       purposes: ExplanationGoal.allCases.filter(purposes.contains),
                       focus: focus, detail: detail, note: note)
    }

    var body: some View {
        ZStack {
            AppTheme.settingsBackground.ignoresSafeArea()
            VStack(spacing: 0) {
                hero
                ScrollView {
                    stepContent
                        .frame(maxWidth: 560, alignment: .leading)
                        .padding(24)
                        .padding(.bottom, 20)
                }
                .id(step)
                .scrollDismissesKeyboard(.interactively)
                .animation(.snappy(duration: 0.28), value: step)
                footer
            }
        }
        .alert("学习画像", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("好") { issue = nil }
        } message: { Text(issue ?? "") }
        .confirmationDialog("移除学习画像？", isPresented: $confirmsRemove, titleVisibility: .visible) {
            Button("移除学习画像", role: .destructive) { removeProfile() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只会删除这里填写的身份、目的与偏好，不影响其他学习档案。")
        }
    }

    private var hero: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("学习画像").font(.subheadline.weight(.semibold)).foregroundStyle(AppTheme.homeInk.opacity(0.72))
                    Spacer()
                    Button(isFirstRun ? "跳过" : "取消") { leave() }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AppTheme.homeInk.opacity(0.76))
                        .accessibilityHint(isFirstRun ? "先不建立画像，以后可以在设置中填写" : "放弃修改")
                }
                Text(isFirstRun ? "先认识一下你" : "更新学习画像")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(AppTheme.homeInk)
                    .fixedSize(horizontal: false, vertical: true)
                Text(isFirstRun ? "回答几道小问题，让 AI 更懂你的学习阶段与目标。" : "修改后会用于之后的 AI 讲解。")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.homeInk.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    ForEach(0..<3) { index in
                        Capsule()
                            .fill(index == step ? AppTheme.accent : AppTheme.homeInk.opacity(0.16))
                            .frame(width: index == step ? 22 : 7, height: 7)
                    }
                    Spacer()
                    Text("\(step + 1) / 3")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(AppTheme.homeInk.opacity(0.55))
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 24)
            .padding(.top, 56)
            .padding(.bottom, 22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .background {
                ZStack(alignment: .bottomLeading) {
                    LinearGradient(colors: [AppTheme.accent.opacity(0.34), AppTheme.assistant.opacity(0.22), AppTheme.settingsBackground],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Circle()
                        .fill(RadialGradient(colors: [AppTheme.accent.opacity(0.42), .clear], center: .center, startRadius: 8, endRadius: 170))
                        .frame(width: 300, height: 300)
                        .offset(x: CGFloat(sin(time * 0.32)) * 76 - 70, y: CGFloat(cos(time * 0.27)) * 44 - 54)
                    Circle()
                        .fill(RadialGradient(colors: [AppTheme.assistant.opacity(0.38), .clear], center: .center, startRadius: 8, endRadius: 150))
                        .frame(width: 270, height: 270)
                        .offset(x: CGFloat(cos(time * 0.24)) * 90 + 120, y: CGFloat(sin(time * 0.36)) * 36 - 108)
                    LinearGradient(stops: [.init(color: .clear, location: 0.45),
                                           .init(color: AppTheme.settingsBackground, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .ignoresSafeArea(edges: .top)
            }
        }
        .frame(height: 212)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var stepContent: some View {
        switch step {
        case 0:
            VStack(alignment: .leading, spacing: 18) {
                stepTitle("你现在处于哪个学习阶段？", detail: "AI 会据此决定从哪里讲起，以及默认举什么样的例子。")
                VStack(spacing: 10) {
                    ForEach(LearnerIdentity.allCases, id: \.self) { value in
                        choiceRow(value.title, selected: identity == value) {
                            identity = identity == value ? nil : value
                        }
                    }
                }
                AssistantTextInput(title: "专业、方向或常学内容（可留空）", text: $fieldOfStudy)
            }
            .transition(stepTransition)
        case 1:
            VStack(alignment: .leading, spacing: 18) {
                stepTitle("你用知序主要在忙什么？", detail: "可以多选；之后还能为不同课程单独设置讲解方式。")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 124), spacing: 10)], spacing: 10) {
                    ForEach(ExplanationGoal.allCases, id: \.self) { goal in
                        choiceCard(goal.title, symbol: goal.symbol, selected: purposes.contains(goal)) {
                            if purposes.contains(goal) { purposes.remove(goal) } else { purposes.insert(goal) }
                        }
                    }
                }
                AssistantTextInput(title: "最近在学的课程或主题（可留空）", text: $focus)
            }
            .transition(stepTransition)
        default:
            VStack(alignment: .leading, spacing: 18) {
                stepTitle("希望 AI 讲得多细？", detail: "这是所有课程的默认方式；具体课程或主题的偏好会覆盖它。")
                VStack(spacing: 10) {
                    ForEach(LearnerDetail.allCases, id: \.self) { value in
                        choiceRow(value.title, subtitle: value.summary, selected: detail == value) { detail = value }
                    }
                }
                AssistantTextInput(title: "还有什么希望 AI 知道的？（可留空）", text: $note, lines: 2...5)
                VStack(alignment: .leading, spacing: 8) {
                    Text("会加入提示词的内容")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(draftProfile.instruction ?? "还没有填写内容。可以返回补充，或点右上角跳过。")
                        .font(.callout)
                        .foregroundStyle(draftProfile.instruction == nil ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(15)
                .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous)
                        .strokeBorder(StudyAppearance.separator, lineWidth: 1)
                }
                if !isFirstRun, initial?.hasContent == true {
                    Button("移除学习画像", role: .destructive) { confirmsRemove = true }
                        .font(.footnote)
                        .padding(.top, 2)
                }
            }
            .transition(stepTransition)
        }
    }

    private var stepTransition: AnyTransition {
        .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .move(edge: .leading).combined(with: .opacity))
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if step > 0 {
                Button("上一步") {
                    withAnimation(.snappy(duration: 0.25)) { step -= 1 }
                }
                .buttonStyle(SecondaryFillButtonStyle())
            }
            Button {
                if step == 2 { save() }
                else { withAnimation(.snappy(duration: 0.25)) { step += 1 } }
            } label: {
                Text(step == 2 ? (isFirstRun ? "保存并开启" : "保存") : "继续")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryFillButtonStyle())
            .disabled(step == 2 && !draftProfile.hasContent)
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    private func stepTitle(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.title2.bold())
            Text(detail).font(.callout).foregroundStyle(.secondary)
        }
    }

    private func choiceCard(_ title: String, symbol: String? = nil, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.footnote.weight(.semibold))
                        .frame(width: 18)
                }
                Text(title).font(.subheadline.weight(.medium))
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark.circle.fill") }
            }
            .foregroundStyle(selected ? AppTheme.accentText : .primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? AppTheme.accent.opacity(0.12) : AppTheme.surface,
                        in: RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous)
                    .strokeBorder(selected ? AppTheme.accentText.opacity(0.45) : StudyAppearance.separator, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func choiceRow(_ title: String, subtitle: String? = nil, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.body)
                    if let subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? AppTheme.accentText : .secondary)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .background(selected ? AppTheme.accent.opacity(0.10) : AppTheme.surface,
                        in: RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: StudyAppearance.radiusNested, style: .continuous)
                    .strokeBorder(selected ? AppTheme.accentText.opacity(0.45) : StudyAppearance.separator, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func leave() {
        if isFirstRun { onFinish?() } else { dismiss() }
    }

    private func save() {
        let profile = draftProfile
        guard profile.hasContent else { return }
        var memory = workspace.learningMemory
        memory.profile = profile
        workspace.saveLearningMemory(memory)
        if let issue = workspace.issue { self.issue = issue; return }
        if isFirstRun { onFinish?() } else { dismiss() }
    }

    private func removeProfile() {
        var memory = workspace.learningMemory
        memory.profile = nil
        workspace.saveLearningMemory(memory)
        if let issue = workspace.issue { self.issue = issue; return }
        dismiss()
    }
}
