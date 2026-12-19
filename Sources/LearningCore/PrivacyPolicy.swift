import Foundation

public enum LegalDocumentKind: String, Identifiable, CaseIterable, Sendable {
    case terms, privacy

    public var id: Self { self }

    public var title: String {
        switch self {
        case .terms: "测试服务条款"
        case .privacy: "隐私政策"
        }
    }
}

public struct LegalDocumentSection: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let paragraphs: [String]
    public let bullets: [String]

    public init(id: String, title: String, paragraphs: [String] = [], bullets: [String] = []) {
        self.id = id
        self.title = title
        self.paragraphs = paragraphs
        self.bullets = bullets
    }
}

public struct LegalDocument: Identifiable, Equatable, Sendable {
    public let kind: LegalDocumentKind
    public let title: String
    public let subtitle: String
    public let effectiveDate: String
    public let sections: [LegalDocumentSection]

    public var id: LegalDocumentKind { kind }

    public init(kind: LegalDocumentKind, title: String, subtitle: String, effectiveDate: String,
                sections: [LegalDocumentSection]) {
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.effectiveDate = effectiveDate
        self.sections = sections
    }
}

public enum LegalDocuments {
    public static let revision = "2026-12-19"
    public static let effectiveDate = "2026 年 12 月 19 日"
    public static let changeSummary = "补充了数据流向、AI 请求内容、设备权限和数据管理说明。"

