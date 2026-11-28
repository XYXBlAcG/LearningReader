import Foundation
import AICore
import PracticeCore
import LearningCore

enum PersonalReportPreset: String, CaseIterable, Identifiable, Equatable {
    case diagnose, plan, variants, classroom, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .diagnose: return "诊断薄弱点"
        case .plan: return "制定 7 天计划"
        case .variants: return "生成错题变式"
        case .classroom: return "课堂复盘"
        case .custom: return "自定义"
        }
    }
    var request: String {
        switch self {
        case .diagnose: return "请先诊断我的薄弱点：列出最可能的 3 个知识缺口或错误模式，每条引用证据编号；再按优先级说明下一步先学什么。证据不足时先提问。"
        case .plan: return "请基于证据制定未来 7 天的复习计划：每天 1–3 个具体任务，优先补最影响当前目标的缺口；任务要可执行，并说明完成标准。"
        case .variants: return "请针对我最常错的题型生成一组变式题，先给题目，再给答案与关键步骤；变式要改变条件或问法，不要只换数字。"
        case .classroom: return "请复盘我的课堂记录：区分老师强调、我没听懂、待核实的内容；给出补齐这些点的最小行动。"
        case .custom: return ""
        }
    }
}

struct PersonalReportOptions {
    var courseID: String?
    var preset: PersonalReportPreset = .diagnose
    var focus = ""
    var longReport = false
    var includeNotes = true
    var includeAIFull = false
    var includeClassroom = true
    var includePractice = true
}

enum PersonalReportFormat {
    case markdown, json
}

