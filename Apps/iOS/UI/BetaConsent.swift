import Foundation

enum BetaConsent {
    static let revision = "2026-12-03"
    static let storageKey = "zhixu.betaConsentRevision"

    static func isAccepted(in defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: storageKey) == revision
    }

    static func requireAcceptance() throws {
        guard isAccepted() else { throw AcceptanceRequired() }
    }

    private struct AcceptanceRequired: LocalizedError {
        var errorDescription: String? { "请先在知序中阅读并接受测试服务条款和隐私政策。" }
    }
}

enum BetaPolicy: String, Identifiable, CaseIterable {
    case terms, privacy

    var id: Self { self }

    var title: String {
        switch self {
        case .terms: "测试服务条款"
        case .privacy: "隐私政策"
        }
    }

    var sections: [(title: String, body: String)] {
        switch self {
        case .terms:
            [
                ("测试用途", "知序测试版用于体验课程阅读、做题、复习和 AI 助手功能。测试期间功能可能调整，建议将重要资料保留在自己的设备或备份仓库。"),
                ("内容和外部服务", "请选择你有权访问和使用的课程与资料。GitHub 和你配置的 AI 服务分别按其自身条款提供服务，费用以该服务的规则为准。AI 输出可以作为学习参考，请结合课程材料核对。"),
                ("范围与退出", "知序以本地数据为主：课程、讲解、复习与课堂记录保存在本机，云同步与 AI 服务由你主动开启，也可以随时停止使用。")
            ]
        case .privacy:
            [
                ("默认保存在设备上", "课程缓存、笔记、作答、学习记录、AI 对话和讲解偏好保存在设备上。模型密钥和 GitHub 登录凭证使用系统钥匙串保存。知序本身不自动向开发者上传学习内容或诊断。"),
                ("你启用的外部服务", "连接 GitHub 后，知序按你的配置读取课程，或将选定的学习数据同步到你指定的仓库。使用 AI 功能时，请求直接发给你配置的服务，可能包含问题、对话、选区、全文或你添加的附件。内容由你选择的服务处理。相机、照片、音乐和通知由系统按功能请求授权。"),
                                ("管理和删除", "可以在相应页面删除本地学习资料、移除 AI 配置、退出 GitHub 登录或清空学习档案。同步到 GitHub 或发送给 AI 服务的数据，请通过相应服务管理。")
            ]
        }
    }
}