    public static let privacy = LegalDocument(
        kind: .privacy,
        title: "隐私政策",
        subtitle: "了解知序如何保存、传输和保护你的学习数据",
        effectiveDate: effectiveDate,
        sections: [
            LegalDocumentSection(
                id: "overview",
                title: "概览",
                paragraphs: [
                    "知序以本地数据为主。知序本身不运营用于收集学习内容的服务器，不集成广告、第三方统计或跨 App 追踪。",
                    "课程、笔记、作答、课堂记录、讲解记录和学习档案默认保存在你的设备上。只有你主动配置 AI 服务、连接 GitHub 或开启个人数据同步后，相关数据才会按你的选择发送或写入对应位置。"
                ]
            ),
            LegalDocumentSection(
                id: "local",
                title: "保存在本机的数据",
                paragraphs: [
                    "为了提供对应功能，知序会在设备本机保存以下数据："
                ],
                bullets: [
                    "课程缓存、目录索引与阅读进度；",
                    "课程和网页笔记、高亮、批注，以及个人 PDF 与页面标注；",
                    "作答记录、复习记录、专注记录、课堂记录与学习日志；",
                    "AI 讲解记录、学习档案、讲解偏好与外观设置。"
                ]
            ),
            LegalDocumentSection(
                id: "keychain",
                title: "系统钥匙串与凭据",
                paragraphs: [
                    "AI 服务的 API Key 与 GitHub 登录凭证保存在系统钥匙串中，不写入个人数据同步文件，也不会同步到其他设备。",
                    "API Key 只用于向你选择并配置的 AI 服务发起请求；知序开发者不会收到或保存你的密钥。"
                ]
            ),
            LegalDocumentSection(
                id: "external",
                title: "你主动启用的外部服务",
                paragraphs: [
                    "以下服务只在你主动配置或开启后使用；它们各自按照其服务条款和隐私政策处理数据："
                ],
                bullets: [
                    "AI 服务：提问、讲解、出题、整理和分析时，知序把你的请求直接发送给你配置的模型服务；",
                    "GitHub：添加或同步课程、发布内容、同步个人学习数据时，知序与你指定或登录的 GitHub 仓库通信；",
                    "iCloud 云盘：开启个人数据同步后，知序在你选择的 iCloud 云盘文件夹内写入和读取同步记录，由系统负责在你的设备间同步；",
                    "手机与 Mac 接力：开启后，任务、上下文、日志与结果会在你配置的同步位置或设备间传递，不包含 API Key。"
                ]
            ),
            LegalDocumentSection(
                id: "ai-request",
                title: "AI 请求包含哪些内容",
                paragraphs: [
                    "使用 AI 功能时，请求会直接发往你在「AI 服务」中配置的服务，可能包含："
                ],
                bullets: [
                    "问题、选中的文字或页面片段，以及理解它所需的上下文；",
                    "追问时的对话历史，以及你主动添加的图片、文件或附言；",
                    "开启「默认使用整篇文章」或选择对应操作时的完整文章、文件或 PDF 文字。",
                    "开启 AI 任务调试模式后记录在设备本机的请求、思考与输出也仅保存在本机，不会自动上传。"
                ]
            ),
            LegalDocumentSection(
                id: "permissions",
                title: "设备权限",
                paragraphs: [
                    "以下系统权限仅在对应功能使用时由系统询问，你可以随时在系统设置中关闭："
                ],
                bullets: [
                    "相机：拍摄需要讲解的题目或添加图片附件；",
                    "照片：通过系统图片选择器读取你主动选择的图片；",
                    "通知：发送定时任务或后台任务提醒；",
                    "Apple Music：在专注计时页控制当前播放的音乐。"
                ]
            ),
            LegalDocumentSection(
                id: "sync-export",
                title: "同步、导出与第三方留存",
                paragraphs: [
                    "当你开启同步、导出或分享时，相关数据会被写入你选择的目标：GitHub 仓库、iCloud 云盘文件夹或导出的文件。请确认目标仓库的可见性与访问权限，并妥善保管导出文件。",
                    "AI 请求内容由你配置的 AI 服务处理，其留存和训练规则以该服务的政策为准。删除本机数据、关闭同步或删除 App 后，已经发送给 AI 服务、提交到 GitHub 或写入 iCloud 的历史副本可能仍然存在，需要在相应服务或系统备份中另行删除。"
                ]
            ),
            LegalDocumentSection(
                id: "controls",
                title: "管理与删除",
                paragraphs: [
                    "在 iOS 的「设置 → 隐私与数据」和 Mac 的「知序设置 → 隐私」中，可以查看数据流向，并进入以下入口："
                ],
                bullets: [
                    "在学习档案中编辑或清空讲解偏好与学习证据；",
                    "在 AI 服务中删除服务配置，并同时从系统钥匙串移除对应 API Key；",
                    "退出 GitHub 登录，或更改、关闭个人数据同步；",
                    "在相应页面删除单条讲解记录、标注、笔记、草稿和学习记录。"
                ]
            ),
            LegalDocumentSection(
                id: "updates",
                title: "政策更新与联系",
                paragraphs: [
                    "本政策更新时，知序会在应用内更新版本号与生效日期。涉及数据处理方式的实质变化会重新提示你阅读并确认。",
                    "如有疑问或需要反馈，可以通过知序项目的问题反馈页面联系开发者。"
                ]
            )
        ]
    )

    public static let terms = LegalDocument(
        kind: .terms,
        title: "测试服务条款",
        subtitle: "使用知序测试版前需要了解的事项",
        effectiveDate: effectiveDate,
        sections: [
            LegalDocumentSection(
                id: "service",
                title: "服务说明",
                paragraphs: [
                    "知序是一款以本地数据为主的课程阅读、练习、复习与 AI 学习助手，当前以测试版形式提供。测试期间功能可能调整、暂停或移除，建议将重要资料保留在自己的设备或备份仓库。"
                ]
            ),
            LegalDocumentSection(
                id: "content",
                title: "内容与外部服务",
                paragraphs: [
                    "请选择你有权访问和使用的课程、题目与资料。GitHub、AI 服务、iCloud 及其他外部服务分别按其自身条款收费和提供服务；外部服务的可用性与内容不由知序保证。"
                ]
            ),
            LegalDocumentSection(
                id: "ai",
                title: "AI 输出",
                paragraphs: [
                    "AI 输出仅作为学习参考，可能存在错误或遗漏，请结合课程材料和原始答案核对。不要将 AI 输出直接作为考试、作业或专业判断的唯一依据。"
                ]
            ),
            LegalDocumentSection(
                id: "data",
                title: "数据与退出",
                paragraphs: [
                    "知序默认在本机保存学习数据，只有你主动配置或开启外部服务时才会联网。数据处理方式详见《隐私政策》；你可以随时停止使用、删除本地数据或移除外部服务配置。"
                ]
            ),
            LegalDocumentSection(
                id: "updates",
                title: "条款更新",
                paragraphs: [
                    "条款更新时会在知序内更新版本号与生效日期；如有重大变化，会重新提示你阅读并确认。"
                ]
            )
        ]
    )

