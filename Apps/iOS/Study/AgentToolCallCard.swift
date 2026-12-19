import SwiftUI
import AICore

enum AgentTimelineStatus {
    case done, denied, error, active, approval
}

struct AgentTimelineRow<Content: View>: View {
    let status: AgentTimelineStatus
    let showsLine: Bool
    var topPadding: CGFloat = 0
    let content: () -> Content

    init(status: AgentTimelineStatus, showsLine: Bool, topPadding: CGFloat = 0,
         @ViewBuilder content: @escaping () -> Content) {
        self.status = status
        self.showsLine = showsLine
        self.topPadding = topPadding
        self.content = content
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack(alignment: .top) {
                if showsLine {
                    Rectangle()
                        .fill(StudyAppearance.separator)
                        .frame(width: 1.5)
                        .padding(.top, 25)
                        .accessibilityHidden(true)
                }
                AgentTimelineDot(status: status)
            }
            .frame(width: 22)
            .padding(.top, topPadding)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, showsLine ? 10 : 0)
        }
    }
}

private struct AgentTimelineDot: View {
    let status: AgentTimelineStatus

    var body: some View {
        ZStack {
            Circle().fill(background).frame(width: 22, height: 22)
            switch status {
            case .active:
                ProgressView()
                    .controlSize(.mini)
                    .tint(AppTheme.accentText)
            default:
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(foreground)
            }
        }
    }

    private var background: Color {
        switch status {
        case .done, .active: return AppTheme.accentSurface
        case .denied, .approval: return AppTheme.warningSurface
        case .error: return AppTheme.dangerSurface
        }
    }

    private var foreground: Color {
        switch status {
        case .done, .active: return AppTheme.accentText
        case .denied, .approval: return AppTheme.warningText
        case .error: return AppTheme.dangerText
        }
    }

    private var symbol: String {
        switch status {
        case .done: return "checkmark"
        case .denied, .approval: return "hand.raised.fill"
        case .error: return "exclamationmark"
        case .active: return "ellipsis"
        }
    }
}

struct AgentTimelineStepRow: View {
    let step: AgentStep
    let showsLine: Bool
    @State private var expanded = false

    var body: some View {
        AgentTimelineRow(status: status, showsLine: showsLine) {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(.snappy(duration: 0.22)) { expanded.toggle() }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(AgentTimelineText.title(for: step))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if let tag = statusTag {
                                Text(tag)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(status == .error ? AppTheme.dangerText : AppTheme.warningText)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(status == .error ? AppTheme.dangerSurface : AppTheme.warningSurface,
                                                in: Capsule())
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .rotationEffect(.degrees(expanded ? 90 : 0))
                        }
                        if let subtitle = AgentTimelineText.subtitle(for: step) {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(expanded ? nil : 2)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(accessibilityText))
                .accessibilityHint(Text(expanded ? "收起参数与结果" : "展开参数与结果"))
                if expanded {
                    detailView
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    private var status: AgentTimelineStatus {
        switch step.kind {
        case .error: return .error
        case .denied: return .denied
        default: return .done
        }
    }

    private var statusTag: String? {
        switch step.kind {
        case .denied: return "已拒绝"
        case .error:
            if step.title == "修复工具调用" { return "自动修复" }
            if step.detail.contains("未执行") || step.detail.contains("未运行") { return "已跳过" }
            return "未完成"
        default: return nil
        }
    }

    private var accessibilityText: String {
        [AgentTimelineText.title(for: step), AgentTimelineText.subtitle(for: step), statusTag]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: "，")
    }

    private var detailView: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !step.arguments.isEmpty {
                Text("参数")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(prettyArguments)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.04),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            Text("结果")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(step.detail)
                .font(.caption)
                .textSelection(.enabled)
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            HStack {
                Spacer(minLength: 0)
                ShareLink(item: step.detail) {
                    Label("分享结果", systemImage: "square.and.arrow.up")
                        .font(.caption)
                }
            }
        }
    }

    private var prettyArguments: String {
        guard let data = try? JSONSerialization.data(withJSONObject: step.arguments,
                                                     options: [.prettyPrinted, .sortedKeys]) else {
            return step.arguments.map { "\($0.key)：\($0.value)" }.sorted().joined(separator: "\n")
        }
        return String(decoding: data, as: UTF8.self)
    }
}

