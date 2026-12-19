import SwiftUI
import LearningCore
import UniformTypeIdentifiers

@MainActor
enum EnglishPaperStore {
    static func save(_ paper: EnglishPaper, source: CourseSource, model: ReaderModel) async throws -> String {
        let markdown = try EnglishPaperGeneration.document(paper)
        let snapshot = try await model.agentSnapshot(courseID: source.id)
        guard let folder = snapshot.course.manifest.sections.first(where: { $0.kind == .exercise })?.path else {
            throw ReaderError.course("请先在课程清单里配置练习目录。")
        }
        let catalog = try await BackgroundWork.run { try EnglishPaper.catalog(in: snapshot.course) }
        guard !catalog.values.contains(where: { $0.id == paper.id }) else {
            throw ReaderError.course("这个试卷 ID 已经存在：\(paper.id)")
        }
        let path = [folder == "." ? "" : folder, "import-" + UUID().uuidString.lowercased() + ".md"]
            .filter { !$0.isEmpty }.joined(separator: "/")
        let target = try await model.agentCourseTarget(courseID: source.id, path: path)
        let publication = try await model.saveAgentCourseFile(target, markdown: markdown)
        if let issue = publication.refreshIssue { throw ReaderError.course(issue) }
        EnglishPaperDateStore.shared.record(paper.id, date: .now)
        return path
    }
}

struct EnglishPaperImportView: View {
    let source: CourseSource
    var onSaved: ((EnglishPaper) -> Void)? = nil

    @EnvironmentObject private var model: ReaderModel
    @EnvironmentObject private var toast: ToastCenter
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var parsed: EnglishPaper?
    @State private var course: IndexedCourse?
    @State private var courseRoot: URL?
    @State private var audioStatus: [String: String] = [:]
    @State private var pendingClip: EnglishPaper.AudioClip?
    @State private var showAudioImporter = false
    @State private var showPaperImporter = false
    @State private var issue: String?
    @State private var working = false

    private struct ClipEntry: Identifiable {
        let sectionTitle: String
        let clip: EnglishPaper.AudioClip
        var id: String { clip.id }
    }