    public static func document(_ kind: LegalDocumentKind) -> LegalDocument {
        switch kind {
        case .terms: terms
        case .privacy: privacy
        }
    }
}

public struct PrivacyPromise: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let symbol: String

    public init(id: String, title: String, detail: String, symbol: String) {
        self.id = id
        self.title = title
        self.detail = detail
        self.symbol = symbol
    }
}

public struct PrivacyFlow: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let tag: String
    public let symbol: String

    public init(id: String, title: String, detail: String, tag: String, symbol: String) {
        self.id = id
        self.title = title
        self.detail = detail
        self.tag = tag
        self.symbol = symbol
    }
}

public enum PrivacyGuide {
    public static let promises: [PrivacyPromise] = [
        PrivacyPromise(id: "local", title: "默认留在本机",
                       detail: "课程、笔记、作答、讲解记录与学习档案保存在你的设备上。",
                       symbol: "internaldrive"),
        PrivacyPromise(id: "optin", title: "联网由你开启",
                       detail: "只有配置 AI 服务、连接 GitHub 或开启同步后，知序才会访问相应服务。",
                       symbol: "switch.2"),
        PrivacyPromise(id: "control", title: "数据由你管理",
                       detail: "可以逐条删除，也可以移除服务、密钥或清空学习档案。",
                       symbol: "lock.shield")
    ]

    public static let flows: [PrivacyFlow] = [
        PrivacyFlow(id: "local", title: "本机与钥匙串",
                    detail: "课程缓存、笔记、作答、讲解记录和学习档案保存在设备上；AI 密钥与 GitHub 凭证保存在系统钥匙串。",
                    tag: "始终", symbol: "internaldrive"),
        PrivacyFlow(id: "ai", title: "AI 服务",
                    detail: "提问时，知序把问题、上下文和你选择发送的材料直接交给你配置的模型服务。",
                    tag: "按需", symbol: "sparkles"),
        PrivacyFlow(id: "github", title: "GitHub",
                    detail: "添加课程、同步学习数据或发布内容时，与你指定的仓库通信。",
                    tag: "主动开启", symbol: "book.closed"),
        PrivacyFlow(id: "icloud", title: "iCloud 云盘",
                    detail: "开启个人数据同步后，在你选择的 iCloud 文件夹内与自己的设备交换记录。",
                    tag: "主动开启", symbol: "icloud"),
        PrivacyFlow(id: "relay", title: "手机与 Mac 接力",
                    detail: "开启后，任务、上下文、日志与结果会在你配置的设备或同步位置间传递，不包含 API Key。",
                    tag: "主动开启", symbol: "arrow.left.arrow.right")
    ]

    public static let aiRequestItems: [String] = [
        "当前问题、选中的文字或页面片段，以及必要的上下文",
        "追问时的对话历史，以及你主动添加的图片、文件或附言",
        "开启「默认使用整篇文章」或选择对应操作时的完整文章、文件或 PDF 文字"
    ]

    public static let aiRequestNote = "请求直接发送给你在「AI 服务」中配置的模型服务，由其政策处理；开发者不会收到你的课程、笔记或对话。"
}