enum PersonalReportBuilder {
    static func markdown(courses: [CourseSource], studies: [StudyRecord], annotations: [CourseAnnotation], lessons: [ClassroomLesson], journal: LearningArchive, practice: [PracticeItem], options: PersonalReportOptions, now: Date = Date()) -> String {
        let titles = Dictionary(uniqueKeysWithValues: courses.map { ($0.id, $0.title) })
        let iso = ISO8601DateFormatter()
        let courseName: (String?) -> String = { id in id.flatMap { titles[$0] } ?? "未知课程" }
        let matches: (String?) -> Bool = { id in options.courseID == nil || id == options.courseID }
        var lines = ["# 知序学习诊断包", "", "- 生成时间：" + iso.string(from: now), "- 数据截止：" + iso.string(from: now), "- 范围：" + (options.courseID.flatMap { titles[$0] } ?? "全部课程"), "- 目的：" + options.preset.title, ""]
        if !options.focus.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines += ["## 我希望重点分析", "", options.focus, ""]
        }
        lines += ["## 学习概览", "", "- 课程：\(courses.count)", "- 已保存讲解：\(studies.count)", "- 笔记与高亮：\(annotations.count)", "- 课堂：\(lessons.count)", "- 阅读事件：\(journal.events.count)", "- 章节回顾：\(journal.chapters.count)", "- 到期复习（本机）：\(practice.filter { $0.scheduled && $0.card.due <= now }.count)", ""]
        let insight=LearningInsight.make(items:practice.filter{matches($0.source?.courseID)},now:now)
        if !insight.topics.isEmpty {
            lines += ["## 证据与下一步", "", "- 到期题目：\(insight.dueCount)", "- 薄弱题目：\(insight.weakCount)"]
            if let next=insight.next {
                lines += ["- 当前优先：\(next.title)", "- 该来源：\(next.total) 题；已复习 \(next.reviewed)；到期 \(next.due)；薄弱 \(next.weak)；可用证据 \(next.evidenceCount)"]
                if let hint=next.averageHintLevel {lines.append("- 平均提示层级：\(String(format:"%.1f",hint))")}
                if let independent=next.firstStepIndependentRate {lines.append("- 独立起手比例：\(Int(independent*100))%")}
            }
            lines.append("")
            if !insight.concepts.isEmpty {
                lines += ["## 概念证据", ""]
                for concept in insight.concepts.prefix(5) {
                    lines.append("- \(concept.title)：复习 \(concept.reviewCount) 次；证据 \(concept.evidenceCount) 次；薄弱 \(concept.weak) 次"+(concept.sourcePath.isEmpty ? "":"；来源 \(concept.sourcePath)"))
                }
                if let next=insight.nextConcept {lines.append("- 当前概念优先：\(next.title)")}
                lines.append("")
            }
        }
        if options.includePractice {
            let items = practice.filter { matches($0.source?.courseID) && ($0.mistake || $0.favorite || !$0.reviews.isEmpty || $0.scheduled) }.sorted { $0.card.due < $1.card.due }
            if !items.isEmpty {
                lines += ["## 练习与错误证据", ""]
                for (index, item) in items.enumerated() {
                    lines += ["### [P\(index + 1)] " + item.title, "", "- 课程：\(courseName(item.source?.courseID))", "- 来源：\(item.source?.path ?? "本地")", "- 错题：\(item.mistake)；收藏：\(item.favorite)；评分次数：\(item.reviews.count)", "- 下次复习：\(iso.string(from: item.card.due))", "", "题目：", item.question, ""]
                    if let review = item.reviews.last, let evidence = review.evidence {
                        lines += ["最近一次作答证据：独立起手 \(evidence.firstStepIndependent.map { $0 ? "是" : "否" } ?? "未知")；提示层级 \(evidence.hintLevel.map { String($0) } ?? "未知")；结论 \(evidence.resultCorrect.map { $0 ? "正确" : "错误" } ?? "未知")；证明 \(evidence.proofComplete.map { $0 ? "完整" : "不完整" } ?? "未知")；用时 \(evidence.minutes.map { String(format: "%.1f 分钟", $0) } ?? "未知")；卡点 \(evidence.error?.isEmpty == false ? evidence.error! : "未填写")。", ""]
                    }
                    if !item.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lines += ["个人笔记：\(item.notes)", ""] }
                }
            }
        }
        let questions = studies.filter { matches($0.source?.courseID) && ($0.versions.count > 1 || $0.versions.last?.status != .complete || $0.question.contains("?") || $0.question.contains("？")) }.sorted { $0.updatedAt > $1.updatedAt }
        if !questions.isEmpty {
            lines += ["## 我问过但可能还没解决的问题", ""]
            for (index, record) in questions.enumerated() {
                let version = record.versions.last
                lines += ["### [A\(index + 1)] " + record.title, "", "- 课程：\(courseName(record.source?.courseID))", "- 来源：\(record.source?.path ?? "本地")", "- 状态：\(version?.status.rawValue ?? "未知")；回答版本：\(record.versions.count)", "- 我的问题：\(record.question.prefix(400))", ""]
                if options.includeAIFull, let answer = version?.answer, !answer.isEmpty { lines += [answer, ""] }
                else if let answer = version?.answer, !answer.isEmpty { lines += ["上一版结论：\(String(answer.prefix(200)))…", ""] }
            }
        }
        if options.includeClassroom {
            let items = lessons.filter { matches($0.source?.courseID) }.sorted { $0.date > $1.date }
            if !items.isEmpty {
                lines += ["## 课堂证据", ""]
                for lesson in items {
                    let unresolved = lesson.drafts.last?.confirmed != true
                    lines += ["### " + lesson.title, "", "- 课程：\(courseName(lesson.source?.courseID))", "- 日期：\(iso.string(from: lesson.date))", "- 状态：\(unresolved ? "有未确认整理稿" : "已确认笔记")"]
                    if !lesson.combinedKeywords.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lines += ["- 关键词：\(lesson.combinedKeywords)"] }
                    if let draft = lesson.drafts.last { lines += ["", String(draft.text.prefix(options.longReport ? 1600 : 800)), ""] }
                }
            }
        }
        if options.includeNotes {
            let items = annotations.filter { matches($0.source.courseID) && !$0.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && isQuestionNote($0.note) }.sorted { $0.updatedAt > $1.updatedAt }
            if !items.isEmpty {
                lines += ["## 笔记中的疑问", ""]
                for (index, item) in items.enumerated() {
                    lines += ["### [N\(index + 1)] " + item.source.path, "", "- 课程：\(courseName(item.source.courseID))", "- 选文：\(item.quote)", "- 我的笔记：\(item.note)", ""]
                }
            }
        }
        lines += ["## 已知未知", "", "- 报告只代表本机已保存的数据，不代表完整学习历史。", "- 阅读事件不等于掌握；缺少评分证据时不要推断掌握程度。", "- 未关联课程、未完成回答、待核实引用仍需人工核对。", "", "## 请外部 AI 做什么", "", options.preset == .custom ? (options.focus.isEmpty ? "请先诊断我的薄弱点，再给出下一步计划。" : options.focus) : options.preset.request, ""]
        if options.longReport { lines += ["请输出一份详细长报告，包含：现状、证据分析、知识缺口、错误模式、优先级、7 天计划、练习题与答案、需要我补充的信息。", ""] }
        return lines.joined(separator: "\n")
    }

    static func json(courses: [CourseSource], studies: [StudyRecord], annotations: [CourseAnnotation], lessons: [ClassroomLesson], journal: LearningArchive, practice: [PracticeItem], options: PersonalReportOptions, now: Date = Date()) -> Data {
        let iso = ISO8601DateFormatter()
        let titles = Dictionary(uniqueKeysWithValues: courses.map { ($0.id, $0.title) })
        let matches: (String?) -> Bool = { id in options.courseID == nil || id == options.courseID }
        var root: [String: Any] = ["schema": 1, "generatedAt": iso.string(from: now), "cutoff": iso.string(from: now), "scope": options.courseID.flatMap { titles[$0] } ?? "all", "preset": options.preset.rawValue, "focus": options.focus, "longReport": options.longReport]
        root["overview"] = ["courses": courses.count, "studies": studies.count, "annotations": annotations.count, "classrooms": lessons.count, "readingEvents": journal.events.count, "chapterReviews": journal.chapters.count]
        if options.includePractice {
            root["practice"] = practice.filter { matches($0.source?.courseID) && ($0.mistake || $0.favorite || !$0.reviews.isEmpty || $0.scheduled) }.map { item in
                ["title": item.title, "question": item.question, "answer": item.answer, "mistake": item.mistake, "favorite": item.favorite, "reviews": item.reviews.count, "due": iso.string(from: item.card.due)]
            }
        }
        root["explanations"] = studies.filter { matches($0.source?.courseID) && ($0.versions.count > 1 || $0.versions.last?.status != .complete || $0.question.contains("?")) }.map { record in
            ["title": record.title, "question": record.question, "path": record.source?.path ?? "", "status": record.versions.last?.status.rawValue ?? "unknown", "versions": record.versions.count]
        }
        if options.includeClassroom {
            root["classrooms"] = lessons.filter { matches($0.source?.courseID) }.map { lesson in
                ["title": lesson.title, "date": iso.string(from: lesson.date), "keywords": lesson.combinedKeywords, "draft": String(lesson.drafts.last?.text.prefix(options.longReport ? 1600 : 800) ?? ""), "confirmed": lesson.drafts.last?.confirmed ?? false]
            }
        }
        if options.includeNotes {
            root["questionsInNotes"] = annotations.filter { matches($0.source.courseID) && !$0.note.isEmpty && isQuestionNote($0.note) }.map { item in
                ["path": item.source.path, "quote": item.quote, "note": item.note]
            }
        }
        root["knownUnknowns"] = ["报告只代表本机已保存数据", "阅读事件不等于掌握", "未关联课程与待核实引用需人工核对"]
        root["request"] = options.preset == .custom ? options.focus : options.preset.request
        return (try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    private static func isQuestionNote(_ value: String) -> Bool {
        ["?", "？", "没懂", "不懂", "为什么", "为何", "卡住", "不会", "待核实"].contains { value.localizedCaseInsensitiveContains($0) }
    }
}
