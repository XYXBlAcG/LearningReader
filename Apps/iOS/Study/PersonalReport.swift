import Foundation
import AICore
import PracticeCore
import LearningCore

struct PersonalReportOptions {
    var courseID: String?
    var includeOverview = true
    var includeNotes = true
    var includeAISummary = true
    var includeAIFull = false
    var includeClassroom = true
    var includePractice = false
    var includeUsage = false
    var includeAttachments = false
    var goals = ""
}

enum PersonalReportFormat {
    case markdown, json
}

enum PersonalReportBuilder {
    static func markdown(courses: [CourseSource], studies: [StudyRecord], annotations: [CourseAnnotation], lessons: [ClassroomLesson], journal: LearningArchive, practice: [PracticeItem], usage: AIUsageLedger, options: PersonalReportOptions, now: Date = Date()) -> String {
        let titles = Dictionary(uniqueKeysWithValues: courses.map { ($0.id, $0.title) })
        let iso = ISO8601DateFormatter()
        let courseName: (String?) -> String = { id in id.flatMap { titles[$0] } ?? "未知课程" }
        let matches: (String?) -> Bool = { id in options.courseID == nil || id == options.courseID }
        var lines = ["# 知序个人学习报告", "", "- 生成时间：" + iso.string(from: now), "- 数据截止：" + iso.string(from: now), "- 范围：" + (options.courseID.flatMap { titles[$0] } ?? "全部课程"), ""]
        if !options.goals.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines += ["## 学习目标与当前需求", "", options.goals, ""]
        }
        if options.includeOverview {
            lines += ["## 学习概览", "", "- 课程：\(courses.count)", "- 已保存讲解：\(studies.count)", "- 笔记与高亮：\(annotations.count)", "- 课堂：\(lessons.count)", "- 阅读事件：\(journal.events.count)", "- 章节回顾：\(journal.chapters.count)"]
            let due = practice.filter { $0.scheduled && $0.card.due <= now }.count
            lines += ["- 到期复习（本机）：\(due)", ""]
        }
        if options.includeNotes {
            let items = annotations.filter { matches($0.source.courseID) }.sorted { $0.updatedAt > $1.updatedAt }
            if !items.isEmpty {
                lines += ["## 笔记与高亮", ""]
                for item in items {
                    lines += ["### " + (item.note.isEmpty ? item.quote : item.note), "", "- 课程：\(courseName(item.source.courseID))", "- 位置：\(item.source.path)", "- 选文：\(item.quote)", "- 更新时间：\(iso.string(from: item.updatedAt))", ""]
                }
            }
        }
        if options.includeAISummary || options.includeAIFull {
            let items = studies.filter { matches($0.source?.courseID) }.sorted { $0.updatedAt > $1.updatedAt }
            if !items.isEmpty {
                lines += ["## AI 讲解", ""]
                for record in items {
                    guard let version = record.versions.last(where: { !$0.answer.isEmpty }) else { continue }
                    lines += ["### " + record.title, "", "- 课程：\(courseName(record.source?.courseID))", "- 来源：\(record.source?.path ?? "本地")", "- 模型：\(version.model)", "- 时间：\(iso.string(from: record.updatedAt))", ""]
                    if options.includeAIFull {
                        lines += [version.answer, ""]
                    } else if options.includeAISummary {
                        lines += [String(version.answer.prefix(500)) + (version.answer.count > 500 ? "…" : ""), ""]
                    }
                }
            }
        }
        if options.includeClassroom {
            let items = lessons.filter { matches($0.source?.courseID) }.sorted { $0.date > $1.date }
            if !items.isEmpty {
                lines += ["## 课堂", ""]
                for lesson in items {
                    lines += ["### " + lesson.title, "", "- 课程：\(courseName(lesson.source?.courseID))", "- 日期：\(iso.string(from: lesson.date))"]
                    if !lesson.keywords.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lines += ["- 关键词：\(lesson.keywords)"] }
                    if options.includeAttachments, !lesson.attachments.isEmpty { lines += ["- 资料：\(lesson.attachments.map(\.name).joined(separator: "、"))"] }
                    if let draft = lesson.drafts.last {
                        lines += ["", draft.confirmed ? "已确认笔记：" : "整理草稿：", "", draft.text, ""]
                    } else { lines += [""] }
                }
            }
        }
        if options.includePractice {
            let items = practice.filter { matches($0.source?.courseID) }.sorted { $0.card.due < $1.card.due }
            if !items.isEmpty {
                lines += ["## 练习与复习", ""]
                for item in items {
                    lines += ["### " + item.title, "", "- 课程：\(courseName(item.source?.courseID))", "- 来源：\(item.source?.path ?? "本地")", "- 收藏：\(item.favorite)；错题：\(item.mistake)；已复习：\(item.reviews.count) 次", "- 下次复习：\(iso.string(from: item.card.due))", "", item.question, ""]
                }
            }
        }
        if options.includeUsage {
            let start = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: now)) ?? now
            lines += ["## AI 用量（本机）", "", "- 本月费用：$" + String(format: "%.4f", usage.total(since: start, until: now)), "- 记录数：\(usage.entries.count)", ""]
        }
        lines += ["## 已知未知", "", "- 报告只代表本机已保存的数据，不代表完整学习历史。", "- 阅读事件不等于掌握；缺少评分证据时不要推断掌握程度。", "- 未关联课程、未完成回答、待核实引用仍需人工核对。", "", "## 给分析模型的说明", "", "这是知序导出的个人学习材料。请先阅读数据截止时间和范围；需要更多信息时直接提问，不要从阅读次数或时长推断掌握程度，也不要补造不存在的来源。", ""]
        return lines.joined(separator: "\n")
    }

    static func json(courses: [CourseSource], studies: [StudyRecord], annotations: [CourseAnnotation], lessons: [ClassroomLesson], journal: LearningArchive, practice: [PracticeItem], usage: AIUsageLedger, options: PersonalReportOptions, now: Date = Date()) -> Data {
        let iso = ISO8601DateFormatter()
        let titles = Dictionary(uniqueKeysWithValues: courses.map { ($0.id, $0.title) })
        let matches: (String?) -> Bool = { id in options.courseID == nil || id == options.courseID }
        var root: [String: Any] = ["schema": 1, "generatedAt": iso.string(from: now), "cutoff": iso.string(from: now), "scope": options.courseID.flatMap { titles[$0] } ?? "all", "goals": options.goals]
        if options.includeOverview {
            root["overview"] = ["courses": courses.count, "studies": studies.count, "annotations": annotations.count, "classrooms": lessons.count, "readingEvents": journal.events.count, "chapterReviews": journal.chapters.count, "duePractice": practice.filter { $0.scheduled && $0.card.due <= now }.count]
        }
        if options.includeNotes {
            root["notes"] = annotations.filter { matches($0.source.courseID) }.map { item in
                ["course": titles[item.source.courseID] ?? "未知课程", "path": item.source.path, "quote": item.quote, "note": item.note, "updatedAt": iso.string(from: item.updatedAt)]
            }
        }
        if options.includeAISummary || options.includeAIFull {
            root["explanations"] = studies.filter { matches($0.source?.courseID) }.compactMap { record -> [String: Any]? in
                guard let version = record.versions.last(where: { !$0.answer.isEmpty }) else { return nil }
                return ["title": record.title, "course": titles[record.source?.courseID ?? ""] ?? "未知课程", "path": record.source?.path ?? "", "model": version.model, "updatedAt": iso.string(from: record.updatedAt), "answer": options.includeAIFull ? version.answer : String(version.answer.prefix(500))]
            }
        }
        if options.includeClassroom {
            root["classrooms"] = lessons.filter { matches($0.source?.courseID) }.map { lesson in
                ["title": lesson.title, "course": titles[lesson.source?.courseID ?? ""] ?? "未知课程", "date": iso.string(from: lesson.date), "keywords": lesson.keywords, "draft": lesson.drafts.last?.text ?? "", "confirmed": lesson.drafts.last?.confirmed ?? false, "attachments": options.includeAttachments ? lesson.attachments.map(\.name) : []]
            }
        }
        if options.includePractice {
            root["practice"] = practice.filter { matches($0.source?.courseID) }.map { item in
                ["title": item.title, "question": item.question, "answer": item.answer, "favorite": item.favorite, "mistake": item.mistake, "reviews": item.reviews.count, "due": iso.string(from: item.card.due)]
            }
        }
        if options.includeUsage {
            let start = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: now)) ?? now
            root["usage"] = ["monthlyCost": usage.total(since: start, until: now), "entries": usage.entries.count]
        }
        root["knownUnknowns"] = ["报告只代表本机已保存数据", "阅读事件不等于掌握", "未关联课程与待核实引用需人工核对"]
        return (try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }
}