struct AgentTimelineLiveRow: View {
    let title: String
    var detail: String? = nil
    var status: AgentTimelineStatus = .active
    let showsLine: Bool

    var body: some View {
        AgentTimelineRow(status: status, showsLine: showsLine) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}

struct AgentInlineApprovalCard: View {
    let operation: ApprovalOperation
    let onAllow: () -> Void
    let onDeny: () -> Void

    var body: some View {
        let scope = operation.scope
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(AppTheme.warningSurface)
                        .frame(width: 32, height: 32)
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppTheme.warningText)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(operation.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                    Text("写入前需要你确认一次")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 0) {
                scopeRow("目标", scope.target)
                scopeRow("操作", scope.action)
                scopeRow("影响", scope.impact)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            HStack(spacing: 8) {
                Button { onDeny() } label: {
                    Text("拒绝")
                }
                .buttonStyle(AgentApprovalButtonStyle(filled: false))
                Button { onAllow() } label: {
                    Text("允许一次")
                }
                .buttonStyle(AgentApprovalButtonStyle(filled: true))
            }
        }
        .padding(12)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(AppTheme.warningText.opacity(0.26), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.06), radius: 10, y: 4)
        .accessibilityElement(children: .contain)
    }

    private func scopeRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 30, alignment: .leading)
            Text(value)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.trailing)
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch operation.kind {
        case .create, .bulkCreate: return "plus.circle"
        case .modify: return "pencil"
        case .delete: return "trash"
        }
    }
}

private struct AgentApprovalButtonStyle: ButtonStyle {
    let filled: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(filled ? StudyAppearance.primaryForeground : Color.primary)
            .frame(minWidth: filled ? 0 : 88, maxWidth: filled ? .infinity : nil, minHeight: 44)
            .padding(.horizontal, filled ? 12 : 0)
            .background(filled ? StudyAppearance.primaryFill : AppTheme.surface,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                if !filled {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(StudyAppearance.separator, lineWidth: 1)
                }
            }
            .opacity(configuration.isPressed ? 0.82 : (isEnabled ? 1 : 0.45))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

enum AgentTimelineText {
    static func canonical(_ raw: String) -> String {
        AgentContentRequest.canonicalToolCall(.init(tool: raw)).tool
    }

    static func title(for step: AgentStep) -> String {
        switch canonical(step.title) {
        case "get_library_overview": return "查看资料库概览"
        case "list_courses": return "查看课程列表"
        case "list_files": return "列出课程文件"
        case "search_course":
            let query = trimmed(step.arguments["query"])
            return query.isEmpty ? "检索课程内容" : "检索「\(truncated(query, 24))」"
        case "read_file":
            let name = URL(fileURLWithPath: step.arguments["path"] ?? "").lastPathComponent
            return name.isEmpty ? "读取课程文件" : "读取 \(name)"
        case "list_user_data": return "检索学习资料"
        case "read_user_data": return "读取学习记录"
        case "list_local_pdfs": return "查看本地 PDF"
        case "read_pdf": return "读取 PDF 文本"
        case "create_content":
            switch (step.arguments["kind"] ?? "", step.arguments["destination"] ?? "") {
            case ("note", _): return "创建 AI 笔记"
            case ("exercise", "course"): return "创建课程习题"
            case ("exercise", _): return "创建待核验练习"
            case ("flashcard", _): return "创建待核验闪卡"
            case ("paper", _): return "创建英语试卷"
            default: return "创建内容"
            }
        case "stage_output": return "暂存生成内容"
        case "list_exercises": return "查看习题草稿"
        case "read_exercise": return "读取习题草稿"
        case "list_notes": return "查看 AI 笔记"
        case "search_notes": return "搜索 AI 笔记"
        case "read_note": return "读取 AI 笔记"
        case "update_note": return "修改 AI 笔记"
        case "append_note": return "追加 AI 笔记"
        case "delete_note": return "删除 AI 笔记"
        case "read_conversation_turn": return "读取此前会话"
        case "read_tool_result": return "重读工具结果"
        default: return step.title
        }
    }