    private var clips: [ClipEntry] {
        (parsed?.audioClips ?? []).map { ClipEntry(sectionTitle: $0.section.title, clip: $0.clip) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("粘贴试卷") {
                    TextEditor(text: $text)
                        .font(.system(.body, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .frame(minHeight: 220)
                        .studyInputSurface()
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityLabel("试卷 JSON 或 Markdown")
                    HStack {
                        Button("解析试卷", systemImage: "doc.text.magnifyingglass") { parse() }
                            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button("从文件读取", systemImage: "doc.badge.plus") { showPaperImporter = true }
                        Spacer()
                        Menu("插入模板", systemImage: "square.stack.3d.up") {
                            Button("CET-4 听力模板", systemImage: "headphones") { insertTemplate(.cet4) }
                            Button("CET-6 听力模板", systemImage: "headphones") { insertTemplate(.cet6) }
                        }
                    }
                    Text("支持 ```paper 题块、纯 JSON，或包含题块的 Markdown 文件。导入会补全缺失的解析、能力标签和评分量表；正确答案仍需在 JSON 中提供。")
                        .font(.caption).foregroundStyle(.secondary)
                }

                if let issue {
                    Section {
                        Text(issue).font(.callout).foregroundStyle(AppTheme.dangerText)
                    }
                }

                if let paper = parsed {
                    Section("试卷") {
                        LabeledContent("标题", value: paper.title)
                        LabeledContent("ID", value: paper.id)
                        LabeledContent("题目", value: "\(paper.questions.count) 题")
                        if let exam = paper.exam {
                            LabeledContent("考试", value: examTitle(exam))
                        }
                    }
                    Section("题组") {
                        ForEach(paper.sections) { section in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(section.title)
                                    Spacer()
                                    Text("\(section.items.count) 题")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                if section.isListening {
                                    Text("听力 \(section.audioClips.count) 段音频")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    if !clips.isEmpty {
                        Section("听力音频") {
                            ForEach(clips) { entry in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(entry.clip.title)
                                    Text(entry.sectionTitle).font(.caption).foregroundStyle(.secondary)
                                    HStack {
                                        Text(audioStatus[entry.clip.id] ?? "待绑定")
                                            .font(.caption)
                                            .foregroundStyle(audioStatus[entry.clip.id]?.hasPrefix("待") == true ? Color.secondary : AppTheme.accentText)
                                        Spacer()
                                        Button("选择音频…") {
                                            pendingClip = entry.clip
                                            showAudioImporter = true
                                        }
                                        .font(.caption)
                                    }
                                }
                            }
                            Text("本地音频只保存在这台设备；课程文件中的音频可在打开试卷时按路径读取。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Section {
                        Button {
                            save(paper)
                        } label: {
                            if working { ProgressView() }
                            else { Label("保存到 \(source.title)", systemImage: "square.and.arrow.down") }
                        }
                        .disabled(working)
                    } footer: {
                        Text("试卷会写入课程的练习目录，并立即刷新课程索引。")
                    }
                }
            }
            .navigationTitle("导入英语试卷")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { if let parsed { save(parsed) } }
                        .disabled(parsed == nil || working)
                }
            }
            .task {
                if let snapshot = try? await model.agentSnapshot(courseID: source.id) {
                    course = snapshot.course
                    courseRoot = snapshot.course.root
                    if let parsed { resolveAudio(parsed) }
                }
            }
            .fileImporter(isPresented: $showPaperImporter, allowedContentTypes: [.json, .plainText]) { result in
                switch result {
                case .success(let url):
                    do {
                        let access = url.startAccessingSecurityScopedResource()
                        defer { if access { url.stopAccessingSecurityScopedResource() } }
                        let value = try String(contentsOf: url, encoding: .utf8)
                        text = value
                        parse(value)
                    } catch { issue = error.localizedDescription }
                case .failure(let error):
                    if (error as NSError).code != NSUserCancelledError { issue = error.localizedDescription }
                }
            }
            .fileImporter(isPresented: $showAudioImporter, allowedContentTypes: [.audio]) { result in
                guard let clip = pendingClip, let paper = parsed else { pendingClip = nil; return }
                defer { pendingClip = nil }
                switch result {
                case .success(let url):
                    Task { @MainActor in
                        do {
                            _ = try await Task.detached(priority: .userInitiated) {
                                try EnglishAudioLibrary.shared.importAudio(from: url, paperID: paper.id, clipID: clip.id)
                            }.value
                            resolveAudio(paper)
                            toast.show("音频已绑定")
                        } catch { issue = error.localizedDescription }
                    }
                case .failure(let error):
                    if (error as NSError).code != NSUserCancelledError { issue = error.localizedDescription }
                }
            }
        }
    }

    private func parse(_ value: String? = nil) {
        let input = value ?? text
        do {
            let paper = try EnglishPaper.readForImport(markdown: input,
                loadMaterial: { path in
                    guard let course else { throw ReaderError.course("课程尚未读取完成，无法解析外部材料。") }
                    for candidate in materialCandidates(path, course: course) {
                        if let document = course.documents.first(where: { $0.path == candidate }) { return document.source }
                    }
                    throw ReaderError.course("找不到阅读材料：\(path)")
                },
                loadImage: { path in
                    guard let course else { throw ReaderError.course("课程尚未读取完成，无法解析外部材料。") }
                    for candidate in materialCandidates(path, course: course) {
                        if let url = try? CoursePath.file(candidate, in: course.root) {
                            return try Data(contentsOf: url)
                        }
                    }
                    throw ReaderError.course("找不到配图：\(path)")
                })
            guard let paper else { throw ReaderError.course("没有找到 ```paper 题块或 JSON 对象。") }
            parsed = paper
            issue = nil
            resolveAudio(paper)
        } catch {
            parsed = nil
            issue = error.localizedDescription
        }
    }

    private func materialCandidates(_ path: String, course: IndexedCourse) -> [String] {
        let folder = course.manifest.sections.first(where: { $0.kind == .exercise })?.path ?? ""
        guard folder != ".", !folder.isEmpty else { return [path] }
        return [path, folder + "/" + path]
    }

    private func resolveAudio(_ paper: EnglishPaper) {
        var status: [String: String] = [:]
        for entry in paper.audioClips {
            if EnglishAudioLibrary.shared.localURL(paperID: paper.id, clipID: entry.clip.id) != nil {
                status[entry.clip.id] = "已绑定本机音频"
            } else if let courseRoot,
                      EnglishAudioLibrary.shared.resolve(entry.clip, paperID: paper.id, courseRoot: courseRoot) != nil {
                status[entry.clip.id] = "已找到课程音频"
            } else {
                status[entry.clip.id] = "待绑定"
            }
        }
        audioStatus = status
    }

    private func insertTemplate(_ band: EnglishPaperCETTemplate.Band) {
        do {
            let value = try EnglishPaperCETTemplate.text(band)
            text = value
            parse(value)
        } catch { issue = error.localizedDescription }
    }

    private func save(_ paper: EnglishPaper) {
        guard !working else { return }
        working = true
        Task {
            defer { working = false }
            do {
                _ = try await EnglishPaperStore.save(paper, source: source, model: model)
                toast.show("英语试卷已导入")
                onSaved?(paper)
                dismiss()
            } catch { issue = error.localizedDescription }
        }
    }

    private func examTitle(_ exam: EnglishPaper.Exam) -> String {
        var parts: [String] = []
        switch exam.band {
        case .cet4: parts.append("CET-4")
        case .cet6: parts.append("CET-6")
        case .other: parts.append("其他考试")
        case nil: break
        }
        if let year = exam.year { parts.append(String(year)) }
        if let month = exam.month { parts.append("\(month) 月") }
        if let set = exam.set { parts.append(set) }
        return parts.isEmpty ? "未标注" : parts.joined(separator: " ")
    }
}

enum EnglishPaperCETTemplate {
    enum Band {
        case cet4, cet6
    }

    static func text(_ band: Band) throws -> String {
        let isCET4 = band == .cet4
        let title = isCET4 ? "CET-4 听力模板" : "CET-6 听力模板"
        let id = (isCET4 ? "cet4" : "cet6") + "-listening-template-" + UUID().uuidString.lowercased()
        let shapes: [(id: String, title: String, directions: String, count: Int, clip: String)] = isCET4 ? [
            ("listening-a", "Section A News Reports",
             "Directions: In this section, you will hear three news reports. At the end of each news report, you will hear two or three questions. Both the news report and the questions will be spoken only once. After you hear a question, you must choose the best answer from the four choices marked A), B), C) and D).",
             7, "新闻报道（3 篇）"),
            ("listening-b", "Section B Long Conversations",
             "Directions: In this section, you will hear two long conversations. At the end of each conversation, you will hear four questions. Both the conversation and the questions will be spoken only once. After you hear a question, you must choose the best answer from the four choices marked A), B), C) and D).",
             8, "长对话（2 篇）"),
            ("listening-c", "Section C Passages",
             "Directions: In this section, you will hear three passages. At the end of each passage, you will hear three or four questions. Both the passage and the questions will be spoken only once. After you hear a question, you must choose the best answer from the four choices marked A), B), C) and D).",
             10, "短文理解（3 篇）")
        ] : [
            ("listening-a", "Section A Long Conversations",
             "Directions: In this section, you will hear two long conversations. At the end of each conversation, you will hear four questions. Both the conversation and the questions will be spoken only once. After you hear a question, you must choose the best answer from the four choices marked A), B), C) and D).",
             8, "长对话（2 篇）"),
            ("listening-b", "Section B Passages",
             "Directions: In this section, you will hear two passages. At the end of each passage, you will hear three or four questions. Both the passage and the questions will be spoken only once. After you hear a question, you must choose the best answer from the four choices marked A), B), C) and D).",
             7, "短文理解（2 篇）"),
            ("listening-c", "Section C Lectures or Talks",
             "Directions: In this section, you will hear three lectures or talks. At the end of each lecture or talk, you will hear three or four questions. Both the lecture or talk and the questions will be spoken only once. After you hear a question, you must choose the best answer from the four choices marked A), B), C) and D).",
             10, "讲座或讲话（3 篇）")
        ]

        var number = 0
        var sections: [[String: Any]] = []
        for shape in shapes {
            var items: [[String: Any]] = []
            var questionIDs: [String] = []
            for _ in 0..<shape.count {
                number += 1
                let questionID = String(format: "q%02d", number)
                questionIDs.append(questionID)
                items.append([
                    "id": questionID,
                    "kind": "singleChoice",
                    "prompt": "第 \(number) 题：请粘贴题干。",
                    "points": 1,
                    "skills": ["listening"],
                    "choices": [
                        ["id": "a", "label": "A", "text": "待填写选项"],
                        ["id": "b", "label": "B", "text": "待填写选项"],
                        ["id": "c", "label": "C", "text": "待填写选项"],
                        ["id": "d", "label": "D", "text": "待填写选项"]
                    ],
                    "correctChoiceID": "a",
                    "explanation": "导入题目，请核对答案与解析。"
                ])
            }
            sections.append([
                "id": shape.id,
                "title": shape.title,
                "instructions": shape.directions,
                "kind": "listening",
                "items": items,
                "audio": [[
                    "id": shape.id + "-audio",
                    "title": shape.clip,
                    "questionIDs": questionIDs
                ]],
                "playback": [
                    "limit": "once",
                    "allowPause": true,
                    "allowSeek": false,
                    "transcript": "afterSubmit"
                ]
            ])
        }

        let object: [String: Any] = [
            "schemaVersion": 1,
            "id": id,
            "revision": 1,
            "title": title,
            "mode": "exam",
            "exam": ["band": isCET4 ? "cet4" : "cet6", "set": "模板"],
            "instructions": "听力部分。音频只播放一次；请先作答，结束后统一交卷。",
            "sections": sections,
            "parts": [[
                "id": "listening",
                "title": "听力",
                "sectionIDs": shapes.map(\.id),
                "minutes": isCET4 ? 25 : 30
            ]]
        ]
        let data = try JSONSerialization.data(withJSONObject: object,
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return "```paper\n" + String(decoding: data, as: UTF8.self) + "\n```\n"
    }
}