    static func subtitle(for step: AgentStep) -> String? {
        let tool = canonical(step.title)
        let object = outputObject(step.detail)
        if step.kind == .denied {
            if let raw = object?["message"] as? String {
                let message = trimmed(raw)
                if !message.isEmpty { return truncated(message, 160) }
            }
            let text = trimmed(step.summary ?? step.detail)
            return text.isEmpty ? "未执行，内容已保留。" : truncated(text, 160)
        }
        if step.kind == .error {
            let text = trimmed(step.summary ?? step.detail)
            return text.isEmpty ? "操作未完成。" : truncated(text, 160)
        }
        if let raw = object?["summary"] as? String {
            let summary = trimmed(raw)
            if !summary.isEmpty { return truncated(summary, 160) }
        }
        if let raw = object?["message"] as? String {
            let summary = trimmed(raw)
            if !summary.isEmpty { return truncated(summary, 160) }
        }
        switch tool {
        case "get_library_overview": return "已确认课程与学习资料数量"
        case "list_courses": return totalText(step, unit: "门课程")
        case "list_files", "search_course": return totalText(step, unit: "项课程内容")
        case "list_user_data": return totalText(step, unit: "条学习资料")
        case "list_exercises": return totalText(step, unit: "道草稿")
        case "list_notes", "search_notes": return totalText(step, unit: "条笔记")
        case "read_file", "read_note", "read_user_data", "read_exercise", "read_pdf":
            return readSummary(object) ?? truncated(trimmed(step.summary), 160)
        case "update_note":
            let title = trimmed(object?["title"] as? String)
            return title.isEmpty ? "已更新笔记" : "已更新「\(title)」"
        case "append_note":
            let title = trimmed(object?["title"] as? String)
            return title.isEmpty ? "已追加笔记" : "已追加到「\(title)」"
        case "delete_note":
            let title = trimmed(object?["title"] as? String)
            return title.isEmpty ? "已删除笔记" : "已删除「\(title)」"
        default:
            let text = trimmed(step.summary)
            if text.isEmpty || text.hasPrefix("记录 ") { return nil }
            return truncated(text, 140)
        }
    }

    private static func totalText(_ step: AgentStep, unit: String) -> String? {
        if let object = outputObject(step.detail), let total = object["total"] as? Int {
            return "共 \(total) \(unit)"
        }
        let text = trimmed(step.summary)
        return text.isEmpty ? nil : truncated(text, 140)
    }

    private static func readSummary(_ object: [String: Any]?) -> String? {
        guard let object else { return nil }
        var parts: [String] = []
        if let title = object["title"] as? String {
            let clean = trimmed(title)
            if !clean.isEmpty {
                parts.append("「\(truncated(clean, 36))」")
            }
        }
        if let chars = object["totalCharacters"] {
            parts.append("\(chars) 字符")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func outputObject(_ text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let object = parsed as? [String: Any] else {
            return nil
        }
        return object
    }

    private static func trimmed(_ value: String?) -> String {
        value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func truncated(_ value: String, _ limit: Int) -> String {
        value.count > limit ? String(value.prefix(limit)) + "…" : value
    }
}

struct AgentToolCallCard:View {
    let step:AgentStep
    @State private var expanded=false
    var body:some View {
        DisclosureGroup(isExpanded:$expanded){
            VStack(alignment:.leading,spacing:10){
                if !step.arguments.isEmpty {
                    Text("参数").font(.caption.weight(.semibold))
                    Text(String(decoding:(try? JSONSerialization.data(withJSONObject:step.arguments,options:[.prettyPrinted,.sortedKeys])) ?? Data(),as:UTF8.self)).font(.caption.monospaced()).textSelection(.enabled)
                }
                Text("结果").font(.caption.weight(.semibold))
                Text(step.detail).font(.caption).textSelection(.enabled)
                ShareLink(item:step.detail){Label("分享结果",systemImage:"square.and.arrow.up").font(.caption)}
            }.padding(.top,8)
        } label: {
            HStack(spacing:8){
                Image(systemName:step.kind == .error ? "exclamationmark.triangle":step.kind == .denied ? "hand.raised":"checkmark.circle").foregroundStyle(step.kind == .error ? AppTheme.dangerText : step.kind == .denied ? AppTheme.warningText : AppTheme.accentText)
                VStack(alignment:.leading,spacing:3){
                    Text(step.title).font(.caption.weight(.semibold))
                    Text(step.summary ?? "查看详情").font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:StudyAppearance.radiusSmallCard,style:.continuous))
    }
}
